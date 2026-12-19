#!/usr/bin/env nextflow
nextflow.enable.dsl=2
// bioBakery's tool steps send their versions to the `versions` topic. Topic
// channels are stable from Nextflow 25.04, and 25.10 rejects the old
// `nextflow.preview.topic` flag, so FORM needs Nextflow 25.04 or later.

include { FORM }       from './workflows/form.nf'
include { gbm_omixer_rpm } from './modules/gbm/omixer_rpm/main.nf'
include { run_header } from './biobakery/modules/utils/version_log/main.nf'
include { MEDI }       from './subworkflows/medi.nf'

workflow {

    log.info run_header()

    if (params.gbm_kos && params.medi_reads)
        error "ERROR: --gbm_kos and --medi_reads are separate standalone modes."
    // ── GBM only, from an existing merged KO table ─────────────────────────
    // --gbm_kos skips MGX and MEDI: no reads or other databases are needed.
    if (params.gbm_kos) {
        checkGbmInputs('--gbm_kos')
        gbm_omixer_rpm(Channel.value(tuple('', file(params.gbm_kos, checkIfExists: true))),
                       file(params.gbm_jar, checkIfExists: true),
                       file(params.gbm_definitions, checkIfExists: true))
        return
    }

    // ── MEDI only, on reads an earlier run kept ───────────────────────────
    // --medi_reads: a glob of FASTA/FASTQ files, or a .txt list with one
    // path per line, or `sample<TAB>path[<TAB>path...]`. Skips MGX entirely.
    // --medi_roster (optional) lists every expected sample, so a sample with
    // no retained unaligned reads is still reported (medi_status no_input).
    if (params.medi_reads) {
        // DNAnexus runs Nextflow twice: first as `<job>-GET-ENV`, only to read
        // the config. With the dnanexus executor that pass stops early; with the
        // local executor (dnanexus_medi_local) it would run every task, and the
        // real pass would then fail to overwrite what it published. Skip it.
        if (workflow.runName.endsWith('-GET-ENV')) {
            log.info "DNAnexus config pass (${workflow.runName}): no tasks run."
            return
        }
        def missing = ['medi_db', 'medi_food_matches', 'medi_food_contents'].findAll { !params[it] }
        if (missing)
            error "ERROR: --medi_reads requires: " + missing.collect { "--${it}" }.join(', ')
        def counts = params.medi_kneaddata_counts
            ? Channel.fromPath(params.medi_kneaddata_counts.toString(), checkIfExists: true)
            : Channel.empty()
        MEDI(mediReads(params.medi_reads.toString(), params.medi_roster?.toString()), counts, '')
        return
    }

    // A full run takes its roster and KneadData counts from its own stages.
    def mediOnly = ['medi_roster', 'medi_kneaddata_counts'].findAll { params[it] }
    if (mediOnly)
        error "ERROR: " + mediOnly.collect { "--${it}" }.join(', ') + " applies only with --medi_reads; " +
              "a full run takes the samples and KneadData counts from its own stages."

    // ── bioBakery's checks for an MGX run ─────────────────────────────────
    // bioBakery keeps these inline in its own main.nf, which cannot be
    // included, so they are repeated here for the one workflow FORM runs.
    if (params.workflow != 'mgx')
        error "ERROR: FORM runs the mgx workflow only (got ${params.workflow})."
    // bioBakery's read_input takes either a folder or a samplesheet
    // (sample,read_1,read_2). A samplesheet is how a cleanup run picks out
    // some samples and keeps their IDs, so their cached tasks are reused.
    if (!params.readsdir && !params.samplesheet)
        error "ERROR: --readsdir or --samplesheet is required. Example: --readsdir /path/to/fastqs"
    if (params.readsdir && params.samplesheet)
        error "ERROR: give --readsdir or --samplesheet, not both."
    if (params.check_inputs_only && !params.check_inputs)
        error "ERROR: --check_inputs_only true needs --check_inputs true."
    if (!(params.kneaddata_checksum_mode in ['distributed', 'head']))
        error "ERROR: --kneaddata_checksum_mode must be distributed or head (got ${params.kneaddata_checksum_mode})."
    def md5Threads = params.kneaddata_checksum_threads.toString()
    if (!md5Threads.isInteger() || !(md5Threads.toInteger() in 1..32))
        error "ERROR: --kneaddata_checksum_threads must be an integer from 1 to 32 (got ${md5Threads})."

    // ── KneadData host reference: FORM requires hg39T2T ───────────────────
    // Checked only for a local directory; remote URIs (s3://, dx://) are
    // staged later and must be verified where they are built.
    if (params.run_qc && !params.check_inputs_only && params.form_host_check && params.host_genome) {
        def hosts = params.host_genome.toString().split(',')*.trim()
        def local = hosts.findAll { !(it =~ /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//) }
        def suffixes = ['1.bt2', '2.bt2', '3.bt2', '4.bt2', 'rev.1.bt2', 'rev.2.bt2']
        def found = local.any { dir ->
            suffixes.every { file("${dir}/${params.form_host_prefix}.${it}").exists() }
        }
        if (local && !found)
            error "ERROR: host_genome must be the hg39T2T Bowtie2 index (${params.form_host_prefix}.*.bt2); " +
                  "none found in ${local.join(', ')}. See docs/reference/kneaddata-host.md, " +
                  "or set --form_host_check false for a non-human host."
    }

    // ── MetaPhlAn reference: FORM uses the Hugemiler-supplied Oct22 build ──
    if (params.run_taxonomic_profiling && params.form_metaphlan_index_check &&
        params.metaphlan_index != params.form_metaphlan_index)
        error "ERROR: FORM requires MetaPhlAn index ${params.form_metaphlan_index}; " +
              "got ${params.metaphlan_index}. Do not use the generic vJun23 default."

    // ── HUMAnN selective merge (subworkflows/humann_select_merge.nf) ────────
    if (params.form_humann_merge_tables != null)
        checkHumannMergeTables()

    // ── MEDI ──────────────────────────────────────────────────────────────
    if (params.run_medi) {
        if (!(params.medi_input in ['humann', 'kneaddata']))
            error "ERROR: medi_input must be humann or kneaddata (got ${params.medi_input})."
        if (params.medi_input == 'kneaddata' && !params.run_qc)
            error "ERROR: medi_input kneaddata requires run_qc true."
        if (params.medi_input == 'humann' && !params.run_functional_profiling)
            error "ERROR: medi_input humann requires run_functional_profiling true."
        if (params.medi_input == 'humann' && params.humann_version != 'humann_v4a')
            error "ERROR: medi_input humann requires humann_version humann_v4a."
        def missing = ['medi_db', 'medi_food_matches', 'medi_food_contents'].findAll { !params[it] }
        if (missing)
            error "ERROR: run_medi requires: " + missing.collect { "--${it}" }.join(', ')
    }

    // With medi_input humann, MEDI consumes HUMAnN's retained nucleotide-unaligned reads.
    if (params.run_medi && params.medi_input == 'humann' && (params.humann_options ?: '').contains('--remove-temp-output')) {
        error "ERROR: run_medi requires HUMAnN temp reads; remove --remove-temp-output from humann_options."
    }
    // Bypassing the nucleotide search means HUMAnN never writes those reads.
    if (params.run_medi && params.medi_input == 'humann' &&
        (params.humann_bypass_nucleotide_search || (params.humann_options ?: '').contains('--bypass-nucleotide-search'))) {
        error "ERROR: medi_input humann needs HUMAnN's nucleotide-unaligned reads; drop the nucleotide-search bypass or use --medi_input kneaddata."
    }

    // ── GBM ───────────────────────────────────────────────────────────────
    if (params.run_gbm && !params.check_inputs_only && !params.stop_after_qc) {
        if (!params.run_functional_profiling)
            error "ERROR: run_gbm requires run_functional_profiling true."
        checkGbmInputs('run_gbm')
        if (params.form_humann_merge_tables != null && !('kos' in params.form_humann_merge_tables))
            error "ERROR: run_gbm needs the merged KO table; add kos to form_humann_merge_tables."
        if (params.form_humann_merge_tables == null && !params.run_humann_merge)
            error "ERROR: run_gbm needs HUMAnN's merged tables (run_humann_merge true)."
        if (!params.run_humann_regroup || !(params.humann_regroups ?: []).any { it.output_label == 'kos' })
            error "ERROR: run_gbm needs HUMAnN's 'kos' regroup (humann_regroups with output_label kos)."
    }

    FORM()
}

// form_humann_merge_tables: a YAML list of HUMAnN output labels to join,
// instead of bioBakery's join of every table. Exactly one join runs, so
// run_humann_merge must be false. Labels are the active regroup mappings'
// output_label values, genefamilies and pathabundance.
def checkHumannMergeTables() {
    def selected = params.form_humann_merge_tables
    def regroups = params.run_humann_regroup && params.humann_regroups instanceof List
        ? params.humann_regroups.findAll { it instanceof Map && it.output_label }.collect { it.output_label.toString() }
        : []
    def allowed = ['genefamilies', 'pathabundance'] + regroups
    if (!(selected instanceof List) || !selected || !selected.every { it instanceof CharSequence })
        error "ERROR: form_humann_merge_tables must be a nonempty YAML list of labels, e.g. [kos, ecs], " +
              "set in a -params-file (got ${selected instanceof CharSequence ? "the string '${selected}'" : selected}). " +
              "Leave it null to join every table."
    def labels = selected*.toString()
    if (params.run_humann_merge)
        error "ERROR: form_humann_merge_tables needs run_humann_merge false; with true, bioBakery also joins every table."
    if (!params.run_functional_profiling)
        error "ERROR: form_humann_merge_tables needs run_functional_profiling true."
    def dup = labels.countBy { it }.findAll { k, v -> v > 1 }.keySet()
    if (dup)
        error "ERROR: form_humann_merge_tables lists ${dup.join(', ')} more than once."
    def relab = labels.findAll { it.endsWith('_relab') }
    if (relab)
        error "ERROR: form_humann_merge_tables cannot select ${relab.join(', ')}: bioBakery does not emit per-sample " +
              "_relab tables. Use run_humann_merge true without form_humann_merge_tables for them."
    def unknown = labels.findAll { !(it in allowed) }
    if (unknown)
        error "ERROR: form_humann_merge_tables has unknown label(s) ${unknown.join(', ')}; choose from ${allowed.join(', ')}."
    if (params.run_vis || params.run_stats)
        error "ERROR: form_humann_merge_tables: bioBakery's reports read only its own full HUMAnN join; " +
              "set run_vis false and run_stats false."
    log.info "HUMAnN: joining only ${labels.join(', ')} (form_humann_merge_tables)"
}

def checkGbmInputs(String mode) {
    def missing = ['gbm_jar', 'gbm_definitions'].findAll { !params[it] }
    if (missing)
        error "ERROR: ${mode} requires: " + missing.collect { "--${it}" }.join(', ')
    def cutoff = params.gbm_coverage?.toString()
    if (!cutoff?.isBigDecimal() || cutoff.toBigDecimal() < 0 || cutoff.toBigDecimal() > 1)
        error "ERROR: --gbm_coverage must be a fraction between 0 and 1."
}

// [sample, reads] for --medi_reads. The sample is the file name without
// HUMAnN's `_bowtie2_unaligned` suffix and the read extension, unless a list
// line names it. Duplicate sample names stop the run. With a roster, each
// roster sample without reads is added as [sample, []] (no input), and reads
// for a sample the roster does not list stop the run.
def mediReads(String spec, String rosterPath = null) {
    def strip = { String n -> n.replaceAll(/\.(fa|fasta|fna|fq|fastq)(\.gz)?$/, '').replaceAll(/_bowtie2_unaligned$/, '') }
    def pairs
    if (spec.endsWith('.txt')) {
        pairs = file(spec, checkIfExists: true).readLines()*.trim().findAll { it && !it.startsWith('#') }.collect { line ->
            def cols = line.split('\t')
            if (cols.size() == 1) {
                def f = file(cols[0], checkIfExists: true)
                return tuple(strip(f.name), f)
            }
            // sample<TAB>path[<TAB>path...]: several files are classified as one sample.
            def fs = cols[1..-1].collect { file(it, checkIfExists: true) }
            tuple(cols[0], fs.size() == 1 ? fs[0] : fs)
        }
    } else {
        def found = file(spec)
        pairs = (found instanceof List ? found : [found]).findAll { it.exists() }.collect { f -> tuple(strip(f.name), f) }
    }
    // With a roster, no files at all is a valid (all no-input) cohort.
    if (!pairs && !rosterPath)
        error "ERROR: --medi_reads matched no files: ${spec}"
    if (!pairs)
        log.warn "MEDI only: --medi_reads matched no files (${spec}); every --medi_roster sample is no_input"
    def dup = pairs.countBy { it[0] }.findAll { k, v -> v > 1 }.keySet()
    if (dup)
        error "ERROR: --medi_reads has ${dup.size()} duplicate sample name(s); name them in a list file (sample<TAB>path)."
    if (rosterPath) {
        def roster = file(rosterPath, checkIfExists: true).readLines()*.trim()
            .findAll { it && !it.startsWith('#') }.collect { it.split('\t')[0].trim() }
            .findAll { it != 'sample_id' }
        if (!roster)
            error "ERROR: --medi_roster lists no samples: ${rosterPath}"
        def rdup = roster.countBy { it }.findAll { k, v -> v > 1 }.keySet()
        if (rdup)
            error "ERROR: --medi_roster lists ${rdup.size()} sample(s) more than once."
        def extra = pairs.collect { it[0] }.findAll { !(it in roster) }
        if (extra)
            error "ERROR: --medi_reads has ${extra.size()} sample(s) not in --medi_roster: ${extra.take(10).join(', ')}"
        def have = pairs.collect { it[0] } as Set
        def none = roster.findAll { !(it in have) }
        log.info "MEDI only: roster of ${roster.size()} sample(s), ${pairs.size()} with reads, ${none.size()} without"
        pairs += none.collect { tuple(it, []) }
    }
    log.info "MEDI only: ${pairs.count { !(it[1] instanceof List && it[1].isEmpty()) }} sample(s) with reads; DB ${params.medi_db}"
    return Channel.fromList(pairs)
}

// Repeat the input check's result as the last thing the run prints, as
// bioBakery's main.nf does (copied from there, MGX only).
workflow.onComplete {
    if (!params.check_inputs) return

    def checkdir = "${params.outdir}/input_check"
    def started  = workflow.start.toInstant().toEpochMilli()
    def list = file("${checkdir}/mgx_failed_samples.txt")
    if (!list.exists() || list.lastModified() < started) return
    // On DNAnexus published files are uploaded after Nextflow exits, so the
    // list can look present yet be unreadable here; skip the summary then.
    def failed
    try { failed = list.readLines().findAll { it } }
    catch (Exception e) { log.info "Input check [mgx]: summary not readable yet (${e.class.simpleName}); see ${checkdir}/mgx_failed_samples.txt"; return }
    if (!failed) {
        log.info "Input check [mgx]: no samples were left out."
        return
    }
    def table = file("${checkdir}/mgx_input_check.tsv")
    def why = table.exists()
        ? table.readLines().drop(1).collect { it.split('\t', -1) }.findAll { it[2] != 'PASS' }
            .groupBy { it[0] }.collectEntries { s, rows -> [s, rows.collect { "${it[1]}: ${it[4]}" }.unique().join('; ')] }
        : [:]
    def shown = failed.take(50).collect { "  ${it}  --  ${why[it] ?: ''}" }
    log.warn "Input check [mgx]: ${failed.size()} sample(s) were " +
             (params.fail_on_bad_inputs ? "bad, and the run was stopped" : "left out of this run") + ":\n" +
             shown.join('\n') +
             (failed.size() > 50 ? "\n  ... and ${failed.size() - 50} more" : '') +
             "\n  Full list: ${list}\n  Details:   ${table}"
}
