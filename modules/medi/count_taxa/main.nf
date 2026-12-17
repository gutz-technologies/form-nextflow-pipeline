#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Count D/G/S taxa with Bracken, one task per sample.
process count_taxa {
    label 'medi_low'
    container params.medi_container
    publishDir path: { "${params.outdir}/${subdir}medi/bracken" }, mode: 'copy'
    tag "${sample}"

    input:
    tuple val(sample), path(report)

    val subdir

    output:
    tuple val(sample), path("{D,G,S}/*.b2")

    script:
    """
    # An empty Kraken report is valid. Other failures must fail the task.
    if [[ -s "${report}" ]]; then
        fixk2report.R "${report}" fixed_report.txt
        test -s fixed_report.txt
    fi
    for lev in D G S; do
        mkdir -p \$lev
        output=\$lev/\${lev}_${sample}.b2
        if [[ ! -s "${report}" ]]; then
            : > "\$output"
            continue
        fi
        bracken -d ${params.medi_db} -i fixed_report.txt \\
            -l \$lev -o "\$output" -r 150 \\
            -t 10 -w \$lev/${sample}_bracken.tsv
        # Bracken 2.6 can return success without a file on a missing DB.
        # A header alone means no taxa passed the threshold.
        test -f "\$output"
        if [[ \$(wc -l < "\$output") -le 1 ]]; then
            : > "\$output"
        fi
    done
    """

    stub:
    """
    for lev in D G S; do
        mkdir -p \$lev
        echo stub > \$lev/\${lev}_${sample}.b2
    done
    """
}
