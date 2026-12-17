#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// NAME=KIND for one merged table: MetaPhlAn's, or HUMAnN's merged_<NAME>_<version>.tsv
def biomSpec(filename, version) {
    if (filename == 'merged_metaphlan_profiles.tsv')
        return 'metaphlan=metaphlan'
    def end = "_${version}.tsv"
    if (!filename.startsWith('merged_') || !filename.endsWith(end) || filename.size() <= 'merged_'.size() + end.size())
        error "form_bioms: no rule for ${filename}"
    return "${filename[('merged_'.size())..<(filename.size() - end.size())]}=humann"
}

// One BIOM file per merged table of this run (bin/form_bioms.py), so a
// sequencing delivery run once gives one BIOM per output, next to its
// per-sample files, with a README.md for the deposit. These are the unmerged
// BIOMs of 01_source omics/ (spec 0002, PR #31). Joining deliveries into the
// cohort's merged BIOMs (one column per sample) is a later step.
//
// Inputs are the merged tables the run already wrote: MetaPhlAn's
// merged_metaphlan_profiles.tsv and HUMAnN's merged_<feature>_<version>.tsv
// (HUMAnN 4 adjusted CPMs and _relab). Values are kept as the tools wrote them.
process form_bioms {
    label 'form_bioms'
    // HUMAnN's image has biom-format, numpy and scipy.
    container { params.bioms_container ?: params.dnanexus_humann_container ?: params.humann_container }
    publishDir path: { "${params.outdir}/bioms" }, mode: 'copy'
    tag "${tables.size()} tables"

    input:
    path tables   // merged tables; their names are unique within a run

    output:
    path "bioms/*.biom", emit: bioms
    path "biom_summary.json", emit: summary
    path "README.md", emit: readme

    script:
    def specs = tables.collect { f -> "${biomSpec(f.name, params.humann_version)}:${f}" }
    """
    form_bioms.py ${specs.join(' ')} \\
        ${params.bioms_stratified ? '--stratified' : ''} \\
        --out-dir bioms --summary biom_summary.json --readme README.md \\
        --note 'pipeline=form-nextflow-pipeline ${workflow.manifest.version ?: ''} (${workflow.commitId ?: 'local checkout'})'
    """

    stub:
    def names = tables.collectMany { f ->
        def (name, kind) = biomSpec(f.name, params.humann_version).split('=')
        kind == 'humann' && params.bioms_stratified ? [name, "${name}_stratified"] : [name]
    }
    """
    mkdir -p bioms
    touch ${names.collect { "bioms/${it}.biom" }.join(' ')}
    echo '{}' > biom_summary.json
    touch README.md
    """
}
