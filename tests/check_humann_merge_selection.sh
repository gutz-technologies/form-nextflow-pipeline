#!/usr/bin/env bash
# FORM's optional HUMAnN selective join (subworkflows/humann_select_merge.nf),
# run through the real entrypoint (main.nf) with mock tools, offline, in one
# Nextflow session. It proves:
#   1. Default full join and resume keep per-sample HUMAnN tasks cached.
#      Set FORM_BASE_REF to compare with a previous checkout of FORM
#      that uses the same pinned bioBakery revision.
#   2. Selection [kos, ecs] with run_humann_merge false reuses those tasks,
#      publishes only merged_kos and merged_ecs, byte-identical to the full
#      join's, and a second selected run caches the join too.
#   3. BIOM and GBM receive only the selected tables.
#   4. run_humann_merge false alone still writes no merged tables.
set -euo pipefail
export NXF_OFFLINE=true
root="$(cd "$(dirname "$0")/.." && pwd)"
base_ref="${FORM_BASE_REF:-}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

fail() { echo "FAIL  $*"; exit 1; }

# ── Both versions run from the same path: task keys include staged paths
# under projectDir (assets/NO_FILE), as on DNAnexus (same build folder).
install_base() {
    if [[ -z "$base_ref" ]]; then
        ln -s "$root" form
        return
    fi
    [[ "$(git -C "$root" rev-parse "$base_ref:biobakery")" == "$(git -C "$root/biobakery" rev-parse HEAD)" ]] ||
        fail "biobakery differs from $base_ref; choose a baseline with the same upstream revision"
    mkdir form
    git -C "$root" archive "$base_ref" | tar -C form -xf -
    rmdir form/biobakery
    ln -s "$root/biobakery" form/biobakery
}
install_this() {
    [[ -n "$base_ref" ]] || return 0
    mv form baseline-form
    mkdir form
    # Copy only workflow sources, including uncommitted edits. Keep the
    # same absolute project path so the test measures workflow changes.
    cp -a "$root"/{assets,bin,conf,main.nf,modules,nextflow.config,subworkflows,workflows} form/
    ln -s "$root/biobakery" form/biobakery
}

# ── Mock tools: deterministic text, distinct per sample and feature ─────────
mkdir bin db
printf '@s1\nA\n+\nI\n' | gzip -n > reads.fastq.gz
cat > bin/kneaddata <<'SH'
#!/usr/bin/env bash
set -eu
if [[ $1 == --version ]]; then echo 'kneaddata v0.12.1'; exit 0; fi
while [[ $1 != --output-prefix ]]; do shift; done
prefix=$2
for kind in paired_1 paired_2 unmatched_1; do : | gzip -n > "${prefix}_$kind.fastq.gz"; done
printf '@toy\nA\n+\nI\n' | gzip -n > "${prefix}_unmatched_2.fastq.gz"
for label in pair1 pair2 orphan1 orphan2; do
    count=0; [[ $label == orphan2 ]] && count=1
    echo "INFO: READ COUNT: final $label : Total reads ( /tmp/toy ): $count.0"
done > "$prefix.log"
SH
printf '#!/usr/bin/env bash\necho "bowtie2 version 2.5.5"\n' > bin/bowtie2
printf '#!/usr/bin/env bash\nls logs > kneaddata_read_count_table.tsv\n' > bin/kneaddata_read_count_table
cat > bin/metaphlan <<'SH'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
    case "$1" in
        --version) echo 'MetaPhlAn version 4.2.5'; exit 0 ;;
        -o) echo "profile $2" > "$2"; shift ;;
        --mapout|--bowtie2out) echo map > "$2"; shift ;;
        --samout) printf '@HD\tVN:1.0\n' > "$2"; shift ;;
    esac
    shift
done
SH
printf '#!/usr/bin/env bash\ncat "$@"\n' > bin/merge_metaphlan_tables.py
cat > bin/humann <<'PY'
#!/usr/bin/env python3
import sys
from pathlib import Path
a = sys.argv
tool = Path(a[0]).name
if '--version' in a:
    print('humann v4.0.0a2'); sys.exit()
arg = lambda flag: a[a.index(flag) + 1]
if tool == 'humann':
    s = arg('--output-basename')
    Path(f'{s}_2_genefamilies.tsv').write_text(f'genefamilies\t{s}\n')
    Path(f'{s}_4_pathabundance.tsv').write_text(f'pathabundance\t{s}\n')
elif tool == 'humann_regroup_table':
    Path(arg('--output')).write_text(arg('--groups') + ':' + Path(arg('--input')).read_text())
elif tool == 'humann_renorm_table':
    Path(arg('--output')).write_text('relab:' + Path(arg('--input')).read_text())
elif tool == 'humann_join_tables':
    parts = sorted(Path(arg('--input')).glob('*.tsv'))
    Path(arg('--output')).write_text(''.join(f'{p.name}\t{p.read_text()}' for p in parts))
PY
for tool in humann_regroup_table humann_renorm_table humann_join_tables; do ln -s humann "bin/$tool"; done
chmod +x bin/*
export PATH="$tmp/bin:$PATH"

echo 'sample,read_1,read_2' > samples.csv
for sample in sampleA sampleB; do
    for mate in 1 2; do cp reads.fastq.gz "${sample}_R$mate.fastq.gz"; done
    echo "$sample,$tmp/${sample}_R1.fastq.gz,$tmp/${sample}_R2.fastq.gz" >> samples.csv
done
touch gbm.jar gbm.txt

cat > common.yaml <<'YAML'
humann_db_location: container
humann_db_chocophlan: /toy
humann_db_protein: /toy
humann_db_utilitymapping: /toy
run_humann_rename: false
humann_regroups:
  - {output_label: kos, groups: uniref90_ko}
  - {output_label: ecs, groups: uniref90_level4ec}
  - {output_label: pfams, groups: uniref90_pfam}
YAML
{ cat common.yaml; printf 'run_humann_merge: false\nform_humann_merge_tables: [kos, ecs]\n'; } > selected.yaml
{ cat common.yaml; printf 'run_humann_merge: false\n'; } > off.yaml
# Only tasks with a Nextflow stub (including BIOM and GBM) use placeholders.
# Both HUMAnN processes run their original scripts with the mock executables.
run() { # name params-file [extra args]
    local name=$1 params=$2; shift 2
    nextflow run "$tmp/form" -resume -ansi-log false -c "$root/tests/stub.config" -stub-run \
        -params-file "$params" --samplesheet "$tmp/samples.csv" --outdir "$tmp/out/$name" \
        --host_genome "$tmp/db" --metaphlan_db "$tmp/db" --form_host_check false --check_inputs false \
        --run_medi false --run_vis false --run_stats false --log_versions false "$@" > "$name.log" 2>&1 ||
        { tail -60 "$name.log"; fail "$name run"; }
}
workdir() { # log process-name: the task directory of its one task
    local h
    h=$(grep -E "\] (Submitted|Cached) process > $2 " "$1" | sed -E 's/^\[([0-9a-f]{2}\/[0-9a-f]{6})\].*/\1/' | sort -u)
    [[ $(wc -w <<< "$h") == 1 ]] || fail "$1: expected one $2 task, got '$h'"
    ls -d "$tmp"/work/"$h"*
}
biom_specs() {
    (cd "out/$1/bioms/bioms" && printf '%s\n' *.biom) | LC_ALL=C sort | tr '\n' ' '
}
humann_cached() { # every per-sample HUMAnN task came from the cache
    [[ $(grep -c 'Cached process > FORM:MGX:FUNCTIONAL_PROFILING:humann (' "$1") == 2 ]] &&
        ! grep -q 'Submitted process > FORM:MGX:FUNCTIONAL_PROFILING:humann (' "$1" ||
        fail "$1: per-sample HUMAnN tasks were not all cached"
}
merged=humann/humann_v4a/merged
listing() { (cd "out/$1/$merged" 2>/dev/null && ls) | tr '\n' ' '; }

# ── 1. Base commit, full join; then this tree, same defaults ───────────────
install_base
run base common.yaml
grep -q 'Submitted process > FORM:MGX:FUNCTIONAL_PROFILING:humann (' base.log || fail 'base run did not run HUMAnN'
[[ $(listing base | wc -w) == 10 ]] || fail "base merged tables: $(listing base)"

install_this
run full common.yaml
humann_cached full.log
diff -r -x pipeline_info -x bioms out/base out/full || fail 'default outputs differ from the baseline'
specs=$(biom_specs base) || exit 1
[[ "$specs" == 'ecs.biom ecs_relab.biom kos.biom kos_relab.biom metaphlan.biom pathabundance.biom pathabundance_relab.biom pfams.biom pfams_relab.biom ' ]] ||
    fail "base BIOM tables: $specs"
[[ "$(biom_specs full)" == "$specs" ]] || fail "BIOM tables differ from the baseline"
echo "ok    resume from ${base_ref:-this tree} reuses HUMAnN; outputs and BIOM tables identical"

# ── 2-3. Selection, with BIOM and GBM ─────────────────────────────────────
run selected selected.yaml --run_gbm true --gbm_jar "$tmp/gbm.jar" --gbm_definitions "$tmp/gbm.txt"
humann_cached selected.log
grep -q 'process > FORM:HUMANN_SELECT_MERGE:humann_join' selected.log || fail 'selective join did not run'
! grep -q 'process > FORM:MGX:FUNCTIONAL_PROFILING:humann_join' selected.log || fail 'bioBakery join ran'
[[ "$(listing selected)" == 'merged_ecs_humann_v4a.tsv merged_kos_humann_v4a.tsv ' ]] ||
    fail "selected merged tables: $(listing selected)"
for t in kos ecs; do
    cmp "out/base/$merged/merged_${t}_humann_v4a.tsv" "out/selected/$merged/merged_${t}_humann_v4a.tsv"
done
diff -r -x merged -x pipeline_info -x gbm -x bioms out/base out/selected || fail 'per-sample outputs differ'
[[ "$(biom_specs selected)" == 'ecs.biom kos.biom metaphlan.biom ' ]] ||
    fail "selected BIOM tables: $(biom_specs selected)"
gbm=$(workdir selected.log FORM:gbm_omixer_rpm) || exit 1
cmp "out/base/$merged/merged_kos_humann_v4a.tsv" "$gbm/merged_kos_humann_v4a.tsv" ||
    fail 'GBM did not get the selected KO table'
run selected_again selected.yaml
humann_cached selected_again.log
grep -q 'Cached process > FORM:HUMANN_SELECT_MERGE:humann_join' selected_again.log || fail 'selective join not cached'
echo 'ok    selection [kos, ecs]: HUMAnN cached, identical tables, BIOM/GBM get only those, join resumes'

# ── 4. Disabled: run_humann_merge false, no selection ──────────────────────
run off off.yaml
humann_cached off.log
! grep -q 'humann_join' off.log || fail 'a join ran with run_humann_merge false'
[[ ! -e out/off/$merged ]] || fail 'disabled mode wrote merged tables'
diff -r -x merged -x pipeline_info -x bioms out/base out/off || fail 'per-sample outputs differ'
[[ "$(biom_specs off)" == 'metaphlan.biom ' ]] || fail "disabled BIOM tables: $(biom_specs off)"
echo 'ok    run_humann_merge false: HUMAnN cached, no merged tables'
