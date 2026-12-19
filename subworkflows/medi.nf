#!/usr/bin/env nextflow
nextflow.enable.dsl=2

include { kraken } from '../modules/medi/kraken/main.nf'
include { architeuthis_filter } from '../modules/medi/architeuthis_filter/main.nf'
include { kraken_report } from '../modules/medi/kraken_report/main.nf'
include { count_taxa } from '../modules/medi/count_taxa/main.nf'
include { merge_taxonomy } from '../modules/medi/merge_taxonomy/main.nf'
include { add_lineage } from '../modules/medi/add_lineage/main.nf'
include { quantify } from '../modules/medi/quantify/main.nf'
include { convert_medi_to_biom } from '../modules/medi/convert_medi_to_biom/main.nf'
include { multiqc } from '../modules/medi/multiqc/main.nf'

// HUMAnN's nucleotide-unaligned reads are already QC'd, single-end FASTA.
// No fastp, study metadata, mapping mode or skipCompleted re-injection.
//
// `reads` carries every expected sample: [sample, reads] for a sample with
// input, [sample, []] for one without. Samples without input are not
// classified; they get medi_status no_input and a zero column in every BIOM.
// MEDI never substitutes other reads for them.
workflow MEDI {
    take:
    reads        // Channel: [sample, reads or []], one per expected sample
    read_counts  // Channel: KneadData read-count table, or empty
    subdir

    main:
    def no_file = file("${projectDir}/assets/NO_FILE")
    def has_reads = { r -> r instanceof List ? !r.isEmpty() : r != null }
    // --medi_reads names HUMAnN's retained unaligned reads; in a full run the
    // input follows --medi_input.
    def input_label = (!params.medi_reads && params.medi_input == 'kneaddata') ? 'cleaned_reads' : 'unaligned_reads'
    def no_input_note = params.medi_reads ? 'in --medi_roster; no reads in --medi_reads'
        : params.medi_input == 'kneaddata' ? 'no cleaned reads' : 'no nucleotide-unaligned FASTA available'

    expected = reads.map { sample, r -> tuple(sample.toString(), has_reads(r) ? r : []) }
    with_input = expected.filter { _sample, r -> has_reads(r) }
    roster = expected.map { sample, r -> has_reads(r) ? "${sample}\t${input_label}\t" : "${sample}\tnone\t${no_input_note}" }
        .collectFile(name: 'medi_roster.tsv', newLine: true, sort: true)
    expected.filter { _sample, r -> !has_reads(r) }.map { sample, _r -> sample }.toList().subscribe { missing ->
        if (missing)
            log.warn "MEDI: ${missing.size()} sample(s) have no input and are recorded as medi_status no_input " +
                     "(${no_input_note}): ${missing.take(20).join(', ')}${missing.size() > 20 ? ' ...' : ''}"
    }

    kraken_out = kraken(with_input, subdir)
    filtered = architeuthis_filter(kraken_out.map { sample, k2, _report -> tuple(sample, k2) }, subdir)
    reports = kraken_report(filtered, subdir)
    counts = count_taxa(reports, subdir)

    // Each sample yields D/G/S files; empty levels cannot be merged.
    by_level = counts.flatMap { _sample, files ->
        files.findAll { it.size() > 0 }.collect { f -> tuple(f.parent.name, f) }
    }.groupTuple()
    merged = merge_taxonomy(by_level, subdir)
    lineage = add_lineage(merged, subdir)
    // Domain-only classifications cannot contribute a food call. Keep D for QC.
    food_levels = lineage.filter { level, _f -> level in ['G', 'S'] }
    taxonomy = food_levels.map { _level, f -> f }.collect()

    // Stubs need no real DB or food tables. Use a bundled placeholder only
    // for the staged table inputs; the real scripts always get the user files.
    foods = workflow.stubRun ? file("${projectDir}/assets/NO_FILE") : file(params.medi_food_matches)
    contents = workflow.stubRun ? file("${projectDir}/assets/NO_FILE") : file(params.medi_food_contents)
    food = quantify(taxonomy, foods, contents, subdir)

    // A sample with input counts as finished once Bracken has run on it.
    completed = Channel.of('# samples whose MEDI Bracken step finished')
        .mix(counts.map { sample, _files -> sample })
        .collectFile(name: 'medi_completed.txt', newLine: true, sort: true)
    biom = convert_medi_to_biom(
        food.ifEmpty([no_file, no_file]),
        roster,
        completed,
        read_counts.ifEmpty(no_file).first(),
        food_levels.count().map { it > 0 },
        subdir)
    qc = multiqc(reports.map { _sample, f -> f }.collect().filter { it.size() > 0 }, subdir)

    emit:
    food_abundance = food.map { abundance, _content -> abundance }
    food_content = food.map { _abundance, content -> content }
    taxonomy_counts = lineage
    bioms = biom.bioms
    food_reads = biom.reads
    sample_status = biom.status
    no_input = biom.no_input
    qc_report = qc
}

// MEDI's input in a full run with --medi_input humann: every sample in
// the cleaned channel, with HUMAnN's nucleotide-unaligned FASTA when HUMAnN
// wrote one and [] (no input) when it did not. Cleaned reads are never used
// in place of a missing FASTA.
workflow MEDI_EXPECTED {
    take:
    cleaned    // Channel: [meta, reads], includes samples with zero reads after QC
    unaligned  // Channel: [db, sample, bowtie2_unaligned.fa]

    main:
    expected = cleaned.map { meta, _r -> meta.id.toString() }.unique().map { s -> tuple(s) }
    reads = expected
        .join(unaligned.map { _db, sample, fa -> tuple(sample.toString(), fa) }, remainder: true)
        .map { sample, fa -> tuple(sample, fa != null ? fa : []) }

    emit:
    reads
}
