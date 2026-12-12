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
    # architeuthis exits 1 when there are no mappings to filter. Emit an empty
    # _filtered.k2 instead so the sample flows on (kraken_report → count_taxa)
    # tracked-but-empty rather than being dropped from MEDI by errorStrategy.
    architeuthis mapping filter ${k2} \
        --data-dir ${params.medi_db}/taxonomy \
        --min-consistency 0.95 --max-entropy 0.1 \
        --max-multiplicity 4 \
        --out ${sample}_filtered.k2 \
        || : > ${sample}_filtered.k2
    """

    stub:
    """
    touch ${sample}_filtered.k2
    """
}
