#!/usr/bin/env bash
# Runs FORM twice with --store_dir, fake tools (tests/fake_tools) and the
# bioBakery test reads, in separate work directories and without -resume.
# The second run must skip every KneadData, MetaPhlAn and HUMAnN task, still
# produce the merged tables from the stored files, and still log the tools'
# versions (FORM's version tasks run each time). Needs Nextflow and python3.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
# KEEP=1 keeps the scratch folder for debugging.
trap '[[ -n "${KEEP:-}" ]] || rm -rf "$work"' EXIT
cd "$work"

mkdir -p db/host db/mpa db/choco db/prot db/util
cat > fake.config <<EOF
process.beforeScript = 'export PATH="$root/tests/fake_tools:\$PATH"'
EOF
args=(--readsdir "$root/biobakery/tests/data/rawfastq" --run_medi false --run_vis false
      --host_genome "$work/db/host" --form_host_check false --metaphlan_db "$work/db/mpa"
      --humann_db_chocophlan "$work/db/choco" --humann_db_protein "$work/db/prot"
      --humann_db_utilitymapping "$work/db/util" --run_humann_regroup false
      --max_cpus 2 --max_memory 6.GB --store_dir "$work/store")
status=0
fail() { echo "FAIL  $*"; status=1; }
ok()   { echo "ok    $*"; }

for run in 1 2; do
    if ! FORM_FAKE_CALLS="$work/calls$run" nextflow run "$root/main.nf" -ansi-log false \
            -c fake.config -w "work$run" "${args[@]}" --outdir "out$run" > "log$run" 2>&1; then
        cat "log$run"; echo "FAIL  run $run failed"; exit 1
    fi
done

samples=$(ls "$root/biobakery/tests/data/rawfastq" | sed -n 's/_R1\(_001\)\{0,1\}\.fastq\.gz$//p' | sort)
n=$(echo "$samples" | wc -l)
analyses() { grep -cE "^(kneaddata|metaphlan|humann) (-i1|--unpaired|--input|[^-])" "$1" || true; }

# Run 1 ran each tool once per sample; run 2 ran none of them.
[[ $(analyses calls1) -eq $((3 * n)) ]] && ok "run 1 ran KneadData, MetaPhlAn and HUMAnN for $n samples" \
    || fail "run 1 ran $(analyses calls1) tool tasks, expected $((3 * n))"
[[ $(analyses calls2) -eq 0 ]] && ok "run 2 ran none of them" || { fail "run 2 ran:"; grep -v -- --version calls2; }
skipped=$(grep -c '\[skipping\] Stored process' log2 || true)
[[ $skipped -eq $((3 * n)) ]] && ok "run 2 skipped $skipped stored tasks" || fail "run 2 skipped $skipped tasks, expected $((3 * n))"
[[ $(grep -c '\[skipping\] Stored process' log1 || true) -eq 0 ]] && ok "run 1 skipped nothing" || fail "run 1 skipped tasks"

# One folder per sample in the store.
for s in $samples; do
    for f in "kneaddata/$s/${s}_kneaddata.log" \
             "metaphlan/mpa_vOct22_CHOCOPhlAnSGB_202403/$s/${s}_mpa_vOct22_CHOCOPhlAnSGB_202403_profile.tsv" \
             "humann/humann_v4a/$s/${s}_genefamilies_humann_v4a.tsv" \
             "humann/humann_v4a/$s/postprocessed/relab/genefamilies/${s}_genefamilies_relab_humann_v4a.tsv"; do
        [[ -f "store/$f" ]] || fail "store/$f missing"
    done
done

for run in 1 2; do
    # Downstream steps ran from the stored files.
    for f in metaphlan/merged_metaphlan_profiles.tsv kneaddata/merged/kneaddata_read_count_table.tsv \
             humann/humann_v4a/merged/merged_genefamilies_relab_humann_v4a.tsv; do
        [[ -f "out$run/$f" ]] || fail "run $run: out$run/$f missing"
    done
    # A stored relab table must not pick up the other samples' tables.
    rows=$(grep -c . "out$run/humann/humann_v4a/merged/merged_genefamilies_relab_humann_v4a.tsv" 2>/dev/null || echo 0)
    [[ $rows -eq $n ]] || fail "run $run: merged relab table has $rows lines, expected $n"
    # Versions come from FORM's version tasks, not the stored tasks.
    v="out$run/pipeline_info/software_versions.tsv"
    for want in "kneaddata	0.12.1	paired_end_kneaddata" "bowtie2	2.5.5	paired_end_kneaddata" \
                "metaphlan	4.2.5 (fake)	metaphlan" "humann	4.0.0.alpha.2	humann"; do
        grep -qF "$want" "$v" 2>/dev/null || fail "run $run: '$want' not in $v"
    done
    grep -q 'Version check: kneaddata 0.12.1 >= 0.12' "log$run" || fail "run $run: KneadData version check did not run"
done
[[ $status -eq 0 ]] && ok "both runs logged tool versions and merged tables; run 2 from the store"
exit $status
