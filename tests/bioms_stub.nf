#!/usr/bin/env nextflow
nextflow.enable.dsl=2
// Stub run of the BIOM step's process: the merged-table names map to specs.
include { form_bioms } from '../modules/bioms/main.nf'
workflow {
    form_bioms(Channel.fromPath("${projectDir}/bioms/merged_*.tsv").collect())
    form_bioms.out.bioms.flatten().map { it.name }.collect().view { "bioms: ${it.sort()}" }
}
