#!/usr/bin/env python3
"""Patch a `dx build --nextflow` applet so preserve_cache survives a killed run.

The generated head script (src/code.sh) uploads .nextflow as cache.tar only in
its bash EXIT trap. When DNAnexus terminates the job tree, the trap never runs
and there is no resume point. This patch adds a background loop that
periodically snapshots .nextflow and uploads it as a checkpoint cache.tar.
restore_cache_and_set_resume_cmd() already picks the newest cache.tar by
created time, so resume works from the last checkpoint.

A checkpoint upload cut off by a kill leaves an open (never closed) cache.tar
that would be the newest by created time, and resume could not download it.
So the patch also makes restore_cache_and_set_resume_cmd() consider only
closed cache.tar files. (Renaming a closed upload is not an option: Nextflow
applets get UPLOAD access to the project, which cannot rename objects.)

Usage:
    patch_cache_checkpoint.py APPLET_SRC_DIR [--interval SECONDS]

APPLET_SRC_DIR is a directory from `dx get applet-xxx` (contains src/code.sh).
The interval default comes from $CACHE_CHECKPOINT_SEC, else 900. At job run
time an env var CACHE_CHECKPOINT_SEC still overrides the baked value.
Idempotent: a second run on a patched dir changes nothing.
"""

import argparse
import json
import os
import sys
from pathlib import Path

MARKER = "# >>> FORM cache checkpoint"

ANCHOR_CONST = "WAIT_INTERVAL=15\n"
ANCHOR_START = '  "${NEXTFLOW_CMD[@]}" & NXF_EXEC_PID=$!\n'
ANCHOR_ON_EXIT = (
    '    echo "=== Execution completed — caching current session to '
    '$DX_CACHEDIR/$NXF_UUID"\n'
    "    upload_session_cache_file\n"
)
ANCHOR_FUNC = "upload_session_cache_file() {\n"
ANCHOR_RESTORE = '''      '{"visibility": "either",
        "name":"cache.tar",
'''
RESTORE_BLOCK = '''        "state":"closed",
'''

CONST_BLOCK = """
{marker}: periodic cache.tar checkpoints when preserve_cache=true, in seconds
CACHE_CHECKPOINT_SEC="${{CACHE_CHECKPOINT_SEC:-{interval}}}"
"""

START_BLOCK = """  {marker}: start periodic cache.tar uploads
  if [[ $preserve_cache == true ]]; then
    cache_checkpoint_loop & CACHE_CKPT_PID=$!
    echo "=== Cache checkpoint loop started (pid $CACHE_CKPT_PID, every ${{CACHE_CHECKPOINT_SEC}}s)"
  fi
"""

ON_EXIT_BLOCK = """    {marker}: stop checkpoints so the final cache.tar is the newest
    stop_cache_checkpoint_loop
"""

FUNC_BLOCK = r"""{marker}: functions
# Snapshot .nextflow every CACHE_CHECKPOINT_SEC seconds and upload it as a
# checkpoint cache.tar. Copy first (cp -a) so tar never reads a LevelDB that
# Nextflow is writing; skip if the copied tree is unchanged. Never fails the run.
cache_checkpoint_loop() {{
  set +e +x
  trap - EXIT
  local exec_dir="$PWD"
  local tmp_root="$HOME/.cache_ckpt"
  local last_sum="" sum ckpt_id n=0
  while true; do
    sleep "$CACHE_CHECKPOINT_SEC"
    [[ -d "$exec_dir/.nextflow" ]] || continue
    rm -rf "$tmp_root" && mkdir -p "$tmp_root" || continue
    if ! cp -a "$exec_dir/.nextflow" "$tmp_root/"; then
      echo "=== Cache checkpoint: copy of .nextflow failed, will retry" >&2
      continue
    fi
    sum=$(cd "$tmp_root" && find .nextflow -type f ! -name LOCK ! -name 'LOG' ! -name 'LOG.old' -print0 |
      sort -z | xargs -0 -r md5sum | md5sum | cut -d' ' -f1)
    if [[ -n $last_sum && $sum == "$last_sum" ]]; then
      echo "=== Cache checkpoint: .nextflow unchanged, skip upload"
      continue
    fi
    tar -C "$tmp_root" -cf "$tmp_root/cache.tar" .nextflow || continue
    n=$((n + 1))
    ckpt_id=$(dx upload "$tmp_root/cache.tar" --path "$DX_CACHEDIR/$NXF_UUID/cache.tar" \
      --brief --wait --no-progress -p -r) || {{
      echo "=== Cache checkpoint $n: upload failed, will retry" >&2
      continue
    }}
    last_sum=$sum
    echo "=== Cache checkpoint $n uploaded as $DX_CACHEDIR/$NXF_UUID/cache.tar: $ckpt_id ($(date -u +%FT%TZ))"
  done
}}

_cache_ckpt_descendants() {{
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do
    _cache_ckpt_descendants "$c"
    echo "$c"
  done
}}

stop_cache_checkpoint_loop() {{
  [[ -n ${{CACHE_CKPT_PID:-}} ]] || return 0
  # Freeze the loop so it cannot fork, kill everything under it (sleep, an
  # in-flight dx upload), then kill the loop itself.
  kill -STOP "$CACHE_CKPT_PID" 2>/dev/null || return 0
  local pids
  pids=$(_cache_ckpt_descendants "$CACHE_CKPT_PID")
  [[ -z $pids ]] || kill -KILL $pids 2>/dev/null || true
  kill -KILL "$CACHE_CKPT_PID" 2>/dev/null || true
  wait "$CACHE_CKPT_PID" 2>/dev/null || true
  echo "=== Cache checkpoint loop stopped"
}}
# <<< FORM cache checkpoint

"""


def insert_once(text, anchor, block, after, label):
    count = text.count(anchor)
    if count != 1:
        sys.exit(f"ERROR: anchor for {label} found {count} times (need exactly 1):\n{anchor!r}")
    i = text.index(anchor)
    if after:
        i += len(anchor)
    return text[:i] + block + text[i:]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("applet_dir", type=Path)
    ap.add_argument("--interval", type=int, default=int(os.environ.get("CACHE_CHECKPOINT_SEC", "900")),
                    help="checkpoint interval in seconds (default: $CACHE_CHECKPOINT_SEC or 900)")
    args = ap.parse_args()
    if args.interval < 30:
        sys.exit("ERROR: --interval must be >= 30 seconds")

    code = args.applet_dir / "src" / "code.sh"
    if not code.is_file():
        sys.exit(f"ERROR: {code} not found")
    text = code.read_text()
    fix_execution_policy(args.applet_dir / "dxapp.json")
    if MARKER in text:
        print(f"{code}: already patched, nothing to do")
        return

    fmt = {"marker": MARKER, "interval": args.interval}
    text = insert_once(text, ANCHOR_CONST, CONST_BLOCK.format(**fmt), True, "constants")
    text = insert_once(text, ANCHOR_START, START_BLOCK.format(**fmt), True, "nextflow start")
    text = insert_once(text, ANCHOR_ON_EXIT, ON_EXIT_BLOCK.format(**fmt), False, "on_exit final upload")
    text = insert_once(text, ANCHOR_FUNC, FUNC_BLOCK.format(**fmt), False, "upload_session_cache_file")
    # Restore: ignore open cache.tar left by a checkpoint upload cut off by a kill.
    # (JSON line inside a bash single-quoted string: no bash comment possible, so
    # idempotency relies on MARKER elsewhere in the file.)
    text = insert_once(text, ANCHOR_RESTORE, RESTORE_BLOCK, True, "restore findDataObjects")
    code.write_text(text)
    print(f"{code}: patched (CACHE_CHECKPOINT_SEC default {args.interval}s)")


def fix_execution_policy(path):
    """`dx get` writes inheritParentRestartOnPolicy=true without restartOn, which
    `dx build` rejects ("Cannot set inheritParentRestartOnPolicy to true with an
    empty executionPolicy.restartOn object"). Add an empty restartOn, as the Dev
    test build did."""
    if not path.is_file():
        return
    app = json.loads(path.read_text())
    spec = app.get("runSpec", {})
    if spec.get("inheritParentRestartOnPolicy") and "restartOn" not in spec.get("executionPolicy", {}):
        spec.setdefault("executionPolicy", {})["restartOn"] = {}
        path.write_text(json.dumps(app, indent=2) + "\n")
        print(f"{path}: added runSpec.executionPolicy.restartOn = {{}}")


if __name__ == "__main__":
    main()
