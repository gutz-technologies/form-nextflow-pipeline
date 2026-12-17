#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// Modeling tables: food abundance, food reads, nutrients and compounds as BIOM,
// one column per expected sample, with medi_status, medi_input and read
// denominators as sample metadata. See bin/medi_model_tables.py.
process convert_medi_to_biom {
    label 'medi_low'
    container params.medi_biom_container
    publishDir path: { "${params.outdir}/${subdir}medi/biom" }, mode: 'copy'
    tag "medi"

    input:
    // food_abundance/food_content are NO_FILE when quantify.R had nothing to
    // read; read_counts is NO_FILE without a KneadData table.
    tuple path(food_abundance, stageAs: 'abundance/*'), path(food_content, stageAs: 'content/*')
    path roster, stageAs: 'medi_roster.tsv'
    path completed, stageAs: 'medi_completed.txt'
    path read_counts, stageAs: 'kneaddata/*'
    val quantify_expected   // true when quantify.R had tables to read

    val subdir

    output:
    tuple path("medi_food_abundance.biom"), path("medi_food_content_nutrients.biom"), path("medi_food_content_compounds.biom"), emit: bioms
    path "medi_food_reads.biom", emit: reads
    path "medi_sample_status.tsv", emit: status
    path "medi_no_input.tsv", emit: no_input
    path "medi_table_definitions.tsv", emit: definitions

    script:
    def none = { f -> f.toString().tokenize('/')[-1] == 'NO_FILE' }
    def counts = none(read_counts) ? '' : "--kneaddata-counts ${read_counts}"
    // quantify.R was given tables, so its CSVs must be here: never read a lost
    // quantify result as "no food hits".
    if (quantify_expected && none(food_abundance))
        error "MEDI quantify.R had taxonomy tables but produced no food_abundance.csv"
    """
    medi_model_tables.py \\
        --roster ${roster} \\
        --completed ${completed} \\
        --food-abundance ${food_abundance} \\
        --food-content ${food_content} \\
        ${counts} \\
        --outdir .
    """

    stub:
    """
    touch medi_food_abundance.biom medi_food_reads.biom medi_food_content_nutrients.biom medi_food_content_compounds.biom
    cp ${roster} medi_sample_status.tsv
    awk -F'\\t' '\$2 == "none"' ${roster} > medi_no_input.tsv
    touch medi_table_definitions.tsv
    """
}
