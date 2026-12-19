#!/usr/bin/env bash
# Check MetaPhlAn publication with and without raw SAM, including cache reuse.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

# Fake tools write the files consumed by the real taxonomic subworkflow.
mkdir bin db
printf '@s1\nA\n+\nI\n' | gzip > reads.fastq.gz
cat > bin/metaphlan <<'SH'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
    case "$1" in
        --version) echo 'MetaPhlAn version 4.2.5'; exit 0 ;;
        -o) echo profile > "$2"; shift ;;
        --mapout|--bowtie2out) echo map > "$2"; shift ;;
        --samout) printf '@HD\tVN:1.0\n' > "$2"; shift ;;
    esac
    shift
done
SH
cat > bin/sample2markers.py <<'SH'
#!/usr/bin/env bash
printf '{}' | bzip2 > strain_markers/marker.json.bz2
SH
cat > bin/merge_metaphlan_tables.py <<'SH'
#!/usr/bin/env bash
cat "$@"
SH
chmod +x bin/*
export PATH="$tmp/bin:$PATH"

check_outputs() {
    local out="$1"
    shift
    sort > expected
    if ! nextflow -C "$root/nextflow.config,$root/tests/stub.config" run "$root/tests/metaphlan_publish.nf" \
        -ansi-log false --reads "$tmp/reads.fastq.gz" --metaphlan_db "$tmp/db" \
        --metaphlan_index idx --outdir "$tmp/$out" "$@" > run.log 2>&1; then
        cat run.log
        exit 1
    fi
    (cd "$out" && find . -path './pipeline_info' -prune -o -type f -print | sort) > actual
    diff -u expected actual
}

check_outputs default -name compressed <<'FILES'
./metaphlan/bzip/s1_idx.sam.bz2
./metaphlan/idx/s1_idx_bowtie2.tsv
./metaphlan/idx/s1_idx_profile.tsv
./metaphlan/merged_metaphlan_profiles.tsv
FILES
bzip2 -t default/metaphlan/bzip/s1_idx.sam.bz2

check_outputs withsam -resume compressed --metaphlan_publish_sam true <<'FILES'
./metaphlan/bzip/s1_idx.sam.bz2
./metaphlan/idx/s1_idx.sam
./metaphlan/idx/s1_idx_bowtie2.tsv
./metaphlan/idx/s1_idx_profile.tsv
./metaphlan/merged_metaphlan_profiles.tsv
FILES
grep 'Cached process > MGX:TAXONOMIC_PROFILING:metaphlan (' run.log
bzip2 -dc withsam/metaphlan/bzip/s1_idx.sam.bz2 | cmp - withsam/metaphlan/idx/s1_idx.sam

cat > multi.yml <<YAML
metaphlan_publish_sam: "false"
run_strain_profiling: true
metaphlan_databases:
  - {metaphlan_db: "$tmp/db", metaphlan_index: idx}
  - {metaphlan_db: "$tmp/db", metaphlan_index: alt}
YAML
check_outputs multi -params-file multi.yml <<'FILES'
./databases/idx/strainphlan/markers/s1.json.bz2
./metaphlan/alt/bzip/s1_alt.sam.bz2
./metaphlan/alt/merged_metaphlan_profiles.tsv
./metaphlan/alt/s1_alt_bowtie2.tsv
./metaphlan/alt/s1_alt_profile.tsv
./metaphlan/idx/bzip/s1_idx.sam.bz2
./metaphlan/idx/merged_metaphlan_profiles.tsv
./metaphlan/idx/s1_idx_bowtie2.tsv
./metaphlan/idx/s1_idx_profile.tsv
FILES
echo 'ok: default, resume with raw SAM, and multi-index strain-marker publication'

# Exercise the generated MGX wiring. Both samples finish QC and get checksums,
# but only the sample with a surviving orphan can reach MetaPhlAn.
cat > bin/kneaddata <<'SH'
#!/usr/bin/env bash
set -eu
if [[ $1 == --version ]]; then echo 'kneaddata v0.12.1'; exit 0; fi
while [[ $1 != --output-prefix ]]; do shift; done
prefix=$2
for kind in paired_1 paired_2 unmatched_1 unmatched_2; do
    : | gzip -n > "${prefix}_$kind.fastq.gz"
done
for label in pair1 pair2 orphan1 orphan2; do
    count=0
    if [[ $prefix == kept_kneaddata && $label == orphan2 ]]; then
        count=1
        printf '@toy\nA\n+\nI\n' | gzip -n > "${prefix}_unmatched_2.fastq.gz"
    fi
    echo "INFO: READ COUNT: final $label : Total reads ( /tmp/toy ): $count.0"
done > "$prefix.log"
SH
printf '#!/usr/bin/env bash\necho "bowtie2 version 2.5.5"\n' > bin/bowtie2
printf '#!/usr/bin/env bash\nls logs > kneaddata_read_count_table.tsv\n' > bin/kneaddata_read_count_table
chmod +x bin/*
echo 'sample,read_1,read_2' > samples.csv
for sample in empty kept; do
    for mate in 1 2; do cp reads.fastq.gz "${sample}_R$mate.fastq.gz"; done
    echo "$sample,$tmp/${sample}_R1.fastq.gz,$tmp/${sample}_R2.fastq.gz" >> samples.csv
done
nextflow run "$root" -c "$root/tests/stub.config" -ansi-log false \
    --samplesheet "$tmp/samples.csv" --outdir "$tmp/mgx" --host_genome "$tmp/db" \
    --metaphlan_db "$tmp/db" --form_host_check false --check_inputs false \
    --run_medi false --run_bioms false --run_functional_profiling false \
    --run_vis false --run_stats false --log_versions false > mgx.log 2>&1 || { tail -45 mgx.log; exit 1; }
grep -q 'TAXONOMIC_PROFILING:metaphlan (kept:' mgx.log
if grep -q 'TAXONOMIC_PROFILING:metaphlan (empty:' mgx.log; then exit 1; fi
[[ $(wc -l < mgx/kneaddata/checksums.md5) == 8 ]]
diff -u <(printf 'sample\tlibrary\tfinal_counts\nempty\tpaired\tpair1=0;pair2=0;orphan1=0;orphan2=0\n') \
    mgx/kneaddata/zero_reads_after_qc.tsv
echo 'ok: MGX keeps both QC records and profiles only the surviving sample'
