# Spec 0002: BIOM deposit paths

- **Status:** Proposed. This document does not change the pipeline.
- **Date:** 2026-12-15. Revised the same day after review.
- **Source:** [Daily standup, 15 December 2026](https://fathom.video/calls/938022674). The decision to remove product `nextflow` is at [1:12:02](https://fathom.video/calls/938022674?timestamp=4322).
- **Layout:** [gutz-os pull request 33](https://github.com/gutz-technologies/gutz-os/pull/33) (merged). That pull request keeps product `nextflow`. This spec differs from it on that one product. The difference follows the standup time above. It reverses the ruling of 14 December 2026.

## 1. Goal

The pipeline writes two BIOM deposits.

The batch deposit holds the BIOM files of one batch.
The samples in that batch are merged.
The batch is not merged with another batch.
The study deposit holds the merged BIOM files of one cohort.
The pipeline builds the study deposit from the batch deposits.
Each deposit has a `README.md` file.
A reader can see that this pipeline wrote the deposit.

Do not implement this spec until section 9 is confirmed and section 10 is met.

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
| study deposit | One `bioms` version. It holds one BIOM file for each omics layer. |
| omics layer | One feature family. One BIOM file holds one layer. |
| dictionary | An EmperorZarr data dictionary. |
| deposit | One folder that this pipeline writes for a batch or for a study version. |

The standup says `biomes`.
This repository does not use `biomes`.
gutz-os does not use `biomes`.
gutz-os writes `02_harmonized/{cohort}/bioms/{version}/` in the `form` profile.
This repository uses the suffix `.biom`.
On `main`, MEDI writes three BIOM files in `<outdir>/medi/biom/`.
Pull request 30 uses the directory name `bioms`.
This spec uses `bioms`.

The standup says `01_source/<cohort>/omics/<batch_version>`.
gutz-os writes `01_source/cohorts/{cohort}/{version}/omics/`.
Include the segment `cohorts`.
`{version}` is the tranche.
Put `{batch}` under `omics`.
This keeps the tranche rule of 14 December 2026 and the standup batch folder.

The standup says `02_harmonized/<cohort>/biomes/<study_version>`.
This spec uses `02_harmonized/{cohort}/bioms/{version}/`.

## 3. Paths on main

`main` is commit `dc77442c0320d50f81283a4459c4511e0bcd1ea2`.
The pipeline publishes files under `--outdir`.
It does not write `01_source`.
It does not write `02_harmonized`.
It does not write a deposit `README.md`.
It does not write `manifest.json`.

The only BIOM files are the three MEDI files:

- `<outdir>/medi/biom/medi_food_abundance.biom`
- `<outdir>/medi/biom/medi_food_content_nutrients.biom`
- `<outdir>/medi/biom/medi_food_content_compounds.biom`

`modules/medi/convert_medi_to_biom` publishes `${params.outdir}/${subdir}medi/biom`.
When `subdir` is empty, the directory is `<outdir>/medi/biom/`.

`conf/publish.config` publishes MetaPhlAn profiles under `metaphlan/<index>/`.
Those profiles are TSV files.

The pinned bioBakery workflow is `fd1a3dfd21b570c6ead758505e10437f66bf6608`.
It publishes merged HUMAnN tables as TSV files.
The path is `<outdir>/humann/<humann_version>/merged/` when the database label is empty.
The path is `<outdir>/databases/<db>/humann/<humann_version>/merged/` when the database label is set.
Each file name is `merged_<feature>_<humann_version>.tsv`.
These files are not BIOM files.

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
gutz-os gives `humann/`, `metaphlan/`, and `medi/` as examples only.
Do not make those three names required paths.
`{batch}` is a folder inside `omics`.
It is not a new gutz-os profile subfolder.

Write the study deposit at this path:

`02_harmonized/{cohort}/bioms/{version}/`

Keep the `bioms` product from the gutz-os `form` profile.
One version folder holds every merged layer of the cohort.
Each BIOM file is one omics layer.
Do not put two layers in one BIOM file.
The version folder holds these entries:

- `README.md`
- `bioms/` for the merged BIOM files
- `biom_summary.json`
- `logs/`

The pipeline merges the batch deposits of one cohort into that folder.
Do not change sample IDs in a deposit.

Do not write a BIOM file in `02_harmonized/{cohort}/metadata/`.

Do not write `02_harmonized/{cohort}/nextflow/{version}/` after section 10 is met.
Merged gutz-os pull request 33 still has product `nextflow`.
That product holds `results/` and `pipeline_info/`.
The standup at 1:12:02 removes the product.
Do not put `results/` or `pipeline_info/` in the study deposit until decision D3 is confirmed.

A new study version keeps an older file with a link.
Put the link in the new `manifest.json`.
Do not copy the file.
Use the gutz-os manifest.
Do not make a second manifest format.

This spec does not change the publish path of a file that is not a BIOM deposit.

## 5. README

Write `README.md` in every deposit.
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
This spec adds no other README field.

## 6. Seal

gutz-os spec 0001 section 10.3 detects a Nextflow task when `NXF_TASK_WORKDIR` is set.
Nextflow sets that variable in `.command.run` before the task script.
The check runs inside a Nextflow task.
It does not run on the head node, in `onComplete`, or in a post-run job.
A gutz-os run with `platform.name` equal to `nextflow` cannot seal complete.
Product `nextflow` also cannot seal complete until Phase 5.
This spec does not add a seal command.
Who seals the `bioms` version is decision D4.

## 7. Dictionary

The standup puts an EmperorZarr data dictionary at `02_harmonized/{cohort}/dictionary/{version}/`.
This pipeline does not write a dictionary.
Do not add a dictionary writer.
The gutz-os `form` profile on `main` has no `dictionary` product.
[gutz-os pull request 35](https://github.com/gutz-technologies/gutz-os/pull/35) adds that product.
It keeps product `nextflow`.
It says a follow-up spec removes `nextflow`.
Merged pull request 33 records EmperorZarr YAML dictionaries in `01_source/cohorts/{cohort}/{version}/curation_inputs/`.
This spec does not move those files.

## 8. Conflict with pull request 30

[Pull request 30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30) is open.
The title is "Write one BIOM per merged table of a run (one delivery)".
The head commit is `914447a3eedb1f7f1d797e04c863c549983ea7f0`.
This spec does not change that pull request.
This spec does not close it.

The two plans agree on one point.
Pull request 30 merges the samples of one delivery.
It writes one BIOM file for each table of that delivery.
It puts those files in `01_source`.
This spec calls that delivery a batch.
It also puts the batch BIOM files in `01_source`.

The plans differ in four ways:

1. Pull request 30 publishes to `<outdir>/bioms/` and places that folder beside the per-sample files. This spec uses `01_source/cohorts/{cohort}/{version}/omics/{batch}/`. `{version}` is the tranche.
2. Pull request 30 says a later regroup by person or timepoint is outside this pipeline. This spec says the pipeline writes the study deposit at `02_harmonized/{cohort}/bioms/{version}/`.
3. Pull request 30 does not write `README.md`. This spec writes one `README.md` in each batch folder and one in the study deposit.
4. Pull request 30 does not link an older file from `manifest.json`.

## 9. Open decisions

James Morton confirms these items. D2 is already decided in this revision.

| Id | Decision | State |
| --- | --- | --- |
| D1 | Remove product `nextflow`. The standup at 1:12:02 says yes. This reverses the ruling of 14 December 2026. | Open. James confirms it. |
| D2 | `{version}` is the tranche. Each batch is `omics/{batch}/`. | Decided in this revision. |
| D3 | Where `results/` and `pipeline_info/` go after product `nextflow` is removed. A review proposes `logs/` in the study deposit for `pipeline_info/`. | Open. Do not move the files until James confirms. |
| D4 | Who seals the `bioms` version, and from which process. Section 6 names the detection rule. | Open. James confirms the sealer. |

## 10. Dependencies

Do not implement the removal of product `nextflow` until gutz-os merges that removal.
gutz-os pull request 35 does not remove it.
gutz-os `main` still has the product.
This spec does not edit gutz-os.
gutz-os pull request 35 and this spec both refer to gutz-os spec 0001 section 10.3.

## 11. Checks for a later implementation

Use synthetic data.
These checks are not part of this pull request.

1. A batch deposit is `01_source/cohorts/{cohort}/{version}/omics/{batch}/`.
2. A second batch in the same tranche writes a new `{batch}` folder. The first `README.md` stays unchanged.
3. The study deposit has `README.md`, `bioms/`, `biom_summary.json`, and `logs/`.
4. Each BIOM file in `bioms/` is one omics layer.
5. `README.md` states the writer, the deposit kind, the cohort, and the version. A batch file also states the batch name.
6. A new study version links an older file in `manifest.json`. It does not copy the file.
7. Sample IDs in a deposit stay the same.
8. No BIOM file is written in `02_harmonized/{cohort}/metadata/`.
9. After section 10 is met, nothing is written to `02_harmonized/{cohort}/nextflow/{version}/`.

## 12. Out of scope

This document does not change pipeline code.
It does not name each BIOM file inside `bioms/`.
It does not define a person key or a timepoint key.
It does not add a dictionary writer.
It does not add a SafeTensor writer.
It does not add a seal command.
It does not change pull request 30.
It does not change gutz-os.
