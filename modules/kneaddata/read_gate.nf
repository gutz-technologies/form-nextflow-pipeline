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
//   paired-end: final pair1, pair2, orphan1, orphan2 (all four required)
//   single-end: final single
// A sample is kept if any of them is positive, so orphan-only samples are kept.
// There is no other threshold. A log with a missing, duplicate, unknown or
// non-count value stops the run.

// [label: count] from one KneadData log; stops the run unless every expected
// "final" count appears exactly once as a non-negative whole number.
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
    if (missing)
        error "ERROR: ${where} has no 'final ${missing.join("', 'final ")}' count"
    return expected.collectEntries { [(it): counts[it]] }
}

// One row per sample that was not profiled. Sorted by the caller, so the file
// is the same for any task completion order. Header-only when none.
process no_reads_after_qc_report {
    tag 'no_reads_after_qc'
    cpus 1
    memory '1 GB'
    publishDir path: { "${params.outdir}/kneaddata" }, mode: 'copy', overwrite: true

    input:
    val rows

    output:
    path 'no_reads_after_qc.tsv', emit: report

    script:
    def quote = { String s -> "'" + s.replace("'", "'\\''") + "'" }
    def lines = ["sample\tlibrary\tfinal_counts"] + rows
    """
    printf '%s\\n' ${lines.collect { quote(it) }.join(' ')} > no_reads_after_qc.tsv
    """
}

workflow QC_READ_GATE {
    take:
    reads  // [ [id, paired_end], cleaned reads ], one per sample (QUALITY_CONTROL.out.reads)
    logs   // [ sample, kneaddata.log ], one per sample (QUALITY_CONTROL.out.logs)

    main:
    checked = reads
        .map { meta, r -> tuple(meta.id.toString(), meta, r) }
        .join(logs.map { s, l -> tuple(s.toString(), l) }, failOnMismatch: true, failOnDuplicate: true)
        .map { sample, meta, r, l -> tuple(meta, r, kneaddataFinalCounts(sample, meta.paired_end as boolean, l)) }
        .branch { meta, r, counts ->
            kept: counts.values().any { it > 0 }
            empty: true
        }

    no_reads_after_qc_report(
        checked.empty
            .map { meta, r, counts ->
                [meta.id.toString(), meta.paired_end ? 'paired' : 'single',
                 counts.collect { k, v -> "${k}=${v}" }.join(';')].join('\t')
            }
            .toSortedList()
    )

    emit:
    reads  = checked.kept.map { meta, r, counts -> tuple(meta, r) }  // same tuples, unchanged
    report = no_reads_after_qc_report.out.report                    // <outdir>/kneaddata/no_reads_after_qc.tsv
}
