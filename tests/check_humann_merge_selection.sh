#!/usr/bin/env bash
# Run the pinned task scripts with mock executables. Test task reuse, not tool numerics.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir bin
cp -Lr "$root/assets" .
ln -s "$root/biobakery" biobakery
ln -s "$root/subworkflows" subworkflows
cat > bin/humann <<'PY'
#!/usr/bin/env python3
import sys
from pathlib import Path
a = sys.argv
if '--version' in a:
    print("humann v4")
    sys.exit()
def arg(flag):
    return a[a.index(flag)+1]
if '--output-basename' in a:
    sample = arg('--output-basename')
    for label in ('2_genefamilies','4_pathabundance'):
        Path(f'{sample}_{label}.tsv').write_text(sample+'\n')
else:
    src = Path(arg('--input'))
    parts = sorted(src.glob('*.tsv')) if src.is_dir() else [src]
    Path(arg('--output')).write_text(''.join(p.read_text() for p in parts))
PY
chmod +x bin/humann
for tool in humann_regroup_table humann_renorm_table humann_join_tables; do
    ln -s humann bin/"$tool"
done
cat > nextflow.config <<'CONFIG'
params {
    humann_db_location = 'container'
    humann_db_chocophlan = '/toy'
    humann_db_protein = '/toy'
    humann_db_utilitymapping = '/toy'
    humann_version = 'humann_v4a'
    humann_regroups = ['kos','ecs','pfams'].collect { [output_label: it, groups: it] }
    humann_save_unaligned_reads = false
    humann_bypass_prescreen = false
    humann_bypass_nucleotide_search = false
    humann_options = ''
    run_functional_profiling = true
    run_humann_merge = true
    run_humann_regroup = true
    run_humann_rename = false
    form_humann_merge_tables = null
    run_gbm = false
}
CONFIG
cat > main.nf <<'NF'
include { FUNCTIONAL_PROFILING } from './biobakery/subworkflows/functional_profiling.nf'
workflow {
    samples = Channel.of('sampleA','sampleB')
    reads = samples.map { s -> tuple([id:s],file('reads')) }
    profiles = samples.map { s -> tuple('',s,file('profile')) }
    FUNCTIONAL_PROFILING(reads,profiles,'')
}
NF
touch reads profile
run_case() {
    local scenario=$1
    shift
    nextflow run . -ansi-log false --outdir "$scenario" "$@" > "$scenario.log" 2>&1 || {
        cat "$scenario.log"
        return 1
    }
    grep 'process >' "$scenario.log"
}
run_case baseline
dir=humann/humann_v4a/merged
[[ $(find baseline/"$dir" -name '*.tsv' | wc -l) == 10 ]]
sed -i 's@./biobakery/subworkflows@./subworkflows@' main.nf
run_case defaults -resume
[[ $(find defaults/"$dir" -name '*.tsv' | wc -l) == 10 ]]
[[ $(grep -c 'Cached process > FUNCTIONAL_PROFILING:humann (' defaults.log) == 2 ]]
echo 'form_humann_merge_tables: [kos, ecs]' > selected.yaml
run_case selected -resume -params-file selected.yaml
[[ $(grep -c 'Cached process > FUNCTIONAL_PROFILING:humann (' selected.log) == 2 ]]
[[ $(find selected/"$dir" -name '*.tsv' | wc -l) == 2 ]]
for t in kos ecs; do
    file="$dir/merged_${t}_humann_v4a.tsv"
    cmp "baseline/$file" "selected/$file"
    diff -u <(printf 'sampleA\nsampleB\n') "selected/$file"
done
run_case off -resume --run_humann_merge false
[[ $(grep -c 'Cached process > FUNCTIONAL_PROFILING:humann (' off.log) == 2 ]]
[[ ! -d off/"$dir" ]]
echo 'form_humann_merge_tables: [ecs]' > bad.yaml
if run_case bad -resume -params-file bad.yaml --run_gbm true >/dev/null; then exit 1; fi
grep -F 'run_gbm requires kos' bad.log

echo 'form_humann_merge_tables: [typo]' > unknown.yaml
if run_case unknown -resume -params-file unknown.yaml >/dev/null; then exit 1; fi
grep -F 'requires a nonempty list' unknown.log
