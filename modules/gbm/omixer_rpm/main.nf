#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Gut-brain modules (GBMs) from HUMAnN's merged KO table with omixer-rpm.
// Same method as the CHILD, BIS and GEMMA TRE production runs
// (nf-reads-profiler infra/gbm_mapping.md): KO-only evidence, Raes Lab GBM
// definitions minus MGB012 (55 modules, 157 KOs), unstratified KOs on
// HUMAnN's own abundance scale (no extra normalization), Omixer 1.2 with
// coverage 0.66, complex rule "all", median score estimator.
// Input: the merged RPK table of HUMAnN's 'kos' regroup
// (humann/<version>/merged/merged_kos_<version>.tsv).
process gbm_omixer_rpm {
    label 'gbm'
    container params.gbm_container
    publishDir path: { "${params.outdir}/gbm${db ? "/databases/${db}" : ""}" }, mode: 'copy'
    tag "${db}"

    input:
    tuple val(db), path(kos)
    path jar
    path definitions

    output:
    tuple val(db), path("gbm_modules_abundance.tsv"), path("gbm_modules_coverage.tsv"), emit: modules
    tuple val(db), path("gbm_ko_input.tsv"), path("GBM.55.txt"), path("gbm_provenance.tsv"), emit: provenance

    script:
    """
    set -euo pipefail
    echo "${params.gbm_jar_sha256}  ${jar}" | sha256sum -c -
    echo "${params.gbm_definitions_sha256}  ${definitions}" | sha256sum -c -

    # Definitions: blocks of "MODULE<TAB>name", step lines, then "///".
    # The last block has no trailing "///"; drop MGB012 as in production.
    awk -v drop=MGB012 '
        function flush() { if (n && !skip) { for (i = 1; i <= n; i++) print buf[i]; print "///"; kept++ } n = 0 }
        /^\\/\\/\\/\$/ { flush(); next }
        NF == 0 { next }
        { if (n == 0) { split(\$0, h, "\\t"); skip = (h[1] == drop) } buf[++n] = \$0 }
        END { flush(); if (kept != 55) { print "expected 55 GBM definitions, got " kept > "/dev/stderr"; exit 1 } }
    ' ${definitions} > GBM.55.txt

    # Every KO named in a step (alternatives are tab-separated, complexes comma-separated).
    awk -F'[\\t,]' '/^\\/\\/\\/\$/ { head = 1; next } NR == 1 || head { head = 0; next }
        { for (i = 1; i <= NF; i++) if (\$i ~ /^K[0-9][0-9][0-9][0-9][0-9]\$/) print \$i }' GBM.55.txt \\
        | sort -u > required_kos.txt
    test "\$(wc -l < required_kos.txt)" -eq 157 || { echo "expected 157 required KOs" >&2; exit 1; }

    # Unstratified KO rows only (no UNGROUPED, no "|" species rows); missing KOs are zero.
    awk -F'\\t' -v OFS='\\t' '
        NR == FNR { want[\$1] = 1; order[++k] = \$1; next }
        /^# Gene Family/ { ns = NF - 1; \$1 = "entry"; print; next }
        /^#/ || index(\$1, "|") { next }
        { id = \$1; sub(/:.*/, "", id); if (id in want) row[id] = \$0 }
        END {
            if (!ns) { print "no header line in KO table" > "/dev/stderr"; exit 1 }
            for (j = 1; j <= k; j++) {
                id = order[j]
                if (id in row) { split(row[id], f, "\\t"); line = id; for (c = 2; c <= ns + 1; c++) line = line OFS f[c]; print line }
                else { line = id; for (c = 1; c <= ns; c++) line = line OFS 0; print line }
            }
        }' required_kos.txt ${kos} > gbm_ko_input.tsv

    java -Xmx${task.memory.toGiga() > 1 ? task.memory.toGiga() - 1 : 1}g -jar ${jar} \\
        -a 1 -i gbm_ko_input.tsv -d GBM.55.txt -o modules \\
        -c ${params.gbm_coverage} --complex-rule all -s median -e 2 -t ${task.cpus}
    cp modules/modules.tsv gbm_modules_abundance.tsv
    cp modules/modules-coverage.tsv gbm_modules_coverage.tsv

    {
        printf 'item\\tvalue\\n'
        printf 'scope\\tKO-only partial GBM annotation; eggNOG/TIGRFAM not used\\n'
        printf 'database_context\\t%s\\n' "${db}"
        printf 'omixer_settings\\t-a 1 -c ${params.gbm_coverage} --complex-rule all -s median -e 2\\n'
        printf 'excluded_modules\\tMGB012\\n'
        printf 'normalization\\tnone (HUMAnN merged KO table scale)\\n'
        printf 'java\\t%s\\n' "\$(java -version 2>&1 | head -1)"
        for f in ${jar} ${definitions} ${kos} GBM.55.txt gbm_ko_input.tsv gbm_modules_abundance.tsv gbm_modules_coverage.tsv; do
            printf 'sha256:%s\\t%s\\n' "\$f" "\$(sha256sum "\$f" | cut -d' ' -f1)"
        done
    } > gbm_provenance.tsv
    """

    stub:
    """
    touch gbm_modules_abundance.tsv gbm_modules_coverage.tsv gbm_ko_input.tsv GBM.55.txt gbm_provenance.tsv
    """
}
