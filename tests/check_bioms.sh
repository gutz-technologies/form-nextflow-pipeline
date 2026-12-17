#!/usr/bin/env bash
# bin/form_bioms.py on small merged tables: sample IDs lose only the tool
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
    kos_relab=humann:tests/bioms/merged_kos_relab_humann_v4a.tsv \
    pathabundance=humann:tests/bioms/merged_pathabundance_humann_v4a.tsv \
    gbm=tsv:tests/bioms/gbm.tsv --units gbm=custom \
    --stratified \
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
assert s == ["sA", "sB"] and f == ["UNCLASSIFIED", "k__Bacteria", "k__Bacteria|p__Firmicutes"] and tot == [160, 140]
summary = json.load(open(f"{d}/biom_summary.json"))
records = {x["name"]: x for x in summary["tables"]}
assert len(records) == 8
assert records["metaphlan"]["units"] == "relative abundance (%)"
for suffix in ("", "_stratified"):
    key = "kos_relab" + suffix
    assert records[key]["units"] == "relative abundance (HUMAnN renorm relab)"
    assert records[key]["header"].endswith("Adjusted CPMs")
    assert load(key)[3] == [0.25, 0.75]
    key = "pathabundance" + suffix
    assert records[key]["units"] is None
    assert load(key)[0].metadata("sB")["reads_unmapped"] == 300
assert load("pathabundance")[2:] == (["PWY: pathway", "UNINTEGRATED"], [2, 1])
assert load("gbm")[3] == [0.001, 0] and records["gbm"]["units"] == "custom"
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

fail() { if python3 bin/form_bioms.py "$@" --out-dir "$tmp/bad" --summary "$tmp/bad.json" > "$tmp/log" 2>&1; then
    echo "FAIL: form_bioms.py accepted bad input"; exit 1; fi
    if grep -Eq 'PRIVATE|Traceback' "$tmp/log"; then
        echo "FAIL: unsafe error message"; exit 1
    fi
}
fail kos=humann:tests/bioms/merged_kos_humann_v4a.tsv --expect-samples 3
fail x=tsv:tests/bioms/PRIVATE.tsv
fail x=tsv:tests/bioms/gbm.tsv --expect-samples PRIVATE
bad_table() {
    printf '%b' "$1" > "$tmp/PRIVATE.tsv"
    fail x=humann:"$tmp/PRIVATE.tsv"
}
bad_table '# Gene Family\ta_Abundance-RPKs\nK1\t-1\n'
bad_table '# Gene Family\ta_Abundance-RPKs\tb\nK1\t1\n'
bad_table '# READS_INITIAL\t1\n# Gene Family\ta\tb\nK1\t1\t2\n'
bad_table '# Gene Family\ta_Abundance-RPKs\ta_Abundance-RELAB\nK1\t1\t1\n'
bad_table '# Gene Family\ta\nK1\t1\nK1\t2\n'
bad_table '# Gene Family\tPRIVATE\n# Gene Family\tPRIVATE\n'
bad_table '# Gene Family\tPRIVATE\nK1\tPRIVATE\n'
bad_table '# Gene Family\t_Abundance\nK1\t1\n'
bad_table '# Gene Family\tPRIVATE\n\t1\n'
bad_table '# Gene Family\tPRIVATE\000\nK1\t1\n'
bad_table '# Gene Family\ta\nPRIVATE\000\t1\n'
bad_table '# READS_INITIAL\t1\nK1\t1\nK2\t2\n'
bad_table '# READS_INITIAL\t1\n# READS_INITIAL\t2\n# Gene Family\tPRIVATE\nK1\t1\n'
bad_table '# Gene Family\tPRIVATE\n# READS_INITIAL\t2\n'
bad_table '# Gene Family\tPRIVATE\nK1\t1e308\nK2\t1e308\n'
for value in -1 nan inf PRIVATE; do
    bad_table "# READS_INITIAL\t$value\n# Gene Family\tPRIVATE\nK1\t1\n"
done
fail x=tsv:tests/bioms/gbm.tsv x=tsv:tests/bioms/gbm.tsv

PYTHONPATH=bin python3 -B - "$tmp" <<'PY'
import sys
import numpy as np
from biom.util import biom_open
from form_bioms import check_totals, read_header
rows = enumerate([["# note", "version"], ["# Gene Family", "x_Abundance-RPKs", "y_Abundance-RELAB"]], 1)
assert read_header(rows, "humann", [])[1] == ["x", "y"]
rows = enumerate([["# Gene Family", "x_mpa_v123"]], 1)
assert read_header(rows, "humann", [])[1] == ["x_mpa_v123"]
rows = enumerate([["Module", "x_Abundance", "y_suffix"]], 1)
assert read_header(rows, "tsv", ["_suffix"])[1] == ["x_Abundance", "y"]
try:
    check_totals(sys.argv[1] + "/bioms/gbm.biom", np.array([0.001, 1e-12]))
except SystemExit as error:
    assert "column totals" in str(error)
else:
    raise AssertionError("lost tiny abundance went undetected")

# Summing each chunk separately changes the rounding by more than 1e-12.
path = sys.argv[1] + "/chunks.biom"
with biom_open(path, "w") as fh:
    fh["observation/matrix/data"] = np.full(2**21, 0.1)
    fh["observation/matrix/indices"] = np.arange(2**21, dtype=np.int32) % 4
check_totals(path, np.full(4, np.cumsum(np.full(2**19, 0.1))[-1]))
PY
echo "ok    form_bioms.py: 8 BIOMs, metadata, units, totals, README and safe failures"
