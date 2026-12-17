#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Filter Kraken2 mappings by consistency, entropy and multiplicity.
process architeuthis_filter {
    label 'medi_low'
    container params.medi_container
    // The filtered per-read .k2 is about the size of the input (~2 GB per MARBLES
    // sample) and only feeds kraken_report; nf-reads-profiler never published it.
    publishDir path: { "${params.outdir}/${subdir}medi/architeuthis" }, mode: 'copy', enabled: params.medi_publish_filtered_k2
    tag "$sample"

    input:
    tuple val(sample), path(k2)

    val subdir

    output:
    tuple val(sample), path("${sample}_filtered.k2")

    script:
    """
    # Avoid masking a tool or database failure as a valid zero observation.
    # Kraken2 uses C for classified reads and U for unclassified reads.
    if grep -q '^C[[:space:]]' "${k2}"; then
        architeuthis mapping filter ${k2} \
            --data-dir ${params.medi_db}/taxonomy \
            --min-consistency 0.95 --max-entropy 0.1 \
            --max-multiplicity 4 \
            --out ${sample}_filtered.k2
    elif [[ \$? == 1 ]]; then
        : > ${sample}_filtered.k2
    else
        exit 1
    fi
    """

    stub:
    """
    touch ${sample}_filtered.k2
    """
}
