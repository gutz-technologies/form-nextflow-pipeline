#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Versions for KneadData (and its Bowtie2), MetaPhlAn and HUMAnN, which
// bioBakery's processes report per task and FORM's shim/ copies do not.
// Each alias is the bioBakery process name, so site profiles configure the
// task the same way; see modules/form_versions/main.nf.
include { kneaddata_version as paired_end_kneaddata } from '../modules/form_versions/main.nf'
include { kneaddata_version as single_end_kneaddata } from '../modules/form_versions/main.nf'
include { metaphlan_version as metaphlan }            from '../modules/form_versions/main.nf'
include { humann_version    as humann }               from '../modules/form_versions/main.nf'

workflow FORM_TOOL_VERSIONS {

    take:
    reads   // Channel: [ [id: sample, paired_end: bool], reads ], the reads MGX profiles

    main:
    // Each task waits only for the first sample, so the versions (and FORM's
    // KneadData minimum-version check) arrive as the tools start. A library
    // type with no samples reports nothing, as bioBakery's tasks did.
    def first_of = { ch -> ch.first().map { meta, r -> meta.id } }
    if (params.run_qc) {
        paired_end_kneaddata(first_of(reads.filter { meta, r -> meta.paired_end }))
        single_end_kneaddata(first_of(reads.filter { meta, r -> !meta.paired_end }))
    }
    if (!params.stop_after_qc && params.run_taxonomic_profiling)
        metaphlan(first_of(reads))
    if (!params.stop_after_qc && params.run_functional_profiling)
        humann(first_of(reads))
}
