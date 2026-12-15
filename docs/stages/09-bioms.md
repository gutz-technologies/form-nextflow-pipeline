# 9. BIOM tables

A FORM run covers one sequencing delivery: the samples sequenced together. At
the end of the run, `modules/bioms` writes **one BIOM file per merged table**,
so each output of the delivery is one BIOM next to its per-sample files.
Regrouping by person or timepoint is a later step, from these BIOMs and
harmonized metadata, and is not part of this pipeline.

**State:** module and converter tested locally and in CI (`tests/check_bioms.sh`,
`tests/bioms_stub.nf`); DNAnexus validation pending.

## What it writes

`<outdir>/bioms/`, from the merged tables the run already wrote:

| BIOM | From | Values |
| --- | --- | --- |
| `metaphlan.biom` | `merged_metaphlan_profiles.tsv` | Relative abundance (%), every clade row as MetaPhlAn wrote it |
| `kos.biom`, `ecs.biom`, `pfams.biom`, `pathabundance.biom` | `merged_<feature>_<version>.tsv` | RPK, unstratified rows |
| `<feature>_relab.biom` | `merged_<feature>_relab_<version>.tsv` | HUMAnN relative abundance, unstratified rows |
| `<feature>_stratified.biom` | the same tables, `\|` rows | Only with `--bioms_stratified true` |
| `biom_summary.json` | | Per BIOM: source file, SHA256 of source and BIOM, samples, features, non-zero count, units. No sample IDs |

HUMAnN's `UNMAPPED`, `UNGROUPED` and `UNINTEGRATED` rows are kept. Nothing is
renormalised. Sample IDs are the column names minus the tool's suffix
(HUMAnN's `_Abundance-RPKs` / `-RELAB`, MetaPhlAn's `_<index>`); nothing else
about them changes.

Gene families are left as TSV by default (`bioms_skip`), since a cohort-sized
gene-family matrix is large; remove them from `bioms_skip` to convert them too.

## Checks

The converter (`bin/form_bioms.py`) stops the run on: a repeated sample or
feature ID, a row with the wrong number of values, a negative or non-finite
value, a column total that changes between table and BIOM (relative tolerance
1e-12), or with `--expect-samples`, a table with another sample count.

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
