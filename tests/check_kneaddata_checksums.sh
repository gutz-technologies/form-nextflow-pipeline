#!/usr/bin/env bash
# Run the KneadData checksum workflow and check checksums.md5.
# The check uses the published file and the FASTQ files, as
# `cd kneaddata && md5sum -c checksums.md5` does.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$root"

nextflow run tests/kneaddata_checksums.nf \
    -c tests/stub.config \
    -w "$tmp/work" \
    --outdir "$tmp/out" \
    -ansi-log false

published="$tmp/out/kneaddata/checksums.md5"
if [[ ! -s "$published" ]]; then
    echo "FAIL  missing $published"
    exit 1
fi

mapfile -t copies < <(find "$tmp/work" -type f -name checksums.md5 | sort)
if [[ ${#copies[@]} -ne 1 ]]; then
    echo "FAIL  expected one task checksums.md5, found ${#copies[@]}"
    printf '  %s\n' "${copies[@]:-}"
    exit 1
fi
taskdir="$(dirname "${copies[0]}")"

# One hashing task per sample, each holding only that sample's FASTQ files.
mapfile -t sample_md5s < <(find "$tmp/work" -type f -name 'sample?.md5' | sort)
if [[ ${#sample_md5s[@]} -ne 3 ]]; then
    echo "FAIL  expected 3 per-sample .md5 tasks, found ${#sample_md5s[@]}"
    exit 1
fi
for f in "${sample_md5s[@]}"; do
    sample="$(basename "$f" .md5)"
    others="$(find "$(dirname "$f")" -maxdepth 1 -name '*.fastq.gz' ! -name "${sample}_*")"
    if [[ -n "$others" ]]; then
        echo "FAIL  $sample task staged other samples' files: $others"
        exit 1
    fi
done

python3 - "$published" "$taskdir" <<'PY'
import pathlib, re, sys
published = pathlib.Path(sys.argv[1]).read_text()
taskdir = pathlib.Path(sys.argv[2])
if not published.endswith("\n"):
    sys.exit("checksums.md5 must end with a newline")
lines = published.splitlines()
expected = [
    "sampleA_kneaddata_paired_1.fastq.gz",
    "sampleA_kneaddata_paired_2.fastq.gz",
    "sampleA_kneaddata_unmatched_1.fastq.gz",
    "sampleA_kneaddata_unmatched_2.fastq.gz",
    "sampleB_kneaddata_paired_1.fastq.gz",
    "sampleB_kneaddata_paired_2.fastq.gz",
    "sampleB_kneaddata_unmatched_1.fastq.gz",
    "sampleB_kneaddata_unmatched_2.fastq.gz",
    "sampleC_kneaddata.fastq.gz",
    "sampleC_kneaddata_contam.fastq.gz",
]
pat = re.compile(r"^[0-9a-f]{32}  \S+\.fastq\.gz$")
bad = [ln for ln in lines if not pat.fullmatch(ln)]
if bad:
    sys.exit("bad checksum line:\n" + "\n".join(bad))
names = [ln.split("  ", 1)[1] for ln in lines]
if names != expected:
    sys.exit("names differ:\n got {}\n want {}".format(names, expected))
task_copy = (taskdir / "checksums.md5").read_text()
if task_copy != published:
    sys.exit("published checksums.md5 differs from the task file")
print("ok    {} checksum lines".format(len(lines)))
PY

stage="$(mktemp -d)"
for f in "${sample_md5s[@]}"; do
    find "$(dirname "$f")" -maxdepth 1 -name '*.fastq.gz' -exec cp -L {} "$stage/" \;
done
cp "$published" "$stage/checksums.md5"
(
    cd "$stage"
    md5sum -c checksums.md5
)
echo "ok    md5sum -c"

# ── Head mode ────────────────────────────────────────────────────────────────
# -resume reuses the fake KneadData tasks, so head mode hashes the same FASTQs
# and must publish the same bytes, over the distributed file, with no
# kneaddata_md5 or kneaddata_checksums task.
cp "$published" "$tmp/distributed.md5"
for threads in 8 1; do
    echo stale > "$published"
    nextflow run tests/kneaddata_checksums.nf \
        -c tests/stub.config \
        -w "$tmp/work" \
        -resume \
        -with-trace "$tmp/head-$threads.trace" \
        --outdir "$tmp/out" \
        --kneaddata_checksum_mode head \
        --kneaddata_checksum_threads "$threads" \
        -ansi-log false | tee "$tmp/head-$threads.log"
    if ! cmp "$tmp/distributed.md5" "$published"; then
        echo "FAIL  head mode ($threads threads) checksums.md5 differs from distributed"
        diff "$tmp/distributed.md5" "$published" || true
        exit 1
    fi
    if grep -E 'kneaddata_(md5|checksums)' "$tmp/head-$threads.trace"; then
        echo "FAIL  head mode ran a checksum task"
        exit 1
    fi
    if ! grep -qx 'emitted checksums.md5' "$tmp/head-$threads.log"; then
        echo "FAIL  head mode emitted no checksums.md5"
        exit 1
    fi
    echo "ok    head mode, $threads threads, same checksums.md5"
done

# Stub run: an empty checksums.md5, as the distributed stubs publish.
nextflow run tests/kneaddata_checksums.nf -stub-run \
    -c tests/stub.config -w "$tmp/stub-work" --outdir "$tmp/stub-out" \
    --kneaddata_checksum_mode head -ansi-log false
stub="$tmp/stub-out/kneaddata/checksums.md5"
if [[ ! -e "$stub" || -s "$stub" ]]; then
    echo "FAIL  head stub run should publish an empty checksums.md5"
    exit 1
fi
echo "ok    head mode stub run"

# DNAnexus config pass (-GET-ENV): hash and publish nothing.
# Run names must be new in this launch directory's history.
nextflow run tests/kneaddata_checksums.nf -name "md5-$$-$RANDOM-GET-ENV" \
    -c tests/stub.config -w "$tmp/env-work" --outdir "$tmp/env-out" \
    --kneaddata_checksum_mode head -ansi-log false
if [[ -e "$tmp/env-out/kneaddata/checksums.md5" ]]; then
    echo "FAIL  head mode published checksums.md5 in a -GET-ENV run"
    exit 1
fi
echo "ok    head mode skips -GET-ENV"
