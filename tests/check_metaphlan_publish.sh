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
