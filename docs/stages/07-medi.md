# 7. MEDI

MEDI classifies food-derived reads and estimates food abundance and nutrient
content. FORM owns the MEDI process modules and connects them to bioBakery
outputs.

**State:** production-tested as MEDI only on kept reads (`--medi_reads`) with the
one-VM profile `dnanexus_medi_local`:
- DNAnexus Dev (2026-12-11/12): 8 public CHILD samples, food calls matching the AWS
  (nf-reads-profiler) run of the same method.
- Gutz Main (2026-12-12 to 2026-12-15) ran MARBLES at `690fe82` on
  `mem3_ssd1_v2_x96` (high). Delivery 1 took 54 min for 96 samples ($6.73),
  delivery 3 took 40 min for 33 ($4.94), and delivery 2 ran 563 in three
  batches of 94–97 min each ($35.24 total).

For a HUMAnN-based analysis, record samples without unaligned reads as
no-input. Substituting cleaned FASTQs changes the input population. The initial
MARBLES runs made that substitution for 16 samples. On December 16, a separate
merge tool excluded those calls and rebuilt the delivery BIOMs with zero columns
for no-input and no-hit samples, retaining all 692 columns across deliveries.
FORM now does this itself ([issue #33](https://github.com/gutz-technologies/form-nextflow-pipeline/issues/33)):
see [Modeling tables](#modeling-tables). The native handling is tested on
synthetic fixtures only and has not yet been run on DNAnexus.

MEDI inside the full FORM run on DNAnexus is not yet tested.

### MEDI on reads an earlier run kept, on one DNAnexus VM

```yaml
# run YAML (nextflow_params_file); applet built with --profile dnanexus_medi_local
medi_reads: 'dx://project-xxxx:/<run>/humann/humann_v4a/unaligned_reads/*_bowtie2_unaligned.fa'  # or a .txt list
medi_db_dx: 'project-xxxx:/09_workspaces/gutz/00_software/medi/releases/db-20260310'
medi_image_dx: 'project-xxxx:file-xxxx'   # form-medi:1.0.1-c1166dc-amd64 (docker save | gzip)
outdir: 'dx://project-xxxx:/<results>'
```

Launch the head on `--instance-type mem3_ssd1_v2_x96` (768 GB RAM, 3.6 TB disk).
Every task runs on that VM. The first Kraken2 task mounts a 470 GB tmpfs (`medi_tmpfs_size`)
and downloads the database (415 GiB) into it (~25 min); Kraken2 tasks then share the
memory-mapped hash (one copy; each task's RSS counts it), 6 at a time with 16 CPUs, ~25 s per 1 GB sample. The hash must stay in RAM: on
`mem3_ssd1_v2_x64` with the hash in the disk page cache, MARBLES d1 staged 481 GB of reads,
the hash was evicted, and four Kraken2 tasks ran 15 h without finishing (2026-12-12). DNAnexus's `-GET-ENV` config pass runs no tasks.

Build the applet in a project that allows builds, with dxpy >= 0.422: an applet built with dx
0.412 bundles an older nextaur plugin and fails in Gutz Main with `ERROR ~ Conversion = '4'` at
`-GET-ENV`. A Dev-built applet runs in Main. A `.txt` list line is a path, or
`sample<TAB>path[<TAB>path...]` (several files classified as one sample).

Published: per sample, the filtered Kraken2 report and Bracken D/G/S counts; per run, merged
D/G/S tables, lineage counts, `food_abundance.csv`, `food_content.csv`, and the
[modeling tables](#modeling-tables) under `biom/`. To report samples that have no
retained unaligned reads, list every expected sample in `--medi_roster`. Architeuthis's per-read `.k2` (as large as the reads)
is published only with `--medi_publish_filtered_k2 true`. MultiQC 1.35 recognises none of the
filtered reports, so `multiqc_report.html` is optional.

## Modeling tables

MEDI writes these files to `<outdir>/medi/biom/`. They are built after
`quantify.R` by `bin/medi_model_tables.py`. The original long tables,
`food_abundance.csv` and `food_content.csv`, are published unchanged.

| File | Values |
| --- | --- |
| `medi_food_abundance.biom` | MEDI's `relative_abundance` per food. The values are the same as in earlier runs. |
| `medi_food_reads.biom` | MEDI's Bracken-estimated `reads` per food. Food IDs and cells match the abundance table. |
| `medi_food_content_nutrients.biom` | Nutrient content in each observation's `unit`. See [content units](#content-units). |
| `medi_food_content_compounds.biom` | Compound content in each observation's `unit`. See [content units](#content-units). |
| `medi_sample_status.tsv` | One row per expected sample, with the status, input and denominators. `NA` marks a missing value. |
| `medi_no_input.tsv` | The samples that had no input, each with a reason. |
| `medi_table_definitions.tsv` | A definition of each table and metadata field. |

For each food, the reads value is the reads of the food's matched taxon.
`relative_abundance` equals `reads / total_reads`. If several foods match
one taxon, each food gets that taxon's reads. A column of the reads table can
therefore sum to more than `total_reads`. Nutrient and compound observations
keep `name` and `unit`, and gain `compound_id` and `source_type`.

### Content units

MEDI can report one nutrient or compound in several units. In each sample,
the tables keep one row per compound. They use the first mg/100g row if available,
otherwise the first row. Values are MEDI's `abundance` and are never
converted.

Each observation is one compound in one unit. Its ID is
`<compound_id>|<unit>`, for example `9001|mg/100g`. A missing unit gives
`9001|`. If one sample keeps mg/100g and another keeps mg/kg, the compound
has two observations, and each sample has a value in only one of them. No
observation mixes units.

Use the observation metadata fields `compound_id` and `unit` when reading
the table. The ID uses percent encoding for non-ASCII characters and
reserved characters such as `%` and `|`. For example, the unit `α-TE`
appears as `%CE%B1-TE` in the ID and as `α-TE` in the metadata.

Providers and deliveries use the same IDs for matching quantities even
when a provider reports only one unit. Do not sum rows across units.
A zero in an alternate unit row can mean the sample used a different unit.

Runs before this change used the bare `compound_id` as the ID and labelled it
with the first unit seen, even when other samples' values were in another
unit. Those tables can mix units within an observation. Their IDs do not
match the new IDs, so rebuild them from the published `food_content.csv`
and the original roster, completion evidence and counts using
`bin/medi_model_tables.py`. Avoid mixing old and new tables.
Food abundance and food reads IDs are unchanged.

### Samples and status

All four BIOM tables have the same columns: one for each expected sample.
Every column has this sample metadata.

| Field | Values |
| --- | --- |
| `medi_status` | `observed`: MEDI called at least one food. `no_food_hits`: MEDI ran on the sample's reads and called no food. `no_input`: the sample had no reads to classify. |
| `medi_input` | `unaligned_reads`: HUMAnN 4 nucleotide-unaligned reads. `cleaned_reads`: `--medi_input kneaddata`. `none`: no input. |
| `total_reads`, `total_raw_reads`, `bacteria_reads`, `human_reads` | MEDI's denominators from `quantify.R`. |
| `kneaddata_raw_reads`, `kneaddata_qc_reads`, `kneaddata_final_reads` | Present only when a KneadData table is available. See [read denominators](02-kneaddata.md#read-denominators-for-modeling). |

Every expected sample has a column. Use `no_food_hits` as an observed zero
and mask `no_input` as missing in the model. Both have all-zero columns.

A sample that had input but whose MEDI tasks did not finish is an error, not
a zero column. MEDI treats a sample as finished when Bracken has written all
three of its D/G/S files or when `quantify.R` has written a row for it. If
neither genus nor species has any counts, MEDI skips food quantification.
If only one rank has counts, the run stops because the pinned quantifier
requires both lineage tables. A failed quantification also stops the run.

A denominator that was not measured is missing, not zero. BIOM stores a
missing value as `NaN`, and the TSV stores it as `NA`. A no-input sample has
no MEDI totals. A no-hit sample keeps the totals `quantify.R` measured. A
no-hit sample with no species-level reads has no `quantify.R` row, so its
totals are missing. KneadData counts never replace MEDI's own totals.

Numeric metadata is stored as floating-point numbers so that a missing value
can be `NaN`. Every count is a whole number.

### Expected samples

- **Full run, `--medi_input humann`.** The roster includes all cleaned samples.
  If profiling was skipped after QC or HUMAnN produced no unaligned FASTA, MEDI records it as `no_input` and
  logs a warning that lists those samples. MEDI never classifies that
  sample's cleaned reads instead. KneadData counts are added from the run's
  own read-count table.
- **Full run, `--medi_input kneaddata`.** Every sample has `cleaned_reads`.
- **MEDI only, `--medi_reads`.** Without `--medi_roster`, the expected
  samples are the samples that have reads. With `--medi_roster`, they are the
  samples in the roster. A roster sample with no reads is `no_input`, and
  reads for a sample missing from the roster stop the run. If a roster is
  given, a glob that matches no files is valid and makes every sample
  `no_input`. Add KneadData counts with `--medi_kneaddata_counts`.

```yaml
medi_reads: 'dx://project-xxxx:/<run>/humann/humann_v4a/unaligned_reads/*_bowtie2_unaligned.fa'
medi_roster: 'dx://project-xxxx:/<run>/medi_roster.txt'        # optional: one sample per line
medi_kneaddata_counts: 'dx://project-xxxx:/<run>/kneaddata/merged/kneaddata_read_count_table.tsv'  # optional
```

The roster has one sample per line. Lines that start with `#` are skipped,
as is a `sample_id` header. Only the first tab-separated column is read.

### Re-read published MEDI outputs

To build the modeling tables from a published `medi/` directory without
re-running profiling, run the script locally. It needs Python with pandas,
NumPy and biom-format. The TRE profile’s `form-medi:1.0.1-c1166dc-amd64`
image includes these dependencies. The base `colinbrislawn/medi:1.0.1`
image lacks biom-format.

```bash
bin/medi_model_tables.py \
    --roster roster.tsv \
    --medi-dir results/medi \
    --kneaddata-counts kneaddata_read_count_table.tsv \
    --outdir model/
```

- `--roster` lists every expected sample as `sample<TAB>medi_input[<TAB>note]`,
  where `medi_input` is `unaligned_reads`, `cleaned_reads` or `none`.
  Alternatively, list bare sample IDs and pass `--input-samples`, a file of
  the samples that had input.
- `--medi-dir` reads `food_abundance.csv`, `food_content.csv` and
  `bracken/{D,G,S}/`. The Bracken files show which samples finished. You can
  also supply both `--food-abundance` and `--food-content` together with
  either `--bracken-dir` or `--completed`. Bracken completion alone does
  not establish that a sample had no food hits. Nutrient or compound rows
  require a food call for the same sample.
- If MEDI output exists for a sample marked `none`, the script drops that
  output, leaves a zero column, and warns. This handles runs that classified
  cleaned reads in place of missing unaligned reads, such as the initial
  MARBLES runs.
- Run the script once per delivery. In the KneadData table, a sample's row
  must be `<sample>` or `<sample>_kneaddata`. The table names each row after
  the log file up to its first dot, so a sample ID that contains a dot does
  not match and its counts are missing.

### QC tables

The Kraken2 reports, Bracken D/G/S files, merged tables, lineage counts and
MultiQC report are QC outputs. They are not part of the modeling contract.

### Tests

- `tests/test_medi_model_tables.py` (Python `unittest`) covers mixed,
  all-no-input and all-no-hit cohorts, failed or partial samples, missing
  denominators, KneadData parsing, the local entrypoint and the original
  converter. Its fixtures in `tests/medi_model/` are synthetic. The two CSVs
  were written by MEDI 1.0.1's `quantify.R` from the made-up tables in
  `tests/medi_model/quantify_input/`.
- `tests/test_medi_content_units.py` checks mixed units, provider joins,
  record selection and Unicode units after writing and reading BIOM files.
- `tests/check_medi_roster.sh` stub-runs `--medi_reads` with `--medi_roster`,
  checks the roster guard, and runs the real modeling step for an
  all-no-input cohort.
- `tests/medi_stub.nf` stub-runs the full-run input, where HUMAnN wrote
  unaligned reads for two of three samples.

## Software and major dependencies

| Component | Version evidence | Role |
| --- | --- | --- |
| MEDI | **1.0.1** (`c1166dc`) in `containers/medi/Dockerfile`; the build checks the commit | Food quantification scripts (`quantify.R` counts `d__Bacteria`; 0.2.1 counted `k__Bacteria` and reported 0) |
| Kraken2 | **2.1.3** in the upstream 1.0.1 environment | Read classification |
| Bracken | **2.6.0** in that environment | Abundance estimation; FORM uses 150 bp distributions |
| Architeuthis | **>=0.5.0**, exact installed version pending | Mapping filtering, taxonomy merge, lineage |
| Python | **>=3.8** upstream constraint; exact runtime pending | Python helpers |
| R / data.table / Biostrings | Exact installed versions pending | Quantification and taxonomy helpers |
| pandas / NumPy / biom-format / HDF5 | Exact installed versions pending | FORM CSV-to-BIOM conversion |
| MultiQC | **1.22.3** FORM image tag | Standalone FORM report process |

FORM currently defaults to `colinbrislawn/medi:1.0.1`,
`colinbrislawn/metaphlan:4.2.4` for BIOM conversion, and
`ghcr.io/multiqc/multiqc:v1.22.3`. The README identifies the first two images
as ARM builds, so their digests, platform, and installed dependencies must be
verified or replaced for the selected DNAnexus workers.

The upstream MEDI environment requests MultiQC `>=1.28.0`; that is distinct
from FORM's separate reporting image. Upstream environment constraints describe
the source release and do not prove the contents of either MEDI Docker image.

## Databases and sources

| Reference | Required identity | SHA256 |
| --- | --- | --- |
| MEDI Kraken2/Bracken database | Full database including `taxo.k2d`, taxonomy, and 150 bp Bracken distributions | **Pending** — `medi-kraken` |
| Food-to-taxon table | Exact `medi_food_matches` CSV | **Pending** — `medi-food-matches` |
| Food contents table | Exact `medi_food_contents` CSV | **Pending** — `medi-food-contents` |

See the [MEDI database catalog](../reference/databases.md#medi). The upstream
project describes constructing references from food matches, NCBI sequences,
taxonomy, and decoys. An exact snapshot/build identifier is required because
re-running that construction against current sources can change the database.

## Inputs, outputs, and resources

The default `medi_input: humann` consumes HUMAnN's nucleotide-unaligned reads;
`medi_input: kneaddata` uses the full cleaned reads. Outputs include per-sample
Kraken reports, Bracken counts, lineage tables, food abundance/content CSVs,
the four modeling BIOM tables with their status table, and an optional
MultiQC report.

FORM currently requests about **415 GB RAM** for the Kraken process before
resource caps are applied. The reference path is read directly inside tasks,
so it needs explicit worker staging and adequate disk as well as memory.

## Sources

- [MEDI 1.0.1 source](https://github.com/Gibbons-Lab/medi/tree/c1166dc491e221dc3f182adecc16e2b1239affa7).
- [MEDI 1.0.1 environment constraints](https://github.com/Gibbons-Lab/medi/blob/c1166dc491e221dc3f182adecc16e2b1239affa7/medi.yml).
- [FORM MEDI workflow](https://github.com/gutz-technologies/form-nextflow-pipeline/blob/main/subworkflows/medi.nf).
