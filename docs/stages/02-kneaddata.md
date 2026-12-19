# 2. KneadData

KneadData trims reads, filters tandem repeats, and removes host-aligned reads.
FORM's program-selected host reference is **hg39T2T**, the Huttenhower Lab
Bowtie2 **v0.2** bundle from assembly **GCA_009914755.4 / T2T-CHM13v2.0**.
Cleaned reads feed microbial and viral profiling. For MEDI modeling, use
HUMAnN 4's nucleotide-unaligned reads.

**State:** profiling is imported through bioBakery. The software and defaults
below were inspected in the existing candidate DNAnexus image and neighboring
workflow sources. They do not establish that the pending FORM deployment has
already adopted T2T or completed its validation.

## Get the read-count table

Run the [KneadData quickstart](https://github.com/gutz-technologies/form-nextflow-pipeline#quick-start-download-hg39t2t-and-run-kneaddata)
with your own reads or the bundled example. When QC runs, Nextflow calls
`kneaddata_read_count_table` on the sample logs and publishes one TSV at
`<outdir>/kneaddata/merged/kneaddata_read_count_table.tsv`. You do not need to
run the command yourself or enable visualization reports.

If you include the named `FORM` workflow in another Nextflow pipeline, consume
`FORM.out.read_count_table`. This channel emits the same TSV for downstream
processes. It is empty with `--run_qc false` or `--check_inputs_only true`.

### Read denominators for modeling

Count individual reads. A retained pair contributes two reads and a surviving
orphan contributes one. Use the following names when deriving sample metadata
from the table for [MEDI](07-medi.md) and other downstream analyses.

| Derived field | Paired-end columns to sum | Measurement point |
| --- | --- | --- |
| `kneaddata_raw_reads` | `raw pair1` + `raw pair2` | Input to KneadData |
| `kneaddata_qc_reads` | `trimmed pair1` + `trimmed pair2` + any reported `trimmed orphan1` and `trimmed orphan2` | After trimming, before tandem-repeat filtering and host removal |
| `kneaddata_final_reads` | `final pair1` + `final pair2` + any reported `final orphan1` and `final orphan2` | Cleaned output after filtering and host removal |

For single-end data, use the corresponding `raw single`, `trimmed single`
and `final single` counts. Match columns by name and join by library within
delivery. Require a unique match. Count each stage once, even when several
reference databases appear in the table.

Use a missing value for an unavailable stage, a missing mate count or an
explicit `NA`. A measured zero stays zero. Leave fractions undefined when
the denominator is missing or zero. A library with no MEDI input can still
have nonzero KneadData counts. Keep these counts separate from MEDI's
`total_reads`, `total_raw_reads`, `bacteria_reads` and `human_reads`.
Preserve MEDI's original relative abundance when adding the denominators.

## Samples with no reads after QC

FORM checks each sample's KneadData log as soon as QC finishes. One surviving
read, even an orphan, is enough to continue to MetaPhlAn and downstream
profiling. The Nextflow head reads up to four logs concurrently and submits
no per-sample jobs for this check. A resume reads the logs again.
It applies only when QC and taxonomic profiling are enabled together and
the run continues past QC.

FORM requires final counts for both mates (`pair1`, `pair2`) or `single`.
A positive count proves at least one read survived, even if an orphan count
is absent. To exclude a paired sample, both mate counts and both orphan
counts (`orphan1`, `orphan2`) must be explicitly zero. Missing or duplicate
logs, ambiguous zeros, unexpected labels and invalid counts stop the run.

One summary task writes `kneaddata/zero_reads_after_qc.tsv` under the output
directory. It lists excluded samples in sample order with columns `sample`,
`library` and `final_counts`. If every sample has reads, the file contains
only the header.

Excluded samples retain their QC counts and checksums. They have no profile,
so treat their absence from merged profiles as missing data. The MEDI roster
is unchanged. With `medi_input: humann` these samples have no unaligned input.
With `medi_input: kneaddata`, MEDI still receives the cleaned files directly.

If every sample is empty, the report lists all samples and no per-sample
profiling tasks run. Stages requiring a merged table, such as GBM, may
still fail because their inputs are absent.

## Check the published FASTQ files

Each run that executes KneadData writes one `checksums.md5` file.
Nextflow puts this file in `<outdir>/kneaddata/`.
The file has the MD5 checksum of each `*.fastq.gz` file in that directory.
Each line has the hash, two spaces, and the file name.
Nextflow sorts the lines by file name.
The file names are relative to the `kneaddata` directory.
Nextflow does not put the concatenated FASTQ in this directory.
`checksums.md5` does not list that file.

By default (`--kneaddata_checksum_mode distributed`), each sample's files are
hashed in their own small task, and a final task merges the lines, so no
single task stages the whole cohort's reads.
`FORM.out.checksums` carries this file.

### Head mode (opt-in)

`--kneaddata_checksum_mode head` hashes the same files on the Nextflow head
instead. The head reads local files with Java NIO and pipes DNAnexus files
from `dx cat` by immutable file ID. The head needs the DNAnexus CLI for
`dx://` inputs. `--kneaddata_checksum_threads`
(default 8, 1 to 32) sets how many files it reads at once. Hashing starts as
each sample leaves KneadData. The file list, line format, sort order,
published path and `FORM.out.checksums` are the same as in distributed mode.

A ten-sample DNAnexus prototype matched all 40 distributed checksums in
88.1 s with one thread, 24.4 s with four and 13.4 s with eight. The prototype
assigned a sample to each thread. This implementation schedules individual
files, so benchmark it on your workload.

When resuming in head mode, keep these differences in mind.

- Head mode replaces a local manifest atomically. It reuses an identical
  remote manifest. If a remote `checksums.md5` already exists with different
  contents, FORM preserves it, publishes `checksums.<sha256>.md5` in the
  same folder and logs the new path. Use the emitted `FORM.out.checksums`
  path for the current run. Choose a fresh output folder if downstream tools
  always read the literal name `checksums.md5`.
- On the first head run, FORM hashes every selected FASTQ and saves a
  per-session index under `.nextflow/form-md5/` in the launch directory.
  Keep that directory and resume the same session. On DNAnexus, set
  `preserve_cache=true` and pass the session ID as `resume` on the next run.
  The DNAnexus Nextflow launcher includes this index in its cache archive.
  Each successful hash is recorded immediately. Completed entries survive
  an interrupted run if the launcher saves that archive. Terminating a head
  before the archive upload can lose the latest entries.
- Head mode reuses an MD5 only for the same DNAnexus file ID or matching
  local Unix file identity, size and change timestamps. It regenerates the
  sorted manifest from the current file list. New or replaced files are
  hashed, and removed samples are omitted. Entries with invalid integrity
  checks are skipped. Missing entries and unsupported filesystems fall
  back to reading the FASTQs. The log reports
  how many files were reused and hashed. Start a fresh session to force
  verification of every byte.
- Switching modes does not change the KneadData task hashes, so
  `-resume` still reuses KneadData. Moving from head to distributed starts
  the per-sample hashing tasks fresh.
- A DNAnexus `-GET-ENV` config pass hashes nothing. A `-stub-run` publishes
  an empty `checksums.md5`, as the distributed stubs do.

Distributed mode stays the default and the fallback; use it if the head
is short on network or memory headroom.

The channel is empty with `--run_qc false`.
The channel is empty with `--check_inputs_only true`.

Go to the KneadData output directory.
Run the check below.
Confirm that each line shows `OK`.

```bash
cd <outdir>/kneaddata
md5sum -c checksums.md5
```

## Find the host-read count and fraction

For an MGX run, open `<outdir>/kneaddata/<sample>_kneaddata.log`. You can use
an existing log; there is no need to rerun KneadData. For the README quickstart,
replace `SAMPLE` with your sample ID and run:

```bash
rg -n 'Running bowtie2| -x |overall alignment rate' \
  kneaddata-results/kneaddata/SAMPLE_kneaddata.log
```

If the log contains more than one Bowtie2 search, use the one whose `-x`
argument names the human index (`GCA_009914755.4_T2T` for hg39T2T).

- **Host-aligned read count:** In the default Bowtie2 log, add the reads
  that `aligned exactly 1 time` and `aligned >1 times`. Count individual reads,
  not read pairs.
- **Host-aligned fraction:** Read `overall alignment rate`. Its denominator
  is the reads that reached the human-reference screen, after any trimming
  and repeat filtering. It is not the fraction of all raw reads.

For example, in the FORM `SIM01` test log, 2,815 reads aligned once and 1,138
aligned more than once: **3,953 of 7,953 screened reads (49.70%)**.

The merged table at `kneaddata/merged/kneaddata_read_count_table.tsv` reports
reads remaining at each step, not a dedicated host-aligned count or fraction.
Do not subtract final reads from raw reads: that also counts losses from
other QC steps.

## Software and major dependencies

| Component | Installed version | Evidence / role |
| --- | --- | --- |
| KneadData | **0.12.1** Conda package; CLI reports **v0.12.0** | Both observations are retained; QC and decontamination |
| Trimmomatic | **0.40** | Conda metadata and `java -jar /opt/conda/bin/trimmomatic -version` agree |
| Tandem Repeats Finder (`trf`) | **4.10.0rc2**, build `h7b50bb2_0` | Installed Conda metadata; repeat filtering |
| Bowtie2 | **2.5.5**, build `h63e9258_2` | Conda metadata and executable version agree; host alignment |
| Python | 3.8.20 | KneadData runtime |
| FastQC | 0.13.0 | Optional diagnostics, not enabled by default |
| OpenJDK | 11.0.1 | Trimmomatic runtime |
| pigz | 2.8 | Compression after KneadData |

### Public runtime image and checksum

The public ECR image recorded for this KneadData runtime/version observation is:

```text
public.ecr.aws/j5i5h1i5/kneaddata:0.12.1-nodb-dnanexus-r1
```

Platform: **`linux/amd64`**. Its recorded **SHA256 registry digest** is:

```text
sha256:87f9fe73578cffa73d30e08c90099e1fdf69831c42778d3b2a7cd7791f8ae4b3
```

The complete immutable image reference is:

```text
public.ecr.aws/j5i5h1i5/kneaddata@sha256:87f9fe73578cffa73d30e08c90099e1fdf69831c42778d3b2a7cd7791f8ae4b3
```

Record this digest with the run, since the tag can be reassigned. This identifies
the container image; it is separate from the host-index checksums and any checksum
of an exported Docker tar archive.

### Documented version mismatch

**Disposition: document only.** In this image, Conda records KneadData `0.12.1`
while `kneaddata --version` reports `v0.12.0`. Both are retained as observed.
The program decision is to record this discrepancy without changing the installed
software, patching its version string, or rebuilding the image to reconcile it.

The [software inventory](../reference/software-inventory.json) records package
builds and image identity. The [runtime evidence](../reference/kneaddata-runtime.json)
records version-command output, installed source hashes, default settings, and
the inspected workflow/config snapshots. Preserve the KneadData CLI/package
discrepancy when comparing logs; the image tag alone does not resolve it.

## Host database and checksums

| Field | Program selection |
| --- | --- |
| Reference | **hg39T2T** |
| Assembly | **GCA_009914755.4 / T2T-CHM13v2.0** |
| Prebuilt index | **Homo_sapiens_hg39_T2T_Bowtie2_v0.2.tar.gz** |
| Index prefix | `GCA_009914755.4_T2T` |
| Integrity record | Six program-supplied SHA256 values, independently matched against the extracted `.bt2` files on 2026-11-20 |
| Archive | 3,882,451,903 bytes; SHA256 `183b4a28a1fe87b1f93f9fdd8c4b9381e89b8c928e6c610c8c295fb818d93b63`; distributor MD5 `b0323c21fa64d8c56eb390155b3987f1` |

The [host-reference page](../reference/kneaddata-host.md) contains the download
and NCBI source links, the complete checksum table, a downloadable `sha256sum`
manifest, and verification instructions. The original index-builder version
cannot be recorded: a Bowtie2 index does not store it. The **runtime** Bowtie2
version above does not establish which Bowtie2 release built the downloaded
index.

## Runtime flags and precedence

Runtime behavior comes from three layers: the Nextflow process generates the
KneadData command; the selected site supplies image/reference locations and task
resources; KneadData supplies defaults for flags the command does not set.

FORM includes bioBakery defaults before FORM settings. A selected site then
overrides the relevant settings, followed by the run YAML and pipeline CLI
parameters. Within the inspected command, `kneaddata_options` is appended last.
It can pass nested tool options and can replace earlier scalar arguments if the
same option is repeated. Keep resource and input flags aligned with the process
allocation instead of accidentally overriding them in that string.

### Flags generated by the workflow

| Setting / flag | Inspected default | Effect |
| --- | --- | --- |
| `run_qc` | `true` | Enables the QC branch |
| Single-end input | `--unpaired <reads>` | One input file |
| Paired-end input | `-i1 <R1> -i2 <R2>` | Mate files from the sample channel |
| Host input | `--reference-db <directory>` | One flag per configured reference; FORM MGX selects its host reference |
| Output | `--output ./ --output-prefix <sample>_kneaddata` | Writes into the task working directory |
| Task threads, single-end | `--threads ${task.cpus}` | Nested tools use the allocated CPU count; `--processes` keeps KneadData's default of 1 |
| Task threads, paired-end | `--processes ${task.cpus}`, no `--threads` | Nested tools use KneadData's default of **1 thread**. The `form_docker` profile appends `--threads 8 --processes 1` to use the task allocation without multiplying it |
| `kneaddata_bypass_trim` | `false` | `--bypass-trim` is omitted; trimming runs |
| `kneaddata_remove_intermediate_files` | `true` | Adds `--remove-intermediate-output` |
| `kneaddata_options` | Empty string | No additional tool options unless supplied in the YAML/site config |
| Host reference check | `form_host_check: true` | FORM stops the run before any task if a local `host_genome` lacks `GCA_009914755.4_T2T.*.bt2` |
| Minimum versions | `form_min_kneaddata: 0.12`, `form_min_bowtie2: 2.5.5` | FORM stops the run after the first KneadData task reports an older version |

The paired-end command that bioBakery generates is equivalent to this template
before task-specific values are substituted:

```bash
kneaddata \
  -i1 SAMPLE_R1.fastq.gz -i2 SAMPLE_R2.fastq.gz \
  --reference-db HOST_INDEX_DIRECTORY \
  --output ./ --output-prefix SAMPLE_kneaddata \
  --processes ALLOCATED_CPUS \
  --remove-intermediate-output
```

With `-profile local,form_docker`, `--threads 8 --processes 1` is appended after
these arguments, because `kneaddata_options` is added last.

After KneadData, the wrapper compresses FASTQ outputs using
`pigz -p ${task.cpus}`. For paired input it concatenates the two cleaned mate
files and both unmatched files into a single compressed file for downstream
profiling, while publishing the individual paired/unmatched outputs. This
concatenation is a wrapper operation; it does not use `--cat-final-output`.

### Trimmomatic defaults inside the image

Trimming is enabled. The image's KneadData configuration selects **NexteraPE**
adapters and Phred+33 quality scores unless the YAML changes those choices.
KneadData launches Java with `-Xmx500m`, selects `PE` or `SE`, and forwards its
thread count and `-phred33`.

The automatically constructed trimming operations, in order, are:

| Step | Paired-end setting | Single-end setting |
| --- | --- | --- |
| Initial length filter | `MINLEN:60` | `MINLEN:60` |
| Adapter clipping | `ILLUMINACLIP:<adapter-dir>/NexteraPE-PE.fa:2:30:10:8:TRUE` | `ILLUMINACLIP:<adapter-dir>/NexteraPE-PE.fa:2:30:10` |
| Quality trimming | `SLIDINGWINDOW:4:20` | `SLIDINGWINDOW:4:20` |
| Final length filter | `MINLEN:floor(0.5 × L)` | `MINLEN:floor(0.5 × L)` |

`L` is the length of the **first sequence in the first input FASTQ**, read after
decompression/header handling. It is not a fixed 50-base threshold or a
cohort-wide read-length estimate. For a 150-base first read, the final operation
is `MINLEN:75`. The single-end NexteraPE adapter filename above reflects the
inspected implementation. Its adapter directory is
`/opt/conda/lib/python3.8/site-packages/kneaddata/adapters`.

Clipping uses seed mismatches `2`, palindrome threshold `30`, and simple threshold
`10`; the paired-end form adds minimum adapter length `8` and `keepBothReads=TRUE`.
The sliding window is four bases with an average-quality threshold of 20.
`--sequencer-source none` removes the adapter-clipping and initial `MINLEN:60`
steps, retaining the sliding-window and adaptive final length filter.

Passing `--trimmomatic-options` **replaces** this automatically assembled list;
it does not merely add one more operation. Likewise, `--max-memory` controls
Trimmomatic's Java heap. Nextflow's `memory` request and `params.max_memory`
are separate resource settings and do not automatically change `-Xmx500m`.

### Tandem Repeats Finder defaults

Repeat filtering runs by default, even when the command does not include
`--run-trf`. That flag is a legacy opt-in spelling; `--bypass-trf` disables the
default repeat-filtering stage. Trimmomatic's `--bypass-trim` is a separate switch.

| KneadData flag | Value | TRF interpretation |
| --- | ---: | --- |
| `--match` | 2 | Match weight |
| `--mismatch` | 7 | Mismatch penalty |
| `--delta` | 7 | Indel penalty |
| `--pm` | 80 | Match probability |
| `--pi` | 10 | Indel probability |
| `--minscore` | 50 | Minimum reported alignment score |
| `--maxperiod` | 500 | Largest reported repeat period |

The TRF option sequence is `2 7 7 80 10 50 500 -h -ngs`. KneadData converts
inputs to FASTA and invokes its `kneaddata_trf_parallel` helper with
`--nproc <threads>`. The base paired-end wrapper requests one process per task
CPU and one nested-tool thread. The `form_docker` override instead uses one
process and eight nested-tool threads.

### Bowtie2 and paired-read decontamination defaults

The default search preset is **`--very-sensitive-local`**. KneadData adds
`--phred33` and forwards the allocated thread count; the matching hg39T2T index
is discovered from the reference directory. Local alignment allows soft clipping.
Bowtie2 remains the host-search engine unless `--run-bmtagger` is explicitly set.

For paired input, `--decontaminate-pairs` defaults to **`strict`**: if either mate
aligns to the host, the pair is removed. `lenient` removes a pair only when both
mates align; `unpaired` treats mates independently. Single-end input uses the
unpaired mode. `--reorder` is not enabled by default. Multiple reference
searches are serial under the `form_docker` profile's one-process override.

An explicit `--bowtie2-options` value replaces the default preset list; include
the intended preset if retaining it. FastQC at the beginning/end and
`--run-trim-repetitive` are also opt-in. Trimmomatic adapter/quality trimming,
TRF filtering, and Bowtie2 host depletion run without those FastQC flags.

### DNAnexus site resources and reference placement

FORM's `dnanexus_download` profile downloads references to each worker's SSD.
Set `dnanexus_queue_size` to a positive integer in the run YAML, or pass
`--dnanexus_queue_size` when invoking Nextflow. The limit covers submitted
tasks across the entire run and defaults to 200. bioBakery's DNAnexus profile uses 50; at
that limit, long HUMAnN tasks can hold every slot while later KneadData tasks wait.

| Setting | Generic bioBakery default | FORM `dnanexus_download` setting |
| --- | --- | --- |
| CPUs for each QC task | `8 × task.attempt`, capped by `max_cpus` | **8**, fixed |
| Memory | `16 GB × task.attempt`, capped by `max_memory` | **28 GB**, fixed |
| Time | `8 h × task.attempt`, capped by `max_time` | Inherited from the generic QC selector |
| Worker instance | Executor-dependent | `mem3_ssd2_v3_x16` |
| Queue limit | Executor-dependent | `executor.queueSize = dnanexus_queue_size` (default 200) across tasks |
| Docker UID/GID | Site-dependent | `-u $(id -u):$(id -g)` |
| Reference placement | `host_genome` must be visible to the task | Downloads and binds the configured in-task database directory |
| Additional KneadData options | Empty | No tool-option override in the inspected site configs |

The generic caps are `max_cpus: 32`, `max_memory: 128.GB`, and
`max_time: 240.h`. The fixed site CPU/memory settings do not call `check_max()`;
lowering those generic caps alone does not lower the site's fixed requests.
The inherited retry policy permits two retries for selected resource/signal
exit statuses (`125, 143, 137, 104, 134, 139`) and lost workers with no exit
status; other failures use `finish`.

Reference download/bind settings govern **where** the database becomes visible.
They do not change Bowtie2 sensitivity or the trimming/TRF defaults. Older
neighboring `hg37dec` paths/images are legacy configuration and must not be
carried forward as FORM's selected host reference. The
[host-reference page](../reference/kneaddata-host.md#runtime-placement) documents
the dedicated T2T directory and the remaining deployment handoff.

To restate the current biological defaults explicitly in a run YAML:

```yaml
run_qc: true
kneaddata_bypass_trim: false
kneaddata_remove_intermediate_files: true
kneaddata_options: >-
  --sequencer-source NexteraPE
  --quality-scores phred33
  --decontaminate-pairs strict
  --bowtie2-options='--very-sensitive-local'
```

This leaves adaptive Trimmomatic settings and default TRF parameters intact.
Choose an adapter setting appropriate to the actual library if it differs from
the configured default. These controls belong in the YAML; they do not add
fields to FORM's reads-folder-only pipeline schema.

## Running outside DNAnexus

Use the `form_docker` profile with a site profile, for example
`-profile local,form_docker`. The [README](https://github.com/gutz-technologies/form-nextflow-pipeline#quick-start-download-hg39t2t-and-run-kneaddata)
gives the complete steps: image and database sources, download, checksum,
run, and log check.

The image (like the pinned MetaPhlAn and HUMAnN images) starts with a dxfuse entrypoint (`/usr/local/bin/dx-reference-entrypoint.sh`)
that mounts DNAnexus references. Off DNAnexus, set `DXFUSE_ENABLED=false` in the
container environment; `form_docker` does this. Without it, every task fails with
`DNAnexus references: set DX_REFERENCE_PROJECT or forward DX_PROJECT_CONTEXT_ID`.
The image's default user is `mambauser` (UID 57439), so `form_docker` also runs
containers as the launching user.

A 2026-11-20 test run with `-profile local,form_docker` used 2,000 read pairs
simulated from T2T chromosome 8 and 2,000 random pairs. KneadData removed all
2,000 human pairs and kept all 2,000 random pairs. The task reported
KneadData `0.12.0` and Bowtie2 `2.5.5`.

## Sources and verification

- [Huttenhower hg39T2T v0.2 index](https://huttenhower.sph.harvard.edu/kneadData_databases/Homo_sapiens_hg39_T2T_Bowtie2_v0.2.tar.gz)
  and [NCBI source assembly](https://www.ncbi.nlm.nih.gov/datasets/genome/GCA_009914755.4/).
- [Host checksum manifest](../reference/checksums/kneaddata-hg39-t2t-v0.2.sha256),
  supplied by the program owner and matched against the extracted archive on
  2026-11-20. Rerun it for each production staging location.
- [Installed-image defaults and workflow source hashes](../reference/kneaddata-runtime.json).
- [Full software/image inventory](../reference/software-inventory.json).

For a specific run, inspect the task's `.command.sh` for the generated KneadData
command and its KneadData log for the expanded nested tool commands. Record the
chosen image digest, YAML, host verification result, and task allocation together.
