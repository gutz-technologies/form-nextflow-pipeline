#!/usr/bin/env nextflow
nextflow.enable.dsl=2
// Stub run of the BIOM step's process: the merged-table names map to specs.
include { form_bioms } from '../modules/bioms/main.nf'
params.bioms_stratified = false
params.bioms_container = null
params.dnanexus_humann_container = null
params.humann_container = null

workflow {
    form_bioms(Channel.fromPath("${projectDir}/bioms/merged_*.tsv").collect())
    form_bioms.out.bioms.flatten().map { it.name }.collect().view { files ->
        def expected = ['kos', 'kos_relab', 'pathabundance']
        if (params.bioms_stratified) expected += expected.collect { "${it}_stratified" }
        expected.add('metaphlan')
        assert files.sort() == expected.collect { "${it}.biom".toString() }.sort()
        "bioms: ${files}"
    }
}
