# Spec 0002: BIOM deposit paths

- **Status:** Proposed. This document does not change the pipeline.
- **Date:** 2026-12-15. Revised the same day after review. Revised 2026-12-17 with the decisions of 16 December (section 9).
- **Source:** [Daily standup, 15 December 2026](https://fathom.video/calls/938022674). The decision to remove product `nextflow` is at [1:12:02](https://fathom.video/calls/938022674?timestamp=4322).
- **Decisions:** Call between James Morton and Colin Brislawn, 16 December 2026 (Colin's notes). They confirm D1, D3 and D4 and add D5 to D10.
- **Layout:** [gutz-os pull request 33](https://github.com/gutz-technologies/gutz-os/pull/33) (merged) kept product `nextflow`. [gutz-os pull request 36](https://github.com/gutz-technologies/gutz-os/pull/36) (spec 0008) proposes its removal and records the same 16 December decisions. This spec follows spec 0008. Section 10 distinguishes the proposal from its implementation.

## 1. Goal

The pipeline writes two BIOM deposits.

The batch deposit holds the BIOM files of one batch.
The samples in that batch are merged.
The batch is not merged with another batch.
The study deposit holds the merged BIOM files of one cohort.
The pipeline builds the study deposit from the batch deposits.
Each deposit has a `README.md` file.
A reader can see that this pipeline wrote the deposit.

Section 9 is decided. Do not implement the removal of product `nextflow` until section 10 is met.

## 2. Words

Use each word with one meaning.

| Word | Meaning |
| --- | --- |
| BIOM file | A file with the suffix `.biom`. |
| bioms | The gutz-os product name and the folder name under `02_harmonized`. |
| tranche | One source version: `01_source/cohorts/{cohort}/{version}`. A correction stays in that version while it is unsealed. |
| batch | One sequencing delivery. [Pull request 30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30) calls this a delivery. One tranche can hold more than one batch. |
| unmerged | Not joined with another batch. The samples inside one batch are merged. |
| batch deposit | The BIOM files of one batch, in that batch folder. |
| study deposit | One `bioms` version. It holds one BIOM file for each omics layer. Each BIOM keeps one column for each sample (D5). |
| full record | A study version lists every file of the cohort: new, rebuilt, and carried forward (D6). |
| omics layer | One feature family. One BIOM file holds one layer. |
| dictionary | An EmperorZarr data dictionary. |
| deposit | One folder that this pipeline writes for a batch or for a study version. |

The standup says `biomes`.
This repository does not use `biomes`.
gutz-os does not use `biomes`.
gutz-os writes `02_harmonized/{cohort}/bioms/{version}/` in the `form` profile.
This repository uses the suffix `.biom`.
MEDI publishes four BIOMs in `<outdir>/medi/biom/`. The delivery converter uses `<outdir>/bioms/`.
This spec uses `bioms`.

The standup says `01_source/<cohort>/omics/<batch_version>`.
gutz-os writes `01_source/cohorts/{cohort}/{version}/omics/`.
Include the segment `cohorts`.
`{version}` is the tranche.
Put `{batch}` under `omics`.
This keeps the tranche rule of 14 December 2026 and the standup batch folder.

The standup says `02_harmonized/<cohort>/biomes/<study_version>`.
This spec uses `02_harmonized/{cohort}/bioms/{version}/`.

## 3. Current pipeline outputs

At `9615437` on `main`, the pipeline publishes under `--outdir`. These files
are inputs to the deposit process. A successful run alone does not create
a source or study deposit or a gutz-os manifest.

| Stage | Published files |
| --- | --- |
| Delivery conversion (#30, #34) | With `run_bioms` enabled by default, `<outdir>/bioms/` holds `README.md`, `biom_summary.json` and a `bioms/` directory with one BIOM per selected merged MetaPhlAn or HUMAnN table. HUMAnN 4 read counts become sample metadata. Adjusted CPM and relative abundance remain distinct. |
| MEDI (#28, #35) | `<outdir>/medi/biom/` holds `medi_food_abundance.biom`, `medi_food_reads.biom`, `medi_food_content_nutrients.biom` and `medi_food_content_compounds.biom`, plus status, no-input and definition tables. Preserve denominators, units and the distinction between `no_input` and `no_food_hits` across deliveries. |
| Optional GBM (#27) | `<outdir>/gbm/` holds module abundance, coverage and provenance, under `databases/{db}/` when labeled. The delivery converter does not generate GBM BIOMs. |

## 4. Deposit paths

Write the batch deposit at this path:

`01_source/cohorts/{cohort}/{version}/omics/{batch}/`

`{version}` is the tranche.
`{batch}` is one sequencing delivery.
Put the BIOM files of that batch in `{batch}/`.
Write `README.md` in `{batch}/`.
gutz-os files are write-once.
A second batch in the same tranche writes a new `{batch}` folder.
It does not write the first `README.md` again.
gutz-os does not fix the layout inside `omics/` (D7).
`omics/{batch}/` is this pipeline's layout. It is not a gutz-os rule.
`{batch}` is a folder inside `omics`.
It is not a new gutz-os profile subfolder.
KneadData outputs that come with an upstream delivery stay in `01_source` (D8).
Leave `omics/` unsealed until every batch of the tranche is in.

Write the study deposit at this path:

`02_harmonized/{cohort}/bioms/{version}/`

Keep the `bioms` product from the gutz-os `form` profile.
One version folder holds every merged layer of the cohort.
Each BIOM file is one omics layer.
Do not put two layers in one BIOM file.
The version folder holds these entries. The BIS version `02_harmonized/BIS/bioms/20261214T003823Z/` is the model.

- `README.md`
- `bioms/` for the merged BIOM files. Flat: no subfolder for each tool or layer.
- `biom_summary.json`
- `logs/`, with Nextflow's `pipeline_info/` files (D3)
- `config/`, with the run's effective `nextflow.config` and params file (D3)
- `kneaddata/`, with the merged read-count table, logs and derived per-sample host and microbial read fractions when this pipeline ran KneadData (D8)

The pipeline merges the batch deposits of one cohort into that folder.
A merged BIOM keeps one column for each sample. It does not regroup by person or timepoint (D5).
Do not change sample IDs in a deposit.
File names are free. Keep them the same across the versions of a cohort (D9).

Do not write a BIOM file in `02_harmonized/{cohort}/metadata/`.

Do not write `02_harmonized/{cohort}/nextflow/{version}/` (D1).
`pipeline_info/` goes to `logs/` in the study deposit (D3).
Other files in `results/` stay in `05_scratch/`. Scratch is not long-term storage.

Each study version is a full record (D6).
A merged BIOM that gains samples, for example from a new batch, is rebuilt.
For product `bioms`, list each unchanged file in the new gutz-os `manifest.json`
as a reference to the closed file in the earlier version. Preserve its size
and SHA-256. On a backend without reference support, copy the bytes instead
(gutz-os spec 0006 section 4.10).

This spec does not change the publish path of a file that is not a BIOM deposit.

## 5. README

Write `README.md` in every deposit (D10).
It can be a run summary or the Nextflow log.
Write this file in the Nextflow deposits first.
Put the batch file in `omics/{batch}/README.md`.
Put the study file in the `bioms` version folder.
The file states these facts:

- The writer is `form-nextflow-pipeline`.
- The deposit is a batch deposit or a study deposit.
- The cohort name.
- The version id of that deposit.
- The batch name, for a batch deposit.

A reader uses these facts to separate a Nextflow deposit from a hand-curated merged BIOM deposit.
For a study deposit, also describe what ran, the inputs and the software versions.

## 6. Seal

gutz-os spec 0001 section 10.3 detects a Nextflow task when `NXF_TASK_WORKDIR` is set.
Nextflow sets that variable in `.command.run` before the task script.
The check runs inside a Nextflow task.
It does not run on the head node, in `onComplete`, or in a post-run job.
A gutz-os run with `platform.name` equal to `nextflow` cannot seal complete.
gutz-os spec 0008 removes product `nextflow` and keeps this `platform.name` rule.
This spec does not add a seal command.

Seal a `bioms` version after the run, when its files are complete and checked (D4).
The check: each BIOM has the expected samples and features, and the expected files are present.
A reviewer can sign off on the scientific checks separately. That sign-off
does not seal a version. Until gutz-os Phase 5, versions from Nextflow runs
remain unsealed, even after a successful run and review.

## 7. Dictionary

The standup puts an EmperorZarr data dictionary at `02_harmonized/{cohort}/dictionary/{version}/`.
This pipeline does not write a dictionary.
Do not add a dictionary writer.
gutz-os pull requests 35 and 38 (merged) add product `dictionary` to the `form` profile.
gutz-os spec 0007 is its contract: `dictionary.yaml`, producer `emperor-zarr`.
The dictionary is not in `01_source` (spec 0007 OD-7-04).

## 8. Remaining implementation

[PR #30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30)
merged the delivery converter. Its README describes the run. The deposit
writer still needs to add the identifying fields in section 5.

1. Place delivery outputs in the source batch folder and check the expected sample roster.
2. Join batches by layer, preserving units and sample metadata. Regenerate the study summary with one record per BIOM.
3. Collect the run logs, effective configuration and KneadData outputs in the study version.
4. Use gutz-os to record the full inventory, including unchanged files from earlier versions, and apply the seal rules in section 6.

## 9. Decisions

James Morton confirmed D1, D3 and D4 on 16 December 2026 and added D5 to D10.

| Id | Decision | State |
| --- | --- | --- |
| D1 | Remove product `nextflow`. | Decided (standup 15 December at 1:12:02; confirmed 16 December). |
| D2 | `{version}` is the tranche. Each batch is `omics/{batch}/`. | Decided 15 December. |
| D3 | `pipeline_info/` goes to `logs/` and the run's `nextflow.config` to `config/` in the study deposit. Other `results/` files stay in `05_scratch/`. | Decided 16 December. |
| D4 | Seal a `bioms` version after the run, once its files are checked. Scientific review can proceed while Nextflow sealing awaits Phase 5. | Decided 16 December. |
| D5 | A merged BIOM keeps one column for each sample. | Decided 16 December. |
| D6 | Each study version is a full record. Carry forward unchanged files as described in section 4. | Decided 16 December. |
| D7 | gutz-os does not fix the layout inside `01_source`. | Decided 16 December. |
| D8 | KneadData outputs of a run this pipeline made go to `kneaddata/` in the study deposit. Upstream KneadData outputs stay in `01_source`. Retain counts and logs. See the follow-up below. | Decided 16 December. |
| D9 | File names are free if they stay the same across versions. | Decided 16 December. |
| D10 | Every deposit has a `README.md`. | Decided 16 December. |

[James Morton subsequently requested that the pipeline write read fractions](https://github.com/gutz-technologies/FORM-analysis/pull/196#issuecomment-7603259930).
This updates D8. Keep per-sample host and microbial fractions alongside
the original counts and logs. [Issue #26](https://github.com/gutz-technologies/form-nextflow-pipeline/issues/26)
tracks the denominator, treatment of orphans and backfill for split runs.

## 10. Dependencies

[gutz-os PR #36](https://github.com/gutz-technologies/gutz-os/pull/36)
defines the storage contract in spec 0008. Both PRs are documentation only.
Before switching writers to this layout, wait for the gutz-os implementation
to remove product `nextflow` from `form.yaml`, register `config` and `kneaddata`
under `bioms`, and support carry-forward references alongside ordinary files.
The `platform.name` seal restriction remains in effect.

## 11. Checks for a later implementation

Use synthetic data.
These checks are not part of this pull request.

1. A batch deposit is `01_source/cohorts/{cohort}/{version}/omics/{batch}/`.
2. A second batch in the same tranche writes a new `{batch}` folder. The first `README.md` stays unchanged.
3. The study deposit has `README.md`, `bioms/`, `biom_summary.json`, `logs/`, `config/`, and, when this pipeline ran KneadData, `kneaddata/`.
4. Each BIOM file in `bioms/` is one omics layer.
5. `README.md` states the writer, the deposit kind, the cohort, and the version. A batch file also states the batch name.
6. Check the prior file reference, size and SHA-256 in the new manifest. Test the byte-copy fallback on a backend without references.
7. Sample IDs in a deposit stay the same.
8. No BIOM file is written in `02_harmonized/{cohort}/metadata/`.
9. After section 10 is met, nothing is written to `02_harmonized/{cohort}/nextflow/{version}/`.
10. A merged BIOM has one column for each sample of every batch in the cohort.
11. A study version that adds a batch rebuilds each merged BIOM and carries forward unchanged files per section 4.
12. Verify the study README records inputs, software versions and what ran.
13. When the pipeline ran KneadData, verify that the fractions accompany the count table and logs.
14. Scientific sign-off leaves the Nextflow version unsealed until Phase 5.

## 12. Out of scope

This document does not change pipeline code.
It does not name each BIOM file inside `bioms/`.
It does not define a person key or a timepoint key.
It does not add a dictionary writer.
It does not add a SafeTensor writer.
It does not add a seal command.
It does not change gutz-os.
