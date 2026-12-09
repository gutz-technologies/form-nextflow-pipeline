// Run the upstream subworkflow with FORM's process selector and fake tools.
include { TAXONOMIC_PROFILING } from '../biobakery/subworkflows/taxonomic_profiling.nf'

workflow MGX {
    take: reads
    main: TAXONOMIC_PROFILING(reads, '')
}

workflow {
    MGX(channel.of(tuple([id: 's1'], file(params.reads, checkIfExists: true))))
}
