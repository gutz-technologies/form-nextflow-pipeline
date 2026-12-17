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
Native handling is tracked in [issue #33](https://github.com/gutz-technologies/form-nextflow-pipeline/issues/33).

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
D/G/S tables, lineage counts, `food_abundance.csv`, `food_content.csv` and three BIOM tables
(the same set nf-reads-profiler kept). Architeuthis's per-read `.k2` (as large as the reads)
is published only with `--medi_publish_filtered_k2 true`. MultiQC 1.35 recognises none of the
filtered reports, so `multiqc_report.html` is optional.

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
three BIOM tables, and an optional MultiQC report.

FORM currently requests about **415 GB RAM** for the Kraken process before
resource caps are applied. The reference path is read directly inside tasks,
so it needs explicit worker staging and adequate disk as well as memory.

## Sources

- [MEDI 1.0.1 source](https://github.com/Gibbons-Lab/medi/tree/c1166dc491e221dc3f182adecc16e2b1239affa7).
- [MEDI 1.0.1 environment constraints](https://github.com/Gibbons-Lab/medi/blob/c1166dc491e221dc3f182adecc16e2b1239affa7/medi.yml).
- [FORM MEDI workflow](https://github.com/gutz-technologies/form-nextflow-pipeline/blob/main/subworkflows/medi.nf).
