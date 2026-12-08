#!/usr/bin/env python3
"""Copy a live .nextflow directory only when the copy is a stable image.

Nextflow's task cache is an iq80 LevelDB (.nextflow/cache/<uuid>/db). Its
MANIFEST and log are written through mmap, so an append can leave size and
mtime unchanged. A plain cp can catch the DB mid-update.

Each attempt:
1. Inventory the source: every path, its type, and for files size + SHA-256.
2. Copy into a private temp directory next to DST.
3. Inventory the source again, and the copy.
4. Publish into DST only if all three inventories are identical and the copy
   holds the session's cache/<uuid>/db/CURRENT naming an existing MANIFEST,
   a cache/<uuid>/index.* file, and a history entry for the session.

Any read or traversal error, or a change between inventories, fails the
attempt (fail closed). DST must not exist: it is claimed with mkdir and an
existing DST is refused, never removed.

Usage: cache_snapshot.py SRC DST --session UUID [--attempts N] [--pause SEC]
Exit 0 when DST holds a published copy, 1 otherwise.
"""

import argparse
import hashlib
import os
import re
import shutil
import stat
import sys
import tempfile
import time


class Unsafe(Exception):
    pass


def _raise(err):
    raise err


def inventory(root):
    """Map relative path -> ('d',) | ('l', target) | ('f', size, sha256)."""
    inv = {}
    for dirpath, dirs, files in os.walk(root, onerror=_raise):
        for name in dirs + files:
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root)
            st = os.lstat(path)
            if stat.S_ISLNK(st.st_mode):
                inv[rel] = ("l", os.readlink(path))
            elif stat.S_ISDIR(st.st_mode):
                inv[rel] = ("d",)
            elif stat.S_ISREG(st.st_mode):
                h = hashlib.sha256()
                size = 0
                with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb", buffering=0) as fh:
                    for chunk in iter(lambda: fh.read(1 << 20), b""):
                        h.update(chunk)
                        size += len(chunk)
                inv[rel] = ("f", size, h.hexdigest())
            else:
                raise Unsafe(f"unsupported file type: {rel}")
        # os.walk lists a symlink to a directory under dirs; never descend it.
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(dirpath, d))]
    return inv


def check_session(root, inv, session):
    """Raise Unsafe unless the copy holds the active session's cache."""
    if not re.fullmatch(r"[0-9a-fA-F-]{8,64}", session):
        raise Unsafe(f"bad session id {session!r}")
    db = os.path.join("cache", session, "db")
    if inv.get(os.path.join(db, "CURRENT"), ("",))[0] != "f":
        raise Unsafe(f"{db}/CURRENT missing")
    with open(os.path.join(root, db, "CURRENT"), "rb") as fh:
        m = re.fullmatch(rb"(MANIFEST-[0-9]+)\n", fh.read())
    if not m:
        raise Unsafe(f"{db}/CURRENT is malformed")
    manifest = inv.get(os.path.join(db, m.group(1).decode()))
    if not manifest or manifest[0] != "f" or manifest[1] == 0:
        raise Unsafe(f"{db}/CURRENT names a missing or empty manifest")
    index = os.path.join("cache", session, "index.")
    if not any(k.startswith(index) and v[0] == "f" for k, v in inv.items()):
        raise Unsafe(f"cache/{session}/index.* missing")
    if inv.get("history", ("",))[0] != "f":
        raise Unsafe("history missing")
    with open(os.path.join(root, "history"), "rb") as fh:
        if session.encode() not in fh.read():
            raise Unsafe("history has no entry for the session")


def snapshot(src, dst, session, attempts=3, pause=5.0, log=print):
    """Publish a stable copy of src at dst. Return True on success."""
    os.mkdir(dst)  # FileExistsError: refuse; an existing dst is never touched
    published = False
    try:
        for attempt in range(1, attempts + 1):
            tmp = tempfile.mkdtemp(prefix=".snapshot-", dir=os.path.dirname(os.path.abspath(dst)))
            try:
                copy = os.path.join(tmp, "copy")
                before = inventory(src)
                shutil.copytree(src, copy, symlinks=True)
                if inventory(src) != before:
                    raise Unsafe("source changed during copy")
                if inventory(copy) != before:
                    raise Unsafe("copy differs from source")
                check_session(copy, before, session)
                os.replace(copy, dst)  # replace only our empty destination claim
                published = True
                return True
            except (Unsafe, OSError) as e:
                log(f"attempt {attempt}/{attempts}: {type(e).__name__}: {e}")
            finally:
                shutil.rmtree(tmp, ignore_errors=True)  # our own mkdtemp dir
            if attempt < attempts:
                time.sleep(pause)
        return False
    finally:
        if not published:
            os.rmdir(dst)  # only our empty claim; rmdir never removes content


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--session", required=True)
    ap.add_argument("--attempts", type=int, default=3)
    ap.add_argument("--pause", type=float, default=5.0)
    a = ap.parse_args(argv)

    def log(msg):
        print(f"cache_snapshot: {msg}", file=sys.stderr)

    try:
        ok = snapshot(a.src, a.dst, a.session, a.attempts, a.pause, log)
    except OSError as e:
        log(f"refused: {e}")
        return 1
    if not ok:
        log("no stable copy; nothing published")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
