#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Send a sample to profiling only if KneadData left it at least one read.
//
// A sample whose host removal or trimming leaves nothing still produces a
// cleaned FASTQ (an empty one), and MetaPhlAn/HUMAnN then fail on it. The
// sample's own KneadData log has the final counts, so each sample is decided
// as soon as its QC task finishes: no extra task per sample, no wait for the
// cohort. Callers keep the ungated cleaned channel for everything else.
//
// The counts are the "final" READ COUNT lines KneadData writes:
//   paired-end: final pair1, pair2, orphan1, orphan2 (all four required to exclude)
//   single-end: final single
// A sample is kept if any of them is positive, so orphan-only samples are kept.
// Both mate counts are required. A missing orphan count is safe only if
// another count proves at least one read survived.

// Read the final non-negative whole counts from one log.
def kneaddataFinalCounts(String sample, boolean pairedEnd, logFile) {
    def expected = pairedEnd ? ['pair1', 'pair2', 'orphan1', 'orphan2'] : ['single']
    def where = "KneadData log for sample ${sample} (${logFile})"
    def counts = [:]
    file(logFile).readLines().each { line ->
        if (!line.contains('READ COUNT: final '))
            return
        def m = line =~ /READ COUNT: final (\S+) : .*\): (\S+)\s*$/
        if (!m.find())
            error "ERROR: malformed final READ COUNT line in ${where}: ${line}"
        def (label, value) = [m.group(1), m.group(2)]
        if (!(label in expected))
            error "ERROR: unexpected 'final ${label}' count in ${where} (expected ${expected.join(', ')})"
        if (counts.containsKey(label))
            error "ERROR: duplicate 'final ${label}' count in ${where}"
        if (!(value ==~ /\d+(\.0+)?/))
            error "ERROR: 'final ${label}' count '${value}' in ${where} is not a whole read count"
        counts[label] = new BigInteger(value.tokenize('.')[0])
    }
    def missing = expected.findAll { !counts.containsKey(it) }
    // Some logs omit orphan fields. Never infer zero from an absent count.
    if (counts.values().any { it > 0 })
        missing.removeAll(['orphan1', 'orphan2'])
    if (missing)
        error "ERROR: ${where} has no 'final ${missing.join("', 'final ")}' count"
    return expected.findAll { counts.containsKey(it) }.collectEntries { [(it): counts[it]] }
}

// One row per sample that was not profiled. Sorted by the caller, so the file
// is the same for any task completion order. Header-only when none.
process zero_reads_after_qc_report {
    tag 'zero_reads_after_qc'
    cpus 1
    memory '1 GB'
    publishDir path: { "${params.outdir}/kneaddata" }, mode: 'copy', overwrite: true

    input:
    val rows

    output:
    path 'zero_reads_after_qc.tsv', emit: report

    script:
    def quote = { String s -> "'" + s.replace("'", "'\\''") + "'" }
    def lines = ["sample\tlibrary\tfinal_counts"] + rows
    """
    printf '%s\\n' ${lines.collect { quote(it) }.join(' ')} > zero_reads_after_qc.tsv
    """
}

workflow QC_READ_GATE {
    take:
    reads  // [ [id, paired_end], cleaned reads ], one per sample (QUALITY_CONTROL.out.reads)
    logs   // [ sample, kneaddata.log ], one per sample (QUALITY_CONTROL.out.logs)

    main:
    matched = reads
        .map { meta, r -> tuple(meta.id.toString(), meta, r) }
        .join(logs.map { s, l -> tuple(s.toString(), l) }, failOnMismatch: true, failOnDuplicate: true)

    // A map reads one remote log at a time. Bound parallel I/O on the head
    // without creating a worker per sample or waiting for the cohort.
    def concurrency = 4
    def lanes = (0..<concurrency).collect { lane ->
        matched.filter { sample, meta, r, l -> Math.floorMod(sample.hashCode(), concurrency) == lane }
            .map { sample, meta, r, l -> tuple(meta, r, kneaddataFinalCounts(sample, meta.paired_end as boolean, l)) }
    }
    checked = Channel.empty().mix(*lanes)
        .branch { meta, r, counts ->
            kept: counts.values().any { it > 0 }
            empty: true
        }

    zero_reads_after_qc_report(
        checked.empty
            .map { meta, r, counts ->
                [meta.id.toString(), meta.paired_end ? 'paired' : 'single',
                 counts.collect { k, v -> "${k}=${v}" }.join(';')].join('\t')
            }
            .toSortedList()
    )

    emit:
    reads  = checked.kept.map { meta, r, counts -> tuple(meta, r) }  // same tuples, unchanged
    report = zero_reads_after_qc_report.out.report                    // <outdir>/kneaddata/zero_reads_after_qc.tsv
}
