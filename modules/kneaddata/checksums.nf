#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// One checksum file for the FASTQ files KneadData publishes under kneaddata/.
// Default (distributed): each sample is hashed in its own task, so no worker
// stages the whole cohort's reads; a small task then merges the per-sample
// lines. Head mode (below) hashes on the Nextflow head instead.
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

// ── Head mode (--kneaddata_checksum_mode head) ────────────────────────────
// The Nextflow head streams each file from the filesystem or dx cat on a
// bounded thread pool. DNAnexus archives .nextflow with the session, so
// this small index travels with -resume even when the head VM changes.
def checksumIdentity(f) {
    // DxPath resolves a path to an immutable object ID. A new object with
    // the same path and size must miss. Avoid an extra describe per file.
    if (f.fileSystem.provider().scheme == 'dx') {
        def id = f.getFileId()
        if (!(id ==~ /file-[A-Za-z0-9]{24}/))
            throw new IOException("Cannot resolve DNAnexus file ID for ${f.name}")
        return f.getContextId() + ':' + id
    }
    if (f.fileSystem.supportedFileAttributeViews().contains('unix')) {
        def a = java.nio.file.Files.readAttributes(f, 'unix:dev,ino,size,ctime,lastModifiedTime')
        return [f.toUri(), a.dev, a.ino, a.size, a.ctime, a.lastModifiedTime].join('|')
    }
    return null  // Unknown version semantics: always hash.
}

def sha256(String text) {
    return java.security.MessageDigest.getInstance('SHA-256').digest(text.getBytes('UTF-8')).encodeHex().toString()
}

// One self-checking line per completed file. A truncated final write or a
// failed task must not discard hashes already saved in the session archive.
def loadChecksumIndex(path) {
    def entries = [:]
    if (path.exists()) {
        path.eachLine { line ->
            def fields = line.split(' ')
            if (fields.size() == 3 && fields[0] ==~ /[0-9a-f]{64}/ &&
                    fields[1] ==~ /[0-9a-f]{32}/ && fields[2] == sha256(fields[0] + ' ' + fields[1]))
                entries[fields[0]] = fields[1]
            else if (line)
                log.warn 'Ignoring invalid KneadData checksum index entry'
        }
    }
    return entries
}

def checksumEntry(f, previous, index) {
    def identity = checksumIdentity(f)
    def key = identity ? sha256(identity) : null
    def hit = key ? previous[key] : null
    def digest = hit ?: fileMd5(f, identity)
    if (!hit && key) {
        if (identity != checksumIdentity(f))
            throw new IOException("File changed during hashing: ${f.name}")
        def record = key + ' ' + digest
        synchronized (index) {
            // Separate the new record even if a prior write lost its final newline.
            java.nio.file.Files.writeString(index, '\n' + record + ' ' + sha256(record) + '\n',
                java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.APPEND)
        }
    }
    return [reused: hit != null, line: digest + '  ' + f.name]
}

def fileMd5(f, identity) {
    def md = java.security.MessageDigest.getInstance('MD5')
    byte[] buf = new byte[1 << 20]
    // Nextaur 1.17's newInputStream localizes a complete file. Read the exact
    // immutable ID used for the cache key and check the CLI exit after EOF.
    def child = f.fileSystem.provider().scheme == 'dx' ?
        new ProcessBuilder('dx', 'cat', identity).redirectError(ProcessBuilder.Redirect.INHERIT).start() : null
    try {
        def source = child ? child.getInputStream() : java.nio.file.Files.newInputStream(f)
        source.withCloseable { stream ->
            int n
            while ((n = stream.read(buf)) != -1)
                md.update(buf, 0, n)
        }
        if (child && child.waitFor() != 0)
            throw new IOException("dx cat failed for ${f.name}")
        return md.digest().encodeHex().toString()
    } finally {
        if (child && child.isAlive()) child.destroyForcibly()
    }
}

// Wait for every hash, sort by file name as `LC_ALL=C sort -k 2` does for
// these ASCII names, and publish <outdir>/kneaddata/checksums.md5.
def publishChecksums(List jobs, pool) {
    try {
        def results = jobs.collect { job ->
            try {
                job.future.get()
            } catch (java.util.concurrent.ExecutionException e) {
                error "ERROR: KneadData checksum failed for ${job.name}: ${e.cause}"
            }
        }
        def hits = results.count { it.reused }
        log.info "KneadData MD5: reused ${hits}, hashed ${results.size() - hits}"
        def lines = results*.line.sort { a, b -> a.substring(34) <=> b.substring(34) }
        def text = lines.join('\n') + '\n'
        return writeChecksums(text)
    } finally {
        pool.shutdownNow()
    }
}

// Never delete a good manifest before its replacement has been written.
// A remote provider may not implement atomic replacement or allow deletes.
def writeChecksums(String text) {
    def dir = file("${params.outdir}/kneaddata")
    dir.mkdirs()
    def target = dir.resolve('checksums.md5')
    def local = dir.fileSystem == java.nio.file.FileSystems.getDefault()
    if (!local && target.exists()) {
        if (target.text == text) return target
        target = dir.resolve("checksums.${sha256(text)}.md5".toString())
        log.warn "Existing remote checksums.md5 differs. Current manifest: ${target.toUriString()}"
        if (target.exists()) {
            if (target.text == text) return target
            error "ERROR: Conflicting checksum manifest at ${target}"
        }
    }
    def tmp = local ? java.nio.file.Files.createTempFile(dir, '.checksums-', '.tmp')
                    : java.nio.file.Files.createTempFile('kneaddata-checksums', '.md5')
    try {
        tmp.text = text
        if (local) {
            java.nio.file.Files.move(tmp, target, java.nio.file.StandardCopyOption.ATOMIC_MOVE,
                                     java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        } else {
            tmp.copyTo(target)
        }
        return target
    } finally {
        java.nio.file.Files.deleteIfExists(tmp)
    }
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

    if (params.kneaddata_checksum_mode == 'head') {
        if (workflow.runName.endsWith('-GET-ENV')) {
            // DNAnexus config pass: read no files.
            checksums = Channel.empty()
        } else if (workflow.stubRun) {
            // Same empty file the distributed stubs publish.
            checksums = fastqs.collect().map { writeChecksums('') }
        } else {
            def index = workflow.launchDir.resolve(".nextflow/form-md5/v1-${workflow.sessionId}.txt")
            index.parent.mkdirs()
            def previous = workflow.resume ? loadChecksumIndex(index) : [:]
            def threads = params.kneaddata_checksum_threads as int
            def pool = java.util.concurrent.Executors.newFixedThreadPool(threads, { Runnable r ->
                def t = new Thread(r, 'kneaddata-md5')
                t.daemon = true
                t
            } as java.util.concurrent.ThreadFactory)
            // Start hashing each sample as KneadData finishes it.
            checksums = fastqs
                .flatMap { sample, files ->
                    files.collect { f -> [name: f.name, future: pool.submit({ -> checksumEntry(f, previous, index) } as java.util.concurrent.Callable)] }
                }
                .toList()
                .filter { jobs ->
                    if (jobs.isEmpty()) pool.shutdown()
                    !jobs.isEmpty()
                }
                .map { jobs -> publishChecksums(jobs, pool) }
        }
    } else {
        kneaddata_md5(fastqs)
        kneaddata_checksums(kneaddata_md5.out.md5.collect())
        checksums = kneaddata_checksums.out.checksums
    }

    emit:
    checksums
}
