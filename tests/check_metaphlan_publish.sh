#!/usr/bin/env bash
# MetaPhlAn publishes its SAM only as bzip/*.sam.bz2 unless
# --metaphlan_publish_sam true (conf/publish.config, issue #23).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$root"

# Fake metaphlan: write the three files the real one would.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/metaphlan" <<'SH'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
  case "$1" in
    -o) echo profile > "$2"; shift ;;
    --mapout|--bowtie2out) echo map > "$2"; shift ;;
    --samout) echo '@HD	VN:1.0' > "$2"; shift ;;
  esac
  shift
done
SH
chmod +x "$tmp/bin/metaphlan"
export PATH="$tmp/bin:$PATH"

run() {  # $1 = outdir, rest = extra args
    local out="$1"; shift
    nextflow run tests/metaphlan_publish.nf -c tests/stub.config -w "$tmp/work" \
        --outdir "$out" -ansi-log false "$@" > "$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
    (cd "$out" && find ./metaphlan -type f | sort)
}

got="$(run "$tmp/default")"
# One database, so bzip/ sits directly under metaphlan/.
want="./metaphlan/bzip/s1_idx.sam.bz2
./metaphlan/idx/s1_idx_bowtie2.tsv
./metaphlan/idx/s1_idx_profile.tsv"
if [ "$got" != "$want" ]; then
    echo "default publish mismatch"; echo "got:"; echo "$got"; echo "want:"; echo "$want"; exit 1
fi
echo "ok: default publishes profile, bowtie2 and .sam.bz2, no raw .sam"

got="$(run "$tmp/withsam" --metaphlan_publish_sam true)"
echo "$got" | grep -qx './metaphlan/idx/s1_idx.sam' || { echo "--metaphlan_publish_sam true did not publish the .sam"; echo "$got"; exit 1; }
echo "ok: --metaphlan_publish_sam true also publishes the raw .sam"
