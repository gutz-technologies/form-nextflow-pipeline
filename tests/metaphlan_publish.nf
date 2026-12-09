// Runs bioBakery's real metaphlan process (fake `metaphlan` on PATH) under
// FORM's config, so tests/check_metaphlan_publish.sh can check which files
// conf/publish.config publishes. Nested like FORM:MGX:TAXONOMIC_PROFILING so
// the fully qualified withName selector matches.
include { metaphlan } from '../biobakery/modules/metaphlan/main.nf'

workflow TAXONOMIC_PROFILING {
    take: reads
    main:
    def db = [metaphlan_index: 'idx', metaphlan_version: 'metaphlan_v4',
              metaphlan_db: '/unused', strain_enabled: false]
    metaphlan(reads.map { s, f -> tuple(db, s, f, file("${projectDir}/stub.config")) }, '')
}

workflow MGX {
    take: reads
    main: TAXONOMIC_PROFILING(reads)
}

workflow {
    def fq = file("${projectDir}/../biobakery/tests/data/rawfastq").listFiles().findAll { it.name.endsWith('.fastq.gz') }.sort()[0]
    MGX(channel.of(tuple('s1', fq)))
}
