#!/usr/bin/env bash
# Checkpoint a real iq80 LevelDB (Nextflow's cache library) while it is being
# written and compacted, then restore each published cache.tar the way resume
# does and open it with iq80. Needs java/javac and Nextflow's jars: set
# NXF_LEVELDB_CP, or run nextflow once so they are under $NXF_HOME.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
wpid=""
trap '[[ -z $wpid ]] || kill "$wpid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
cd "$root"

nxf_home="${NXF_HOME:-$HOME/.nextflow}"
cp="${NXF_LEVELDB_CP:-$(find "$nxf_home" -name '*.jar' \
    \( -name 'nextflow-*-one.jar' -o -name 'leveldb*.jar' -o -name 'guava-*.jar' \) 2>/dev/null | sort | paste -sd: -)}"
if [[ -z $cp ]]; then
    echo "FAIL  no Nextflow jars under $nxf_home; run nextflow once or set NXF_LEVELDB_CP"
    exit 1
fi
mkdir "$tmp/cls"
javac -d "$tmp/cls" -cp "$cp" tests/cache_snapshot/Probe.java
probe() { java -cp "$tmp/cls:$cp" Probe "$@"; }

uuid=0b9e2a4e-7c1d-4f5e-9a3b-5d6c7e8f9a0b
src="$tmp/run/.nextflow"
mkdir -p "$src/cache/$uuid"
printf '2026-12-08 00:00:00\t-\ttest_run\t-\tabc\t%s\tnextflow run test\n' "$uuid" > "$src/history"
echo index > "$src/cache/$uuid/index.test_run"

probe write "$src/cache/$uuid/db" 12 > "$tmp/writer.log" 2>&1 & wpid=$!
sleep 2
ok=0 i=0
while kill -0 "$wpid" 2>/dev/null; do
    i=$((i + 1)); out="$tmp/ckpt$i"; mkdir "$out"
    if python3 -I dnanexus/cache_snapshot.py "$src" "$out/.nextflow" --session "$uuid" \
        --attempts 20 --pause 0.1 2>>"$tmp/snapshot.log"; then
        tar -C "$out" -cf "$out/cache.tar" .nextflow
        mkdir "$out/restore"
        tar -C "$out/restore" -xf "$out/cache.tar"
        if ! n=$(probe verify "$out/restore/.nextflow/cache/$uuid/db" 2>&1); then
            echo "FAIL  checkpoint $i does not open as a consistent database: $n"
            exit 1
        fi
        ok=$((ok + 1))
        echo "ok    checkpoint $i restored: $n keys in order"
    fi
    rm -rf "$out"
done
if ! wait "$wpid"; then
    wpid=""
    echo "FAIL  writer: $(cat "$tmp/writer.log")"
    exit 1
fi
wpid=""
echo "ok    writer: $(cat "$tmp/writer.log")"
if (( ok < 3 )); then
    echo "FAIL  only $ok of $i checkpoints published under writes; helper log:"
    tail -n 20 "$tmp/snapshot.log"
    exit 1
fi
echo "ok    $ok of $i checkpoints published and restored"
