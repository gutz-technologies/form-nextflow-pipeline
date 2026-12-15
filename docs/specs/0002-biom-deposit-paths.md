# Spec 0002: BIOM deposit paths

- **Status:** Proposed. This document does not change the pipeline.
- **Date:** 2026-12-15
- **Source:** [Daily standup, 15 December 2026](https://fathom.video/calls/938022674)
- **Layout:** [gutz-os pull request 33](https://github.com/gutz-technologies/gutz-os/pull/33) (merged). The same standup removes product `nextflow`.

## 1. Goal

The pipeline writes two BIOM deposits.

The batch deposit holds the unmerged BIOM files of one batch.
The study deposit holds the merged BIOM files of one cohort.
The pipeline builds the study deposit from the batch deposits.
Each deposit has a `README.md` file.
A reader can see that this pipeline wrote the deposit.

## 2. Words

Use each word with one meaning.

| Word | Meaning |
| --- | --- |
| BIOM file | A file with the suffix `.biom`. |
| bioms | The gutz-os product name and the folder name under `02_harmonized`. |
| batch deposit | The unmerged BIOM files of one batch. |
| study deposit | The merged BIOM files of one cohort. |
| omics layer | One feature family. |
| dictionary | An EmperorZarr data dictionary. |
| deposit | One version folder that this pipeline writes. |

The standup says `biomes`.
This repository does not use `biomes`.
gutz-os does not use `biomes`.
gutz-os writes `02_harmonized/{cohort}/bioms/{version}/` in the `form` profile.
This repository uses the suffix `.biom`.
On `main`, MEDI writes three BIOM files in `<outdir>/medi/biom/`.
[Pull request 30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30) uses the directory name `bioms`.
This spec uses `bioms`.

The standup says `01_source/<cohort>/omics/<batch_version>`.
gutz-os writes `01_source/cohorts/{cohort}/{version}/omics/`.
Include the segment `cohorts`.
`{version}` is the batch version.
The folder `omics` is inside that version.
This spec uses the gutz-os path.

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

`modules/medi/convert_medi_to_biom` publishes that directory.
The other MEDI processes publish these directories:

- `<outdir>/medi/`
- `<outdir>/medi/architeuthis/`
- `<outdir>/medi/bracken/`
- `<outdir>/medi/kraken2/`
- `<outdir>/medi/kraken2/raw/`
- `<outdir>/medi/merged/`

The KneadData checksum process publishes `<outdir>/kneaddata/`.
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

`01_source/cohorts/{cohort}/{version}/omics/`

Put the unmerged per-batch BIOM files in `omics/`.
Write `README.md` in `omics/`.
gutz-os gives `humann/`, `metaphlan/`, and `medi/` as examples only.
Do not make those three names required paths.

Write the study deposit at this path:

`02_harmonized/{cohort}/bioms/{version}/`

Keep the `bioms` product from the gutz-os `form` profile.
The version folder holds these entries:

- `README.md`
- `bioms/` for the merged BIOM files
- `biom_summary.json`
- `logs/`

The pipeline merges the batch deposits of one cohort.
It writes one study deposit for one omics layer.
Do not join two omics layers in one BIOM file.
Do not change sample IDs in a deposit.

Do not write a BIOM file in `02_harmonized/{cohort}/metadata/`.

Do not write `02_harmonized/{cohort}/nextflow/{version}/`.
Merged gutz-os pull request 33 still has product `nextflow`.
That product holds `results/` and `pipeline_info/`.
The standup removes the product.
This spec follows the standup.
Do not put `results/` or `pipeline_info/` in the study deposit.
This spec does not give those two directories a new folder.

A new study version keeps an older file with a link.
Put the link in the new `manifest.json`.
Do not copy the file.
Use the gutz-os manifest.
Do not make a second manifest format.

This spec does not change the publish path of a file that is not a BIOM deposit.

## 5. README

Write `README.md` in every deposit.
Write this file in the Nextflow deposits first.
The file states four facts:

- The writer is `form-nextflow-pipeline`.
- The deposit is a batch deposit or a study deposit.
- The cohort name.
- The version id.

A reader uses these facts to separate a Nextflow deposit from a hand-curated merged BIOM deposit.
This spec adds no other README field.

## 6. Dictionary

The standup puts an EmperorZarr data dictionary at `02_harmonized/{cohort}/dictionary/{version}/`.
This pipeline does not write a dictionary.
Do not add a dictionary writer.
The gutz-os `form` profile on `main` has no `dictionary` product.
Merged pull request 33 records EmperorZarr YAML dictionaries in `01_source/cohorts/{cohort}/{version}/curation_inputs/`.
This spec does not move those files.

## 7. Conflict with pull request 30

[Pull request 30](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/30) is open.
The title is "Write one BIOM per merged table of a run (one delivery)".
The head commit is `914447a3eedb1f7f1d797e04c863c549983ea7f0`.
This spec does not change that pull request.

The pull request conflicts with this spec in four ways:

1. It publishes one merged BIOM file per table of one delivery to `<outdir>/bioms/`.
   It puts those files in `01_source`, next to the per-sample files.
   This spec puts unmerged per-batch BIOM files in `01_source/cohorts/{cohort}/{version}/omics/`.
   It puts the study merge in `02_harmonized/{cohort}/bioms/{version}/`.
2. It says a later regroup by person or timepoint is outside this pipeline.
   This spec says the pipeline writes the study deposit.
3. It does not write `README.md`.
   This spec tells the pipeline to write `README.md` in each deposit.
4. It does not link an older file from `manifest.json`.

## 8. Out of scope

This document does not change pipeline code.
It does not name each BIOM file inside `bioms/`.
It does not define a person key or a timepoint key.
It does not add a dictionary writer.
It does not add a SafeTensor writer.
It does not choose a folder for `results/` or `pipeline_info/`.
It does not change pull request 30.
It does not change gutz-os.
