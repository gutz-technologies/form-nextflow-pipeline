#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// One `--version` task per tool and run, for the tools whose bioBakery
// processes lost their per-task eval outputs in shim/ (see
// tests/check_biobakery_shim.sh). The commands are bioBakery's, copied from
// those eval outputs, and so is the topic shape: [process, tool, version].
//
// subworkflows/form_tool_versions.nf includes each process under the name of
// the bioBakery process it stands for, so the site profiles' `withName`
// selectors give it the same container, module environment or beforeScript,
// and software_versions.tsv names the same step. conf/base.config and the
// dnanexus_download profile then shrink it to a small task.

process kneaddata_version {
    tag 'once per run'

    input:
    val trigger

    output:
    tuple val("${task.process}"), val('kneaddata'), eval('kneaddata --version 2>&1 | head -1 | sed "s/^kneaddata v//"'), topic: versions
    tuple val("${task.process}"), val('bowtie2'), eval('bowtie2 --version 2>&1 | head -1 | sed "s/.* version //"'), topic: versions

    script:
    ':'
}

process metaphlan_version {
    tag 'once per run'

    input:
    val trigger

    output:
    tuple val("${task.process}"), val('metaphlan'), eval('metaphlan --version 2>&1 | head -1 | sed "s/^MetaPhlAn version //"'), topic: versions

    script:
    ':'
}

process humann_version {
    tag 'once per run'

    input:
    val trigger

    output:
    tuple val("${task.process}"), val('humann'), eval('humann --version 2>&1 | head -1 | sed "s/^humann v//"'), topic: versions

    script:
    ':'
}
