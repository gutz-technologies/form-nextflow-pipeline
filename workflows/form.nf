#!/usr/bin/env nextflow
nextflow.enable.dsl=2

include { MGX  } from './form_mgx.nf'
include { MEDI; MEDI_EXPECTED } from '../subworkflows/medi.nf'
include { KNEADDATA_CHECKSUMS } from '../modules/kneaddata/checksums.nf'
include { gbm_omixer_rpm } from '../modules/gbm/omixer_rpm/main.nf'
include { form_bioms } from '../modules/bioms/main.nf'
include { HUMANN_SELECT_MERGE } from '../subworkflows/humann_select_merge.nf'

// bioBakery MGX, then MEDI on the reads MGX hands back. form_mgx.nf is
// bioBakery's mgx.nf plus FORM's extra emits; see tests/check_form_mgx.sh.
workflow FORM {

    main:
    MGX()

    // ── HUMAnN merged tables ──────────────────────────────────────────────
    // Default: bioBakery's own join of every table (run_humann_merge true).
    // form_humann_merge_tables (with run_humann_merge false, checked in
    // main.nf) joins only the listed tables from the per-sample outputs.
    humann_merged = MGX.out.humann_merged
    if (params.form_humann_merge_tables != null && !params.check_inputs_only && !params.stop_after_qc) {
        HUMANN_SELECT_MERGE(MGX.out.humann_genefamilies, MGX.out.humann_pathabundance,
                            MGX.out.humann_regrouped, params.form_humann_merge_tables)
        humann_merged = HUMANN_SELECT_MERGE.out.merged
    }

    // ── KneadData minimum versions ────────────────────────────────────────
    // bioBakery's KneadData tasks report `kneaddata --version` and
    // `bowtie2 --version` to the versions topic. Stop the run if either is
    // older than FORM's minimum, so no later stage uses its reads.
    if (params.run_qc && !params.check_inputs_only) {
        def minimum = [kneaddata: params.form_min_kneaddata, bowtie2: params.form_min_bowtie2]
        channel.topic('versions')
            .filter { proc, tool, version -> tool in minimum.keySet() }
            .unique { proc, tool, version -> [tool, version] }
            .subscribe { proc, tool, version ->
                if (versionBelow(version.toString(), minimum[tool].toString()))
                    error "ERROR: ${tool} ${version} in ${proc} is older than FORM's minimum ${minimum[tool]}. " +
                          "Use the pinned image (-profile <site>,form_docker) or raise the site's ${tool} version."
                log.info "Version check: ${tool} ${version} >= ${minimum[tool]} (${proc})"
            }
    }

    // One checksum file for the FASTQ files KneadData publishes under
    // kneaddata/. The cleaned channel is not that set: paired reads arrive
    // as the concatenated FASTQ, and publishDir does not keep that file.
    checksums = Channel.empty()
    if (params.run_qc && !params.check_inputs_only) {
        KNEADDATA_CHECKSUMS(MGX.out.cleaned)
        checksums = KNEADDATA_CHECKSUMS.out.checksums
    }

    // ── One BIOM per merged table ─────────────────────────────────────────
    // A run is one sequencing delivery, so this is one BIOM per output for the
    // delivery. Waits for every merged table (collect), then converts them all.
    bioms = Channel.empty()
    if (params.run_bioms && !params.check_inputs_only) {
        def skip = (params.bioms_skip ?: '').toString().tokenize(',')*.trim()
        def version = params.humann_version
        tables = MGX.out.metaphlan_merged.map { db, f -> f }
            .mix(humann_merged.map { db, f -> f })
            .filter { f ->
                def m = f.name =~ /^merged_(.+)_${version}\.tsv$/
                !(m && m[0][1] in skip)
            }
            .collect()
        form_bioms(tables)
        bioms = form_bioms.out.bioms
    }

    // ── Food DNA quantification (MEDI) ────────────────────────────────────
    if (params.run_medi && !params.check_inputs_only) {
        // humann: HUMAnN's nucleotide-unaligned reads (a small FASTA, but MEDI
        // waits for HUMAnN). kneaddata: the full cleaned reads, straight after QC.
        // Include all QC samples in the roster. If profiling was skipped or
        // HUMAnN produced no unaligned FASTA, pass [sample, []] to MEDI.
        medi_reads = params.medi_input == 'kneaddata'
            ? MGX.out.cleaned.map { meta, r -> tuple(meta.id.toString(), r) }
            : MEDI_EXPECTED(MGX.out.cleaned, MGX.out.unaligned_reads)
        MEDI(medi_reads, MGX.out.read_counts, '')
    }

    // ── Gut-brain modules (GBM) from HUMAnN's merged KO table ──────────────
    if (params.run_gbm && !params.check_inputs_only && !params.stop_after_qc) {
        // humann_join emits both raw and _relab tables. Match only the raw KO file.
        kos = humann_merged
            .filter { db, f -> f.name == "merged_kos_${params.humann_version}.tsv" }
            .ifEmpty { error "ERROR: GBM requested but HUMAnN produced no merged KO table." }
        // Staging fails the task if either file is missing; -preview stays file-free.
        gbm_omixer_rpm(kos, file(params.gbm_jar), file(params.gbm_definitions))
    }

    emit:
    read_count_table = MGX.out.read_counts
    checksums
    bioms
}

// True when version `got` is older than `min`. Compares the leading numeric
// fields (0.12.0 vs 0.12, 2.5.5 vs 2.5.5); a version with no number is older.
def versionBelow(String got, String min) {
    def nums = { String v -> (v =~ /\d+/).findAll().collect { it as int } }
    def g = nums(got), m = nums(min)
    if (!g) return true
    for (int i = 0; i < Math.max(g.size(), m.size()); i++) {
        int a = i < g.size() ? g[i] : 0
        int b = i < m.size() ? m[i] : 0
        if (a != b) return a < b
    }
    return false
}
