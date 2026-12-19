#!/usr/bin/env bash
# Each bad combination of parameters must stop the run before any task starts,
# with its own message. Needs Nextflow only: no tools, databases or reads.
set -uo pipefail
export NXF_OFFLINE=true
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

base=(--readsdir "$root/biobakery/tests/data/rawfastq" --outdir out
      --medi_db /dummy --medi_food_matches /dummy --medi_food_contents /dummy)
gbm=(--run_gbm true --gbm_jar /dummy --gbm_definitions /dummy)
status=0

expect() {
    local want="$1"; shift
    local out
    out=$(nextflow run "$root/main.nf" -preview -ansi-log false "$@" 2>&1)
    if [[ $? -ne 0 && "$out" == *"$want"* ]]; then
        echo "ok    $want"
    else
        echo "FAIL  expected '$want' for: $*"
        status=1
    fi
}

# A valid combination must pass the same checks and wire the workflow.
expect_ok() {
    local what="$1"; shift
    local out
    if out=$(nextflow run "$root/main.nf" -preview -ansi-log false "$@" 2>&1); then
        echo "ok    $what"
    else
        echo "FAIL  $what: $*"; echo "$out" | tail -20
        status=1
    fi
}

expect "FORM runs the mgx workflow only"          "${base[@]}" --workflow mtx
expect "--readsdir or --samplesheet is required"                   --outdir out --medi_db /d --medi_food_matches /d --medi_food_contents /d
expect "give --readsdir or --samplesheet, not both" "${base[@]}" --samplesheet "$root/README.md"
expect "--check_inputs_only true needs"           "${base[@]}" --check_inputs_only true --check_inputs false
expect "--kneaddata_checksum_mode must be distributed or head" "${base[@]}" --kneaddata_checksum_mode local
expect "--kneaddata_checksum_threads must be an integer from 1 to 32" "${base[@]}" --kneaddata_checksum_threads 0
expect "--kneaddata_checksum_threads must be an integer from 1 to 32" "${base[@]}" --kneaddata_checksum_threads 33
expect "medi_input must be humann or kneaddata"   "${base[@]}" --medi_input bogus
expect "medi_input kneaddata requires run_qc"     "${base[@]}" --medi_input kneaddata --run_qc false
expect "medi_input humann requires run_functional_profiling" "${base[@]}" --run_functional_profiling false
expect "requires humann_version humann_v4a"       "${base[@]}" --humann_version humann_v37
expect "run_medi requires: --medi_db"             --readsdir "$root/biobakery/tests/data/rawfastq" --outdir out
expect "run_gbm requires run_functional_profiling" "${base[@]}" --run_medi false --run_functional_profiling false --run_gbm true
expect "--gbm_coverage must be a fraction"          "${base[@]}" "${gbm[@]}" --gbm_coverage 66
expect "run_gbm requires: --gbm_jar"              "${base[@]}" --run_gbm true
expect "run_gbm needs HUMAnN's 'kos' regroup"     "${base[@]}" "${gbm[@]}"
expect "run_gbm needs HUMAnN's merged tables"     "${base[@]}" "${gbm[@]}" --run_humann_merge false
expect "--gbm_kos and --medi_reads"               --outdir out --gbm_kos /d --medi_reads /d
expect "--gbm_kos requires: --gbm_jar"            --outdir out --gbm_kos /d
expect "remove --remove-temp-output"              "${base[@]}" --humann_options=--remove-temp-output
expect "drop the nucleotide-search bypass"        "${base[@]}" --humann_bypass_nucleotide_search true
expect "drop the nucleotide-search bypass"        "${base[@]}" --humann_options=--bypass-nucleotide-search
expect "--medi_reads requires: --medi_db"        --outdir out --medi_reads "$root/tests/medi_reads/*.fa"
expect "applies only with --medi_reads"         "${base[@]}" --medi_roster /dummy
expect "--medi_reads matched no files"           --outdir out --medi_reads "$work/none/*.fa" --medi_db /d --medi_food_matches /d --medi_food_contents /d

# HUMAnN selective join (form_humann_merge_tables). bioBakery's default
# regroups are ecs and rxn; reports are on by default.
sel() { # name yaml-lines...: write a params file, print its path
    local f="$work/$1.yaml"; shift
    printf '%s\n' "$@" > "$f"; echo "$f"
}
quiet=(--run_vis false --run_stats false)
expect "needs run_humann_merge false"             "${base[@]}" "${quiet[@]}" -params-file "$(sel on 'form_humann_merge_tables: [ecs]')"
expect "must be a nonempty YAML list"             "${base[@]}" "${quiet[@]}" --run_humann_merge false --form_humann_merge_tables ecs
expect "must be a nonempty YAML list"             "${base[@]}" "${quiet[@]}" -params-file "$(sel empty 'run_humann_merge: false' 'form_humann_merge_tables: []')"
expect "lists ecs more than once"                 "${base[@]}" "${quiet[@]}" -params-file "$(sel dup 'run_humann_merge: false' 'form_humann_merge_tables: [ecs, ecs]')"
expect "cannot select ecs_relab"                  "${base[@]}" "${quiet[@]}" -params-file "$(sel relab 'run_humann_merge: false' 'form_humann_merge_tables: [ecs, ecs_relab]')"
expect "unknown label(s) typo"                    "${base[@]}" "${quiet[@]}" -params-file "$(sel typo 'run_humann_merge: false' 'form_humann_merge_tables: [typo]')"
expect "unknown label(s) ecs"                     "${base[@]}" "${quiet[@]}" --run_humann_regroup false -params-file "$(sel noregroup 'run_humann_merge: false' 'form_humann_merge_tables: [ecs]')"
expect "form_humann_merge_tables needs run_functional_profiling" "${base[@]}" "${quiet[@]}" --run_medi false --run_functional_profiling false -params-file "$(sel nofp 'run_humann_merge: false' 'form_humann_merge_tables: [ecs]')"
expect "set run_vis false and run_stats false"    "${base[@]}" -params-file "$(sel vis 'run_humann_merge: false' 'form_humann_merge_tables: [ecs]')"
expect "add kos to form_humann_merge_tables"      "${base[@]}" "${quiet[@]}" "${gbm[@]}" -params-file "$(sel gbm 'run_humann_merge: false' 'form_humann_merge_tables: [ecs]')"
dbs=(--host_genome "$root/tests" --form_host_check false --metaphlan_db /x --humann_nucleotide_db /x --humann_protein_db /x)
expect_ok "valid selection"                       "${base[@]}" "${dbs[@]}" "${quiet[@]}" -params-file "$(sel ok 'run_humann_merge: false' 'form_humann_merge_tables: [ecs, genefamilies]')"

fake_host="$work/not_t2t"; mkdir -p "$fake_host"
expect "host_genome must be the hg39T2T Bowtie2 index" "${base[@]}" --host_genome "$fake_host"
expect "FORM requires MetaPhlAn index mpa_vOct22_CHOCOPhlAnSGB_202403" \
  "${base[@]}" --metaphlan_index mpa_vJun23_CHOCOPhlAnSGB_202307

exit $status
