#!/usr/bin/env nextflow
nextflow.enable.dsl=2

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
    def version = params.humann_version
    def specs = tables.collect { f ->
        def n = f.name
        if (n == 'merged_metaphlan_profiles.tsv')
            return "metaphlan=metaphlan:${f}"
        def m = n =~ /^merged_(.+)_${version}\.tsv$/
        if (m)
            return "${m[0][1]}=humann:${f}"
        error "form_bioms: no rule for ${n}"
    }
    def units = tables.collect { it.name }.collect { n ->
        if (n == 'merged_metaphlan_profiles.tsv') return 'metaphlan=relative abundance (%)'
        def m = n =~ /^merged_(.+)_${version}\.tsv$/
        if (!m) return null
        def label = m[0][1]
        // HUMAnN's own header gives the other tables' units (HUMAnN 4: Adjusted CPMs)
        label.endsWith('_relab') ? "${label}=relative abundance (HUMAnN renorm relab)" : null
    }.findAll { it }
    def strip = params.metaphlan_index ? "--strip-suffix _${params.metaphlan_index}" : ''
    """
    form_bioms.py ${specs.join(' ')} \\
        ${units.collect { "--units '${it}'" }.join(' ')} \\
        ${strip} \\
        ${params.bioms_stratified ? '--stratified' : ''} \\
        --out-dir bioms --summary biom_summary.json --readme README.md \\
        --note 'pipeline=form-nextflow-pipeline ${workflow.manifest.version ?: ''} (${workflow.commitId ?: 'local checkout'})'
    """

    stub:
    def names = tables.collect { f ->
        def m = f.name =~ /^merged_(.+)_${params.humann_version}\.tsv$/
        m ? m[0][1] : 'metaphlan'
    }
    """
    mkdir -p bioms
    touch ${names.collect { "bioms/${it}.biom" }.join(' ')}
    echo '{}' > biom_summary.json
    touch README.md
    """
}
