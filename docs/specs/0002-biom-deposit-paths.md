# Spec 0002: BIOM deposit paths

- **Status:** Proposed. This document does not change the pipeline.
- **Date:** 2026-12-15. Revised the same day after review. Revised 2026-12-17 with the decisions of 16 December (section 9).
- **Source:** [Daily standup, 15 December 2026](https://fathom.video/calls/938022674). The decision to remove product `nextflow` is at [1:12:02](https://fathom.video/calls/938022674?timestamp=4322).
- **Decisions:** Call between James Morton and Colin Brislawn, 16 December 2026 (Colin's notes). They confirm D1, D3 and D4 and add D5 to D10.
- **Layout:** [gutz-os pull request 33](https://github.com/gutz-technologies/gutz-os/pull/33) (merged) kept product `nextflow`. [gutz-os pull request 36](https://github.com/gutz-technologies/gutz-os/pull/36) (spec 0008, open) removes it and records the same 16 December decisions. This spec follows spec 0008.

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

`main` is commit `f8a569a` (merge of pull request 29).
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
- `kneaddata/`, with the KneadData read-count table and logs when this pipeline ran KneadData (D8)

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
A new study version keeps an unchanged file with a link.
Put the link in the new `manifest.json`.
Do not copy the file.
Use the gutz-os manifest.
Do not make a second manifest format.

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
This spec adds no other README field.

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
The seal can be a person's sign-off.
Until gutz-os Phase 5, a `bioms` version written from a Nextflow task stays unsealed.

## 7. Dictionary

The standup puts an EmperorZarr data dictionary at `02_harmonized/{cohort}/dictionary/{version}/`.
This pipeline does not write a dictionary.
Do not add a dictionary writer.
gutz-os pull requests 35 and 38 (merged) add product `dictionary` to the `form` profile.
gutz-os spec 0007 is its contract: `dictionary.yaml`, producer `emperor-zarr`.
The dictionary is not in `01_source` (spec 0007 OD-7-04).

## 8. Conflict with pull request 30

[Pull request 30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30) is open.
The title is "Write one BIOM per merged table of a run (one delivery)".
The head commit is `595eb54`.
This spec does not change that pull request.
This spec does not close it.

The two plans agree on one point.
Pull request 30 merges the samples of one delivery.
It writes one BIOM file for each table of that delivery.
It puts those files in `01_source`.
This spec calls that delivery a batch.
It also puts the batch BIOM files in `01_source`.

Since `595eb54`, pull request 30 writes a `README.md` next to the batch BIOMs and documents the placement of section 4.
It says a merged BIOM keeps one column per sample.

What pull request 30 does not do yet:

1. It publishes to `<outdir>/bioms/`. Placing the files in `01_source/cohorts/{cohort}/{version}/omics/{batch}/` is a later step.
2. It does not join batches into the study deposit at `02_harmonized/{cohort}/bioms/{version}/`.
3. It does not copy `pipeline_info/`, the configs, or the KneadData outputs into the study deposit.
4. It does not link an older file from `manifest.json`.

## 9. Decisions

James Morton confirmed D1, D3 and D4 on 16 December 2026 and added D5 to D10.

| Id | Decision | State |
| --- | --- | --- |
| D1 | Remove product `nextflow`. | Decided (standup 15 December at 1:12:02; confirmed 16 December). |
| D2 | `{version}` is the tranche. Each batch is `omics/{batch}/`. | Decided 15 December. |
| D3 | `pipeline_info/` goes to `logs/` and the run's `nextflow.config` to `config/` in the study deposit. Other `results/` files stay in `05_scratch/`. | Decided 16 December. |
| D4 | Seal a `bioms` version after the run, once its files are checked. It can be a person's sign-off. Phase 5 blocks a seal from a Nextflow task. | Decided 16 December. |
| D5 | A merged BIOM keeps one column for each sample. | Decided 16 December. |
| D6 | Each study version is a full record. Unchanged files are linked, not copied. | Decided 16 December. |
| D7 | gutz-os does not fix the layout inside `01_source`. | Decided 16 December. |
| D8 | KneadData outputs of a run this pipeline made go to `kneaddata/` in the study deposit. Upstream KneadData outputs stay in `01_source`. Keep KneadData's default outputs; host fraction is computed later. | Decided 16 December. |
| D9 | File names are free if they stay the same across versions. | Decided 16 December. |
| D10 | Every deposit has a `README.md`. | Decided 16 December. |

## 10. Dependencies

Do not implement the removal of product `nextflow` until gutz-os merges that removal.
gutz-os spec 0008 ([pull request 36](https://github.com/gutz-technologies/gutz-os/pull/36)) specifies it.
A gutz-os implementation pull request removes it from `form.yaml` and adds `config` and `kneaddata` to the `bioms` file map.
gutz-os `main` still has the product.
This spec does not edit gutz-os.
gutz-os spec 0008 and this spec both amend the placement in gutz-os spec 0001 section 10.3.

## 11. Checks for a later implementation

Use synthetic data.
These checks are not part of this pull request.

1. A batch deposit is `01_source/cohorts/{cohort}/{version}/omics/{batch}/`.
2. A second batch in the same tranche writes a new `{batch}` folder. The first `README.md` stays unchanged.
3. The study deposit has `README.md`, `bioms/`, `biom_summary.json`, `logs/`, `config/`, and, when this pipeline ran KneadData, `kneaddata/`.
4. Each BIOM file in `bioms/` is one omics layer.
5. `README.md` states the writer, the deposit kind, the cohort, and the version. A batch file also states the batch name.
6. A new study version links an older file in `manifest.json`. It does not copy the file.
7. Sample IDs in a deposit stay the same.
8. No BIOM file is written in `02_harmonized/{cohort}/metadata/`.
9. After section 10 is met, nothing is written to `02_harmonized/{cohort}/nextflow/{version}/`.
10. A merged BIOM has one column for each sample of every batch in the cohort.
11. A study version that adds a batch rebuilds each merged BIOM and links each unchanged file.

## 12. Out of scope

This document does not change pipeline code.
It does not name each BIOM file inside `bioms/`.
It does not define a person key or a timepoint key.
It does not add a dictionary writer.
It does not add a SafeTensor writer.
It does not add a seal command.
It does not change the code of pull request 30.
It does not change gutz-os.
