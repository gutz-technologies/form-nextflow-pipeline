#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Stub run of the MEDI subworkflow on its own, with no databases or tools.
// bioBakery's MGX modules have no stub: blocks, so the full pipeline cannot be
// stub-run; this checks MEDI's wiring and published files instead.
//
//   nextflow run tests/medi_stub.nf -stub-run -c tests/stub.config --outdir <dir>

include { MEDI; MEDI_EXPECTED } from '../subworkflows/medi.nf'

workflow {
    // As in a full run: three samples reach profiling, HUMAnN writes
    // unaligned reads for two. sampleC must reach MEDI as no_input, with
    // neither its cleaned reads nor any classification.
    cleaned = Channel.of('sampleA', 'sampleB', 'sampleC').map { s ->
        tuple([id: s, paired_end: false], file("${workDir}/stub-input/${s}_cleaned.fastq"))
    }
    unaligned = Channel.of('sampleA', 'sampleB').map { s ->
        def f = file("${workDir}/stub-input/${s}_bowtie2_unaligned.fa")
        f.parent.mkdirs()
        f.text = ">r1\nACGT\n"
        tuple('db', s, f)
    }
    MEDI(MEDI_EXPECTED(cleaned, unaligned), Channel.empty(), '')
    MEDI.out.sample_status.subscribe { f ->
        def rows = f.readLines().collect { it.split('\t', -1) }.collectEntries { [it[0], it[1]] }
        assert rows == [sampleA: 'unaligned_reads', sampleB: 'unaligned_reads', sampleC: 'none'] : rows
        log.info 'MEDI stub roster OK'
    }
}
