#!/usr/bin/env bash
# MEDI only (--medi_reads) with an expected-sample roster (--medi_roster):
#   1. stub run: a roster sample without reads is never classified and is
#      recorded as no_input;
#   2. reads for a sample the roster does not list stop the run;
#   3. real run with no reads at all: only the modeling step runs (host
#      python3 with pandas, numpy and biom-format; skipped without them) and
#      writes four BIOM files with one zero column per roster sample.
# Synthetic sample names only. Needs Nextflow.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
status=0
ok()   { echo "ok    $1"; }
bad()  { echo "FAIL  $1"; status=1; }

printf 'sample_id\nsampleA\nsampleB\nsampleC\n' > roster.txt

# 1. Stub run: sampleC has no reads.
if nextflow run "$root" -stub-run -ansi-log false -c "$root/tests/stub.config" \
        --medi_reads "$root/tests/medi_reads/*.fa" --medi_roster roster.txt \
        --outdir stub > stub.log 2>&1; then
    st=stub/medi/biom/medi_sample_status.tsv
    if grep -qP '^sampleC\tnone\t' "$st" && grep -qP '^sampleA\tunaligned_reads\t' "$st"; then
        ok "roster sample without reads is no_input"
    else
        bad "status table: $(cat "$st")"
    fi
    if [[ -e stub/medi/kraken2/raw/sampleA.tsv && ! -e stub/medi/kraken2/raw/sampleC.tsv ]]; then
        ok "no-input sample is not classified"
    else
        bad "kraken2 reports: $(ls stub/medi/kraken2/raw)"
    fi
    grep -q 'have no input and are recorded as medi_status no_input' stub.log \
        && ok "no-input samples are logged" || bad "no no-input warning in the log"
    [[ -e stub/medi/biom/medi_food_reads.biom ]] && ok "medi_food_reads.biom published" || bad "no medi_food_reads.biom"
else
    bad "stub run with --medi_roster failed"; tail -20 stub.log
fi

# 2. Reads for a sample outside the roster.
printf 'sampleA\n' > short.txt
out=$(nextflow run "$root" -preview -ansi-log false -c "$root/tests/stub.config" \
        --medi_reads "$root/tests/medi_reads/*.fa" --medi_roster short.txt --outdir x 2>&1)
if [[ $? -ne 0 && "$out" == *"not in --medi_roster"* ]]; then
    ok "reads outside the roster stop the run"
else
    bad "expected 'not in --medi_roster'"
fi

# 3. Real modeling step, all samples no_input.
if python3 -c 'import pandas, numpy, biom' 2>/dev/null; then
    if nextflow run "$root" -ansi-log false -c "$root/tests/stub.config" \
            --medi_reads "$work/none/*.fa" --medi_roster roster.txt \
            --outdir empty > empty.log 2>&1; then
        python3 - empty/medi/biom <<'EOF' && ok "all-no-input cohort: four BIOMs, zero columns" || bad "all-no-input BIOMs"
import sys
from biom import load_table
d = sys.argv[1]
for n in ('food_abundance', 'food_reads', 'food_content_nutrients', 'food_content_compounds'):
    t = load_table(f"{d}/medi_{n}.biom")
    assert t.shape == (0, 3), (n, t.shape)
    assert {t.metadata(s, 'sample')['medi_status'] for s in t.ids()} == {'no_input'}, n
EOF
    else
        bad "real all-no-input run failed"; tail -20 empty.log
    fi
else
    echo "skip  real all-no-input run (python3 lacks pandas/numpy/biom-format)"
fi

exit $status
