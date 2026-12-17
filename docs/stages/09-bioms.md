# 9. BIOM tables

A FORM run covers one sequencing delivery: the samples sequenced together. At
the end of the run, `modules/bioms` writes **one BIOM file per merged table**,
so each output of the delivery is one BIOM next to its per-sample files, plus a
`README.md` for the deposit. These are the delivery's *unmerged* BIOMs: its own
samples are merged, other deliveries are not joined.

**State:** module and converter tested locally and in CI (`tests/check_bioms.sh`,
`tests/bioms_stub.nf`); DNAnexus validation pending.

## What it writes

`<outdir>/bioms/` holds `README.md`, `biom_summary.json` and a `bioms/` folder with
the BIOMs, the same layout as a `02_harmonized/<cohort>/bioms/<version>/` deposit.
From the merged tables the run already wrote:

| BIOM | From | Values |
| --- | --- | --- |
| `metaphlan.biom` | `merged_metaphlan_profiles.tsv` | Relative abundance (%), every clade row as MetaPhlAn wrote it |
| `kos.biom`, `ecs.biom`, `pfams.biom`, `pathabundance.biom` | `merged_<feature>_<version>.tsv` | Unstratified rows in the original units. HUMAnN 4 gene families report adjusted CPMs. The pathway header gives no unit, so the summary records `null` |
| `<feature>_relab.biom` | `merged_<feature>_relab_<version>.tsv` | HUMAnN relative abundance, unstratified rows |
| `<feature>_stratified.biom` | the same tables, `\|` rows | Only with `--bioms_stratified true` |
| `biom_summary.json` | | Per BIOM: source file, SHA256 of source and BIOM, samples, features, non-zero count, units. No sample IDs |
| `README.md` | | Who wrote the deposit (pipeline version and commit), sample count, one row per BIOM. No sample IDs |

The converter stores HUMAnN's `# READS_INITIAL` and `# READS_UNMAPPED` as
`reads_initial` and `reads_unmapped` sample metadata on both outputs. The summary preserves the header separately
from the units. For `_relab` tables the name takes precedence over the CPM
label retained by HUMAnN. An explicit `--units NAME=units` overrides inference.

HUMAnN's `UNMAPPED`, `UNGROUPED` and `UNINTEGRATED` rows are kept. Nothing is
renormalised. Sample IDs are the column names minus the tool's suffix
without other changes. HUMAnN can append `_Abundance` alone or with
`-RPKs`, `-RELAB` or `-CPM`. MetaPhlAn's `_<index>` comes from its
`#mpa_v...` line.

Gene families are left as TSV by default (`bioms_skip`), since a cohort-sized
gene-family matrix is large; remove them from `bioms_skip` to convert them too.

## Where the BIOMs go

Decided with James Morton on 16 December 2026 (spec
0002 in [#31](https://github.com/gutz-technologies/form-nextflow-pipeline/pull/31) and gutz-os spec 0008 in [gutz-os#36](https://github.com/gutz-technologies/gutz-os/pull/36)):

| Where | Holds |
| --- | --- |
| `01_source/cohorts/<cohort>/<version>/omics/` | Each delivery's unmerged BIOMs (this stage's output) with its `README.md`. `<version>` is the data tranche. The layout inside `omics/` is not fixed. |
| `02_harmonized/<cohort>/bioms/<version>/` | The cohort's merged BIOMs: one BIOM per output joining every delivery, **one column per sample** (no regrouping by person or timepoint). The version holds `README.md`, a flat `bioms/`, `biom_summary.json`, `logs/` (with `pipeline_info/`), `config/` (the run's `nextflow.config` and params) and `kneaddata/` (KneadData read counts and logs when we ran KneadData). |

- Each `bioms` version is a full record of the cohort. A merged BIOM that gains
  samples is rebuilt; an unchanged file is listed in the new `manifest.json`,
  not copied.
- File names are free (`kos.biom` or `ko.biom`) but stay the same across the
  versions of a cohort.
- Product `nextflow` is gone: other raw outputs stay in `05_scratch`.
- Seal a `bioms` version after the run, once each BIOM has the expected samples
  and features. gutz-os can't seal from inside a Nextflow task until its Phase 5.
- No BIOMs in `02_harmonized/<cohort>/metadata/`.

This stage writes the delivery BIOMs. Joining deliveries and placing files in
`01_source` and `02_harmonized` are not in the pipeline yet.

## Checks

The converter rejects empty or repeated IDs, duplicate read metadata,
rows of the wrong width, and negative or non-finite values. It checks column
totals against the saved BIOM with a relative tolerance of 1e-12 and no
absolute tolerance. With `--expect-samples`, each input must have the
specified number of samples.

## Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `run_bioms` | `true` | Write the BIOMs |
| `bioms_stratified` | `false` | Also write HUMAnN's stratified rows |
| `bioms_skip` | `genefamilies,genefamilies_relab` | Merged HUMAnN tables to leave as TSV |
| `bioms_container` | HUMAnN's image | Needs Python with biom-format, NumPy and SciPy |

## Deliveries split across runs

When one delivery needed several runs (resumes on a subset of samples), each
run's merged tables cover only its own samples. Rebuild the delivery's merged
tables from the per-sample outputs first (the same `humann_join_tables` and
`merge_metaphlan_tables.py` commands), then run `bin/form_bioms.py` on them.
