#!/usr/bin/env bash
# Write the MD5 of every .fastq.gz in the task directory to $1
# (default checksums.md5).
# Lines use the md5sum text format: "<hash>  <filename>", sorted by name.
set -euo pipefail
shopt -s nullglob
out="${1:-checksums.md5}"
files=( *.fastq.gz )
if [ ${#files[@]} -eq 0 ]; then
    : > "$out"
else
    printf '%s\0' "${files[@]}" \
        | xargs -0 md5sum -- \
        | LC_ALL=C sort -k 2 \
        > "$out"
fi
