#!/usr/bin/env nextflow
nextflow.enable.dsl = 2

// Synthetic checks for modules/kneaddata/read_gate.nf; see tests/check_qc_read_gate.sh.
//   --scenario ok | all_kept | all_empty | duplicate_log | missing_log   --outdir <dir>
//
// Every run first checks the log parser on positive, zero, orphan-only,
// single-end and malformed counts, then gates a toy cohort and writes the
// kept samples to <outdir>/kept.tsv (absent when none are kept).

include { QC_READ_GATE; kneaddataFinalCounts } from '../modules/kneaddata/read_gate.nf'

params.scenario = 'ok'

def kdLine(label, value) {
    "06/10/2026 10:56:20 PM - kneaddata.utilities - INFO: READ COUNT: final ${label} : " +
    "Total reads after merging results from multiple databases ( /tmp/toy.fastq ): ${value}"
}

// A KneadData-like log: earlier-stage counts (ignored), then the given final counts.
def kdLog(dir, String name, Map finals, List extra = []) {
    def f = dir.resolve("${name}_kneaddata.log".toString())
    def lines = [
        "06/10/2026 10:55:57 PM - kneaddata.utilities - INFO: READ COUNT: raw pair1 : Initial number of reads ( /tmp/raw.fastq ): 100.0",
        "06/10/2026 10:56:20 PM - kneaddata.utilities - INFO: READ COUNT: decontaminated Homo_sapiens pair1 : Total reads after removing those found in reference database ( /tmp/x.fastq ): 7.0",
    ] + finals.collect { k, v -> kdLine(k, v) } + extra
    f.text = lines.join('\n') + '\n'
    return f
}

def paired(p1, p2, o1, o2) { [pair1: p1, pair2: p2, orphan1: o1, orphan2: o2] }

def counts(String sample, boolean pe, f) {
    kneaddataFinalCounts(sample, pe, f).collectEntries { k, v -> [(k): v as long] }
}

def expectError(String what, Closure c) {
    try {
        c()
    } catch (Exception e) {
        // Imported DSL2 functions can wrap the Nextflow error in reflection.
        while (e instanceof java.lang.reflect.InvocationTargetException && e.cause)
            e = e.cause
        assert e.message?.contains('ERROR:'): "${what}: unexpected ${e}"
        log.info "rejects ${what}: ${e.message}"
        return
    }
    throw new AssertionError("parser accepted ${what}")
}

def checkParser(dir) {
    assert counts('pos', true, kdLog(dir, 'pos', paired('10.0', '10.0', '0.0', '1.0'))) == [pair1: 10, pair2: 10, orphan1: 0, orphan2: 1]
    assert counts('zero', true, kdLog(dir, 'zero', paired('0.0', '0.0', '0.0', '0.0'))).values().sum() == 0
    assert counts('orphan', true, kdLog(dir, 'orphan', paired('0.0', '0.0', '3.0', '0.0'))) == [pair1: 0, pair2: 0, orphan1: 3, orphan2: 0]
    assert counts('se', false, kdLog(dir, 'se', [single: '34617.0'])) == [single: 34617]
    assert counts('sezero', false, kdLog(dir, 'sezero', [single: '0'])) == [single: 0]

    expectError('NA count')           { counts('na', true, kdLog(dir, 'na', paired('NA', '0.0', '0.0', '0.0'))) }
    expectError('negative count')     { counts('neg', false, kdLog(dir, 'neg', [single: '-1.0'])) }
    expectError('fractional count')   { counts('frac', false, kdLog(dir, 'frac', [single: '1.5'])) }
    assert counts('short', true, kdLog(dir, 'short', [pair1: '1', pair2: '1'])) == [pair1: 1, pair2: 1]
    expectError('missing orphan2')    { counts('miss', true, kdLog(dir, 'miss', [pair1: '0', pair2: '0', orphan1: '0'])) }
    expectError('missing mate')       { counts('mate', true, kdLog(dir, 'mate', [pair1: '1', orphan1: '1'])) }
    expectError('no final counts')    { counts('none', false, kdLog(dir, 'none', [:])) }
    expectError('duplicate pair1')    { counts('dup', true, kdLog(dir, 'dup', paired('1', '1', '0', '0'), [kdLine('pair1', '0.0')])) }
    expectError('pair label in SE')   { counts('sepair', false, kdLog(dir, 'sepair', [single: '1', pair1: '1'])) }
    expectError('single label in PE') { counts('pesingle', true, kdLog(dir, 'pesingle', paired('1', '1', '0', '0') + [single: '2'])) }
    expectError('truncated line')     { counts('trunc', false, kdLog(dir, 'trunc', [:], ['x - INFO: READ COUNT: final single : Total reads'])) }
    log.info 'parser checks OK'
}

workflow {
    def tmp = java.nio.file.Files.createTempDirectory(workflow.workDir, 'qc_read_gate')
    checkParser(tmp)

    // sample: [paired_end, final counts]
    def cohort = params.scenario == 'all_empty'
        ? [zeroP: [true, paired('0.0', '0.0', '0.0', '0.0')], zeroS: [false, [single: '0.0']]]
        : [posP:    [true,  paired('5.0', '5.0', '0.0', '0.0')],
           zeroP:   [true,  paired('0.0', '0.0', '0.0', '0.0')],
           orphanP: [true,  paired('0.0', '0.0', '0.0', '2.0')],
           posS:    [false, [single: '9.0']],
           zeroS:   [false, [single: '0.0']]]

    if (params.scenario == 'all_kept')
        cohort = cohort.findAll { s, v -> !s.startsWith('zero') }

    def inputs = cohort.collect { s, v ->
        def r = tmp.resolve("${s}_kneaddata.fastq.gz".toString())
        r.text = ''
        [[id: s, paired_end: v[0]], r, kdLog(tmp, s, v[1])]
    }
    def logItems = inputs.collect { it -> [it[0].id, it[2]] }
    if (params.scenario == 'duplicate_log') logItems = logItems + [logItems[0]]
    if (params.scenario == 'missing_log')   logItems = logItems.drop(1)
    def original = inputs.collectEntries { it -> [(it[0].id): [it[0], it[1]]] }

    QC_READ_GATE(
        Channel.fromList(inputs.collect { it -> tuple(it[0], it[1]) }),
        Channel.fromList(logItems.reverse())
    )

    QC_READ_GATE.out.reads
        .map { meta, r ->
            // The gate hands back the tuple it was given, untouched.
            assert [meta, r] == original[meta.id]: "changed tuple for ${meta.id}: ${[meta, r]}"
            "${meta.id}\t${meta.paired_end}\t${r.name}"
        }
        .collectFile(name: 'kept.tsv', storeDir: params.outdir, newLine: true, sort: true)
}
