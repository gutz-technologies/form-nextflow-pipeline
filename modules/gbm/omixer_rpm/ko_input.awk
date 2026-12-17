# Usage: awk -f ko_input.awk required_kos.txt merged_kos.tsv
BEGIN { FS = OFS = "\t" }
function fail(msg) { print msg > "/dev/stderr"; failed = 1; exit 1 }
FNR == 1 && FILENAME ~ /(^|\/)merged_kos_relab_/ { fail("expected raw KO abundances, got relative abundance") }
NR == FNR { want[$1] = 1; order[++k] = $1; next }
{ sub(/\r$/, "") }
/^# Gene Family/ {
    if (width || NF < 2) fail("expected one KO header with samples")
    width = NF
    for (i = 2; i <= width; i++) {
        if ($i == "" || sample[$i]++) fail("empty or duplicate KO sample column")
        zeros = zeros OFS 0
    }
    $1 = "entry"
    print
    next
}
/^#/ || index($1, "|") || !NF { next }
{
    sub(/:.*/, "", $1)
    if ($1 !~ /^K[0-9][0-9][0-9][0-9][0-9]$/) next
    has_ko = 1
    if (!($1 in want)) next
    if ($1 in row) fail("duplicate unstratified KO at line " FNR)
    if (NF != width) fail("wrong KO column count at line " FNR)
    for (i = 2; i <= width; i++)
        if ($i !~ /^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$/)
            fail("invalid KO abundance at line " FNR)
    row[$1] = $0
}
END {
    if (failed) exit 1
    if (!width || !has_ko) fail("expected a merged table with unstratified KO rows")
    for (j = 1; j <= k; j++) {
        id = order[j]
        print ((id in row) ? row[id] : id zeros)
    }
}
