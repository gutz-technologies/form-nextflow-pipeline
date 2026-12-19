#!/usr/bin/env nextflow
nextflow.enable.dsl=2

// FORM: join only the HUMAnN tables named in form_humann_merge_tables.
//
// Runs after bioBakery's FUNCTIONAL_PROFILING, on its public per-sample
// outputs (genefamilies, pathabundance, regrouped), with run_humann_merge
// false so bioBakery's own join does not run. The join itself is bioBakery's
// humann_join, unedited: addParams turns on its `when: params.run_humann_merge`
// for this include only, and leaves the global parameter (and so bioBakery's
// join under MGX) off. Same process name, so site withName selectors, the
// container and resources apply; same publishDir, so the selected merged
// tables land where the full merge puts them, with the same content.
//
// _relab tables are not offered: bioBakery does not emit its per-sample
// relative-abundance tables. main.nf's checkHumannMergeTables validates the
// labels before any task starts.
include { humann_join } from '../biobakery/modules/utils/humann_merge/main.nf' addParams(run_humann_merge: true)

workflow HUMANN_SELECT_MERGE {

    take:
    genefamilies  // [db, sample, genefamilies.tsv]
    pathabundance // [db, sample, pathabundance.tsv]
    regrouped     // [db, sample, regroup mapping, table.tsv]
    labels        // validated list of output labels, e.g. ['kos', 'ecs']

    main:
    def wanted = labels.collect { it.toString() }
    cohort = genefamilies.map { db, s, f -> tuple(db, s, 'genefamilies', f) }
        .mix(pathabundance.map { db, s, f -> tuple(db, s, 'pathabundance', f) })
        .mix(regrouped.map { db, s, mapping, f -> tuple(db, s, mapping.output_label.toString(), f) })
        .filter { db, s, feature, f -> feature in wanted }
        // One join task per database, as upstream. Sort the cohort first so the
        // task's inputs, and so its resume key, do not depend on arrival order.
        .toList()
        .flatMap { rows ->
            rows.sort { a, b -> (a[0] ?: '').toString() <=> (b[0] ?: '').toString() ?:
                                a[2] <=> b[2] ?: a[1].toString() <=> b[1].toString() }
                .groupBy { it[0] }
                .collect { db, group ->
                    tuple(db, group.collect { [sample: it[1], feature: it[2]] }, group.collect { it[3] })
                }
        }
    humann_join(cohort, '')

    emit:
    // [db, merged_<label>_<version>.tsv], one per selected label, as MGX.out.humann_merged
    merged = humann_join.out.merged.flatMap { db, files ->
        (files instanceof List ? files : [files]).collect { f -> tuple(db, f) }
    }
}
