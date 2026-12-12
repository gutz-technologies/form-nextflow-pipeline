#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Summarise filtered Kraken2 reports with MultiQC.
process multiqc {
    label 'medi_low'
    container params.medi_multiqc_container
    publishDir path: { "${params.outdir}/${subdir}medi" }, mode: 'copy'
    tag "multiqc"

    input:
    path reports

    val subdir

    output:
    // Optional: MultiQC 1.35 (the FORM MEDI image) recognises none of the
    // filtered Kraken2 reports and writes no report; that must not fail the run.
    path("multiqc_report.html"), optional: true

    script:
    """
    multiqc . -f
    """

    stub:
    """
    touch multiqc_report.html
    """
}
