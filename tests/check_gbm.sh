#!/usr/bin/env bash
# GBM (omixer-rpm) on a synthetic merged KO table, in GBM-only mode, with the
# real pinned omixer-rpm JAR, GBM definitions and Temurin image. The module
# verifies both checksums itself. Outputs must equal tests/gbm/expected_*.
#
#   tests/check_gbm.sh            needs nextflow, docker and network
#   tests/check_gbm.sh --update   rewrite the expected files (review the diff)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A malformed table must never be converted to a plausible zero or partial profile.
ko_awk="$root/modules/gbm/omixer_rpm/ko_input.awk"
fixture="$root/tests/gbm/merged_kos_humann_v4a.tsv"
tail -n +2 "$root/tests/gbm/expected_gbm_ko_input.tsv" | cut -f1 > "$work/required"
reject_table() {
    if awk -f "$ko_awk" "$work/required" - > /dev/null 2>"$work/error"; then
        echo "FAIL  accepted $1" >&2
        exit 1
    fi
    grep -q "$1" "$work/error"
}
head -3 "$fixture" | reject_table 'expected a merged table'
sed -n '1p;4p;4p' "$fixture" | reject_table 'duplicate unstratified KO'
head -4 "$fixture" | sed '4s/\t[^\t]*$//' | reject_table 'wrong KO column count'
head -4 "$fixture" | sed '4s/\t[^\t]*$/\tNA/' | reject_table 'invalid KO abundance'

if awk -f "$ko_awk" "$work/required" "$root/tests/bioms/merged_kos_relab_humann_v4a.tsv" > /dev/null 2>"$work/error"; then
    echo "FAIL  accepted relative abundances" >&2
    exit 1
fi
grep -q 'expected raw KO abundances' "$work/error"

jar_url=https://github.com/raeslab/omixer-rpm/releases/download/v1.2.0/omixer-rpm-1.2-all.jar
def_url=https://media.githubusercontent.com/media/raeslab/GBMs/21a2875d39a1b85338b9b10b5fe21eefa634fc55/supplementary/GBMs/GBM.inputfile.txt
curl -sSLf -o "$work/omixer-rpm-1.2-all.jar" "$jar_url"
curl -sSLf -o "$work/GBM.inputfile.txt" "$def_url"

cd "$work"
printf 'docker {\n    enabled = true\n    runOptions = "-u %s:%s"\n}\n' "$(id -u)" "$(id -g)" > docker.config
nextflow run "$root/main.nf" -ansi-log false -c docker.config \
    --gbm_kos "$root/tests/gbm/merged_kos_humann_v4a.tsv" \
    --gbm_jar "$work/omixer-rpm-1.2-all.jar" \
    --gbm_definitions "$work/GBM.inputfile.txt" \
    --outdir "$work/out" > "$work/run.log" 2>&1 || { cat "$work/run.log"; exit 1; }

status=0
for f in gbm_ko_input.tsv gbm_modules_abundance.tsv gbm_modules_coverage.tsv; do
    expected="$root/tests/gbm/expected_$f"
    if [[ "${1:-}" == "--update" ]]; then
        cp "out/gbm/$f" "$expected"; echo "wrote $expected"
    elif cmp -s "out/gbm/$f" "$expected"; then
        echo "ok    $f"
    else
        echo "FAIL  $f differs from tests/gbm/expected_$f"; diff "$expected" "out/gbm/$f" | head -20; status=1
    fi
done
# 55 modules after dropping MGB012, 157 required KOs (+ header line).
[[ $(grep -c '^///$' out/gbm/GBM.55.txt) -eq 55 ]] && echo "ok    55 module definitions" || { echo "FAIL  GBM.55.txt"; status=1; }
[[ $(wc -l < out/gbm/gbm_ko_input.tsv) -eq 158 ]] && echo "ok    157 KOs in gbm_ko_input.tsv" || { echo "FAIL  KO rows"; status=1; }
grep -q 'Synthetica\|K99999\|UNGROUPED' out/gbm/gbm_ko_input.tsv && { echo "FAIL  stratified, unmapped or non-GBM rows reached omixer"; status=1; }
exit $status
