# Spec 0002: BIOM deposit paths

- **Status:** Proposed. This document does not change the pipeline.
- **Date:** 2026-12-15. Revised the same day after review. Revised 2026-12-17 with the decisions of 16 December (section 9). The current proposal separates delivery from curation.
- **Source:** [Daily standup, 15 December 2026](https://fathom.video/calls/938022674). The decision to remove product `nextflow` is at [1:12:02](https://fathom.video/calls/938022674?timestamp=4322).
- **Decisions:** Call between James Morton and Colin Brislawn, 16 December 2026 (Colin's notes). They confirm D1, D3 and D4 and add D5 to D10.
- **Layout:** [gutz-os pull request 33](https://github.com/gutz-technologies/gutz-os/pull/33) (merged) kept product `nextflow`. [gutz-os pull request 36](https://github.com/gutz-technologies/gutz-os/pull/36) (spec 0008) proposes its removal and records the same 16 December decisions. This spec follows spec 0008. Section 10 distinguishes the proposal from its implementation.

## 1. Delivery boundary

The primary output is a delivery for `01_source`. Nextflow assembles the
samples of a single delivery under `--outdir`. Delivery tooling checks and
records those files in the cohort's source tranche. A reader who needs one
delivery can use the sealed source directly.

When a study needs a join across deliveries, the delivery team can prepare
and validate it during handoff using FORM-analysis. The curation runner
owns the join and any publication to `02_harmonized`. Neither operation is
a Nextflow completion criterion. A future direct writer would need its own
proposal.

## 2. Paths and ownership

| Owner | Responsibility |
| --- | --- |
| Nextflow | Produce per-delivery BIOMs, QC tables and run evidence. |
| Delivery tooling | Publish to `01_source/cohorts/{cohort}/{version}/omics/{batch}/` and give the recipient the pinned source path. |
| FORM-analysis | When needed, reconcile study identifiers and merge matching layers across deliveries into `02_harmonized/{cohort}/bioms/{version}/`. |

The source version identifies a tranche. A batch is one sequencing delivery.
The study version, if created, belongs to a separate curation run. The
`cohorts` segment appears only in the source path.

## 3. Current pipeline outputs

At `9615437` on `main`, the pipeline publishes under `--outdir`. These files
are inputs to the deposit process. A successful run alone does not create
a source or study deposit or a gutz-os manifest.

| Stage | Published files |
| --- | --- |
| Delivery conversion (#30, #34) | With `run_bioms` enabled by default, `<outdir>/bioms/` holds `README.md`, `biom_summary.json` and a `bioms/` directory with one BIOM per selected merged MetaPhlAn or HUMAnN table. HUMAnN 4 read counts become sample metadata. Adjusted CPM and relative abundance remain distinct. |
| MEDI (#28, #35) | `<outdir>/medi/biom/` holds `medi_food_abundance.biom`, `medi_food_reads.biom`, `medi_food_content_nutrients.biom` and `medi_food_content_compounds.biom`, plus status, no-input and definition tables. Preserve denominators, units and the distinction between `no_input` and `no_food_hits` across deliveries. |
| Optional GBM (#27) | `<outdir>/gbm/` holds module abundance, coverage and provenance, under `databases/{db}/` when labeled. The delivery converter does not generate GBM BIOMs. |

## 4. Source delivery

Use one ordinary directory per delivery inside `omics/`. The delivery name
is not a gutz-os profile subfolder. Keep files already published for other
deliveries intact. The internal layout is a producer convention (D7).

- Record the selected BIOMs and summary for that delivery. Preserve the
  library IDs, controls, column metadata, units and MEDI status evidence.
- Keep the delivery's KneadData counts and, when implemented, per-sample
  fractions together in `kneaddata/`. Preserve upstream counts as supplied.
- Identify the relevant logs, effective configuration, parameters and
  reference versions for handoff. Use durable, approved inputs for downstream
  work. Leave transient intermediates in scratch.
- Write `omics/{batch}/README.md` once. Identify the cohort, source version,
  delivery, generating pipeline, deposit writer, inputs, versions and any
  missing layers or counts.

## 5. Validation and seal

Check the roster, features, units, expected files and recorded hashes.
Keep `omics/` open until all deliveries of the tranche are present. A
separate import can then seal the subfolder under gutz-os spec 0006.
A sealed subfolder rejects further writes even when the parent remains
open. Publish revisions in a new source version. Hand off the pinned
`omics/` path and manifest, including any relevant identity inventory.

A Nextflow task cannot seal `complete` while the gutz-os platform restriction
applies. A scientific review does not change seal state. An ordinary
post-run import uses its own platform checks. Source publication does
not depend on Phase 5 or removal of product `nextflow`.

## 6. Handoff to curation

For a cohort merge, FORM-analysis reads the sealed deliveries, checks
the metadata mapping and joins corresponding layers. It can publish a
full study version with logs, effective config and applicable KneadData
evidence under [gutz-os spec 0008](https://github.com/gutz-technologies/gutz-os/pull/36).
D3 and D8 describe destinations in that study version. They do not require
Nextflow to create it. The exact source placement of supporting logs and
configs remains open in OD-8-02.

## 7. Remaining delivery work

The delivery converter already emits a run README. Add the source context
during deposit. Track fraction generation and historical backfill in
[issue #26](https://github.com/gutz-technologies/form-nextflow-pipeline/issues/26).
The delivery workflow needs no cohort merge, dictionary, SafeTensor,
metadata product or harmonized seal command.

## 8. Checks for the proposed delivery tooling

1. Two deliveries of a tranche have distinct folders and READMEs. Adding the
   second leaves the first unchanged.
2. Check each roster and selected layer independently. Report missing QC
   evidence explicitly. Preserve counts alongside available fractions.
3. Reject edits to sealed `omics/`. Verify a consumer can resolve the pinned
   source inventory without any harmonized version.
4. Verify delivery succeeds without a cohort join or writes to `02_harmonized`.

## 9. Decisions

James Morton confirmed D1, D3 and D4 on 16 December 2026 and added D5 to D10.

| Id | Decision | State |
| --- | --- | --- |
| D1 | Remove product `nextflow`. | Decided (standup 15 December at 1:12:02; confirmed 16 December). |
| D2 | `{version}` is the tranche. Each batch is `omics/{batch}/`. | Decided 15 December. |
| D3 | `pipeline_info/` goes to `logs/` and the run's `nextflow.config` to `config/` in the study deposit. Other `results/` files stay in `05_scratch/`. | Decided 16 December. |
| D4 | Seal a `bioms` version after the run, once its files are checked. Scientific review can proceed while Nextflow sealing awaits Phase 5. | Decided 16 December. |
| D5 | A merged BIOM keeps one column for each sample. | Decided 16 December. |
| D6 | Each study version is a full record. Carry forward unchanged files under gutz-os spec 0008. | Decided 16 December. |
| D7 | gutz-os does not fix the layout inside `01_source`. | Decided 16 December. |
| D8 | KneadData outputs of a run this pipeline made go to `kneaddata/` in the study deposit. Upstream KneadData outputs stay in `01_source`. Retain counts and logs. See the follow-up below. | Decided 16 December. |
| D9 | File names are free if they stay the same across versions. | Decided 16 December. |
| D10 | Every deposit has a `README.md`. | Decided 16 December. |

## 10. Interpretation and dependencies

[James requested source placement](https://github.com/gutz-technologies/FORM-analysis/pull/177#issuecomment-7572750187)
and [confirmed pipeline calculation on December 10](https://github.com/gutz-technologies/FORM-analysis/pull/196#issuecomment-7603259930),
before the December 16 call. [FORM-analysis #196](https://github.com/gutz-technologies/FORM-analysis/pull/196)
describes the proposed delivery layout. Keeping delivery QC available in
source and including applicable evidence in a later study version is the
proposed reconciliation, pending confirmation of OD-8-02.

[gutz-os #36](https://github.com/gutz-technologies/gutz-os/pull/36) proposes
removing the separate `nextflow` product. That registry change and the
harmonized file map require their own implementation. This document
changes neither runtime behavior nor storage configuration.
