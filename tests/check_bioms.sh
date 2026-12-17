#!/usr/bin/env bash
# bin/form_bioms.py on two small merged tables: sample IDs lose only the tool
# suffix, unstratified and stratified HUMAnN rows go to separate BIOMs, every
# value and column total is kept, and bad input fails. Needs python3 with
# biom-format (pip install biom-format).
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 bin/form_bioms.py \
    kos=humann:tests/bioms/merged_kos_humann_v4a.tsv \
    metaphlan=metaphlan:tests/bioms/merged_metaphlan_profiles.tsv \
    --stratified --strip-suffix _mpa_vOct22_CHOCOPhlAnSGB_202403 \
    --expect-samples 2 \
    --out-dir "$tmp/bioms" --summary "$tmp/biom_summary.json" \
    --readme "$tmp/README.md" --note run=test > /dev/null

python3 - "$tmp" <<'PY'
import json, sys
import biom
d = sys.argv[1]
def load(n):
    t = biom.load_table(f"{d}/bioms/{n}.biom")
    return t, list(t.ids()), list(t.ids(axis="observation")), [float(x) for x in t.sum(axis="sample")]
t, s, f, tot = load("kos")
assert s == ["sA", "sB"], s
assert f == ["UNMAPPED", "UNGROUPED", "K00001", "K00002"], f
assert tot == [7.5, 6.75], tot
t, s, f, tot = load("kos_stratified")
assert f == ["K00001|g__X.s__Y", "K00002|unclassified"] and tot == [1.5, 2.25], (f, tot)
t, s, f, tot = load("metaphlan")
assert s == ["sA", "sB"] and f == ["k__Bacteria", "k__Bacteria|p__Firmicutes"] and tot == [160, 140]
summary = json.load(open(f"{d}/biom_summary.json"))
assert [x["name"] for x in summary["tables"]] == ["kos", "kos_stratified", "metaphlan"]
assert summary["samples"] == 2 and summary["same_samples_in_every_table"]
assert summary["tables"][0]["units"] == "Adjusted CPMs", summary["tables"][0]
assert summary["tables"][0]["sample_metadata"] == ["reads_initial", "reads_unmapped"]
t = biom.load_table(f"{d}/bioms/kos.biom")
assert t.metadata("sB", axis="sample")["reads_initial"] == 2000 and t.metadata("sA", axis="sample")["reads_unmapped"] == 100
assert "sA" not in json.dumps(summary)  # no sample IDs in the summary
readme = open(f"{d}/README.md").read()
assert "form-nextflow-pipeline" in readme and "- run: test" in readme and "`kos.biom`" in readme, readme
assert "sA" not in readme  # no sample IDs in the README
PY

fail() { if python3 bin/form_bioms.py "$@" --out-dir "$tmp/bad" --summary "$tmp/bad.json" > /dev/null 2>&1; then
    echo "FAIL: form_bioms.py accepted bad input: $*"; exit 1; fi; }
printf '# Gene Family\ta_Abundance-RPKs\nK1\t-1\n' > "$tmp/neg.tsv"; fail x=humann:"$tmp/neg.tsv"
printf '# Gene Family\ta_Abundance-RPKs\tb\nK1\t1\n' > "$tmp/short.tsv"; fail x=humann:"$tmp/short.tsv"
printf '# READS_INITIAL\t1\n# Gene Family\ta\tb\nK1\t1\t2\n' > "$tmp/meta.tsv"; fail x=humann:"$tmp/meta.tsv"
printf '# Gene Family\ta_Abundance-RPKs\ta_Abundance-RELAB\nK1\t1\t1\n' > "$tmp/dup.tsv"; fail x=humann:"$tmp/dup.tsv"
printf '# Gene Family\ta\nK1\t1\nK1\t2\n' > "$tmp/rep.tsv"; fail x=humann:"$tmp/rep.tsv"
fail kos=humann:tests/bioms/merged_kos_humann_v4a.tsv --expect-samples 3
echo "ok    form_bioms.py: 3 BIOMs, IDs, totals, summary, README; 6 bad inputs refused"
