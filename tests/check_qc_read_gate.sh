#!/usr/bin/env bash
# Synthetic checks for the near-empty-sample profiling gate
# (modules/kneaddata/read_gate.nf): parser cases, kept samples, the
# no_reads_after_qc.tsv report, an all-empty cohort, and loud failures on a
# duplicate or missing log. No real reads or tools needed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$root"

run() {  # run <scenario>
    nextflow run tests/qc_read_gate.nf -c tests/stub.config -ansi-log false \
        -w "$tmp/$1/work" --outdir "$tmp/$1/out" --scenario "$1" > "$tmp/$1.log" 2>&1
}

expect_same() {  # expect_same <file> <expected text>
    if ! diff -u <(printf '%s' "$2") "$1"; then
        echo "FAIL  $1 differs"
        exit 1
    fi
}

run ok || { cat "$tmp/ok.log"; echo "FAIL  ok scenario"; exit 1; }
expect_same "$tmp/ok/out/kept.tsv" $'orphanP\ttrue\torphanP_kneaddata.fastq.gz\nposP\ttrue\tposP_kneaddata.fastq.gz\nposS\tfalse\tposS_kneaddata.fastq.gz\n'
expect_same "$tmp/ok/out/kneaddata/no_reads_after_qc.tsv" \
    $'sample\tlibrary\tfinal_counts\nzeroP\tpaired\tpair1=0;pair2=0;orphan1=0;orphan2=0\nzeroS\tsingle\tsingle=0\n'
echo "ok    positive, orphan-only and single-end kept; zero-read samples reported"

run all_kept || { cat "$tmp/all_kept.log"; exit 1; }
expect_same "$tmp/all_kept/out/kneaddata/no_reads_after_qc.tsv" $'sample\tlibrary\tfinal_counts\n'
diff -u "$tmp/ok/out/kept.tsv" "$tmp/all_kept/out/kept.tsv"
echo "ok    all kept, header-only report"

run all_empty || { cat "$tmp/all_empty.log"; echo "FAIL  all_empty scenario"; exit 1; }
[[ ! -e "$tmp/all_empty/out/kept.tsv" ]] || { echo "FAIL  all_empty kept a sample"; exit 1; }
expect_same "$tmp/all_empty/out/kneaddata/no_reads_after_qc.tsv" \
    $'sample\tlibrary\tfinal_counts\nzeroP\tpaired\tpair1=0;pair2=0;orphan1=0;orphan2=0\nzeroS\tsingle\tsingle=0\n'
echo "ok    all-empty cohort: nothing profiled, every sample reported"

for scenario in duplicate_log missing_log; do
    if run "$scenario"; then
        echo "FAIL  $scenario: run succeeded"
        exit 1
    fi
    if ! grep -qiE 'join (mismatch|.*duplicate)' "$tmp/$scenario.log"; then
        cat "$tmp/$scenario.log"
        echo "FAIL  $scenario: did not fail on the join"
        exit 1
    fi
    echo "ok    $scenario fails the run"
done
