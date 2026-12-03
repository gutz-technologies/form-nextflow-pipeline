#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// One checksum file for the FASTQ files KneadData publishes under kneaddata/.
// Each sample is hashed in its own task, so no worker stages the whole
// cohort's reads; a small task then merges the per-sample lines.
//
// bioBakery publishes those files from the task directory and does not emit
// them. The paired cleaned channel is the concatenated FASTQ, and publishDir
// drops that file. publishDir itself is asynchronous, so this collects the
// task outputs instead of reading the published directory.
//
// Paired-end publishes four named files. Other FASTQ files in that task
// directory (trimmed intermediates, the concatenated file) are not published.
// Single-end publishes every `${sample}_kneaddata*.fastq.gz`.

def readPath(reads) {
    if (reads instanceof List || reads.getClass().isArray()) {
        if (reads.size() != 1)
            error "ERROR: expected one cleaned FASTQ path, got ${reads}"
        return file(reads[0])
    }
    return file(reads)
}

// Paths are built with resolve(), never "${dir}/name": a remote work dir
// (dx://, s3://) loses its scheme when turned into a string, and file() then
// looks on the local disk.
def publishedKneaddataFastqs(meta, reads) {
    def dir = readPath(reads).parent
    def sample = meta.id.toString()
    if (meta.paired_end) {
        // KneadData concatenates all four files before emitting the cleaned read.
        def expected = ['paired_1', 'paired_2', 'unmatched_1', 'unmatched_2']
            .collect { kind -> dir.resolve("${sample}_kneaddata_${kind}.fastq.gz".toString()) }
        def missing = expected.findAll { !it.exists() }
        if (missing)
            error "ERROR: Missing KneadData FASTQs for ${sample}: ${missing.collect { it.name }.join(', ')}"
        return expected
    }
    def prefix = "${sample}_kneaddata"
    return (dir.listFiles() ?: [])
        .findAll { f -> f.name.startsWith(prefix) && f.name.endsWith('.fastq.gz') && f.isFile() }
}

process kneaddata_md5 {
    tag "$sample"
    cpus 1
    memory '2 GB'

    input:
    tuple val(sample), path(fastqs)

    output:
    path "${sample}.md5", emit: md5

    script:
    """
    kneaddata_checksums.sh '${sample}.md5'
    """

    stub:
    """
    touch '${sample}.md5'
    """
}

// Merge the per-sample lines. Staging under parts/ keeps a sample named
// "checksums" from colliding with the output.
process kneaddata_checksums {
    tag 'checksums'
    cpus 1
    memory '2 GB'
    publishDir path: { "${params.outdir}/kneaddata" }, mode: 'copy', overwrite: true

    input:
    path parts, stageAs: 'parts/*'

    output:
    path 'checksums.md5', emit: checksums

    script:
    '''
    LC_ALL=C sort -k 2 parts/* > checksums.md5
    '''

    stub:
    '''
    touch checksums.md5
    '''
}

workflow KNEADDATA_CHECKSUMS {
    take:
    cleaned   // [ [id, paired_end], cleaned reads ], one item per sample

    main:
    fastqs = cleaned.map { meta, reads ->
        def found = publishedKneaddataFastqs(meta, reads)
        if (!found)
            error "ERROR: KneadData published no FASTQ for sample ${meta.id} (looked in ${readPath(reads).parent})."
        tuple(meta.id.toString(), found)
    }

    kneaddata_md5(fastqs)
    kneaddata_checksums(kneaddata_md5.out.md5.collect())

    emit:
    checksums = kneaddata_checksums.out.checksums
}
