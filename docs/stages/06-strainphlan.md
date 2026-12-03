# 6. StrainPhlAn

StrainPhlAn builds cohort strain phylogenies from the marker evidence produced
by MetaPhlAn. It is a branch from MetaPhlAn, rather than a consumer of HUMAnN or
BAQLaVa results.

**State:** FORM exposes `--run_strain_profiling` through bioBakery. It is off by
default and requires `--run_taxonomic_profiling true`. The `dnanexus_download`
profile turns it on. The local route has open gaps; see
[Known integration gaps](#known-integration-gaps).

## Software and major dependencies

| Component | Installed version | Role |
| --- | --- | --- |
| StrainPhlAn | **4.2.5**, reported by `strainphlan --version` | Strain reconstruction; distributed with MetaPhlAn |
| MetaPhlAn | 4.2.5 | Marker database and supporting commands |
| Python | 3.8.20 | Runtime |
| PhyloPhlAn | 3.1.1 | Phylogenetic workflow |
| MUSCLE | 5.3 | Multiple sequence alignment |
| RAxML | 8.2.13 | Tree inference |
| BLAST | 2.17.0 | Sequence search |
| SAMtools | 1.25 | Alignment handling |
| Biopython | 1.83 | Sequence handling |

The MetaPhlAn image contains these tools. The
[software inventory](../reference/software-inventory.json) records its digest
and package builds. Marker extraction runs inside the `metaphlan` task, so it
uses this image under `form_docker`. The `strainphlan` tree task does not get
an image from `form_docker`.

## Databases and sources

| Reference | Selected identity | SHA256 |
| --- | --- | --- |
| MetaPhlAn marker metadata `.pkl` | Must match `mpa_vOct22_CHOCOPhlAnSGB_202403` and the profiling index files | **Pending** — `strainphlan-markers` in the [database catalog](../reference/databases.md#strainphlan) |
| Optional clade/reference genomes | Run-specific selection, if supplied | **Pending for any selected genomes**; record accessions and checksums in the run manifest |

Use the official `mpa_vOct22_CHOCOPhlAnSGB_202403` marker archive and
Bowtie2 shards from the [MetaPhlAn database sources](03-metaphlan.md#databases-and-sources).
Use the same release's `.pkl` when aligning reads and extracting markers.
The image-derived corrected index duplicates all 45,872 viral reference
entries and breaks marker extraction. Both marker extraction and tree inference need that
file explicitly in the pinned runtime; do not rely on `latest`. The workflow
passes `<metaphlan_db>/<index>.pkl` to both tools. Leave `--strainphlan_db`
unset so the tree task uses the same file. The `.pkl` is a reference database.
In the workflow, `sample2markers.py` reads the uncompressed MetaPhlAn SAM and
writes one `.json.bz2` consensus marker file per sample. Those markers are run
outputs.

## Known integration gaps

| Current workflow | Required for a validated local run |
| --- | --- |
| `form_docker` leaves the `strainphlan` tree task on the host. | Assign the locked MetaPhlAn image to the tree task, or install the pinned environment on the host. The task resolves `strainphlan` first. |
| The versions record runs `strainphlan.py --version`. The pinned release installs only `strainphlan`, so the recorded version can be empty. | Record `strainphlan --version` from the image in the run manifest. |
| With no `--strainphlan_clades`, the task lists clades with `--print_clades_only` and builds a tree for each. It succeeds with no trees if no clade passes the filters. | Require one explicit species-level genome bin (SGB), such as a `t__SGB` identifier from the pinned database, for the first validation run. |
| The tree file is optional in the workflow's output declaration. | Require a nonempty, parseable Newick tree for the requested clade. An output directory or consensus files alone do not prove that inference succeeded. |
| The workflow has no reference genome input. It skips the tree task, with a warning, when fewer than four samples have markers. | Use at least four samples for a tree run, or add a supported reference input. |

## Two-sample validation target

StrainPhlAn 4.2.5 requires at least **four total inputs** (samples plus
reference genomes) and at least **four retained entries** after marker
filtering. Two metagenomes alone cannot produce a tree with this release. The
workflow also skips the tree task when fewer than four samples have markers. A
two-sample run therefore checks marker extraction only.

1. Run the production Nextflow workflow on two distinct real shotgun samples
   with `--run_strain_profiling true`. Disable unrelated branches for this
   check. Verify the [MetaPhlAn outputs](03-metaphlan.md#expected-outputs) for
   both samples.
2. Require two readable `<sample>.json.bz2` files under `strainphlan/markers/`.
   Expect a log warning that the tree task was skipped.
3. For a tree, use at least four real samples that share an SGB with
   sufficient marker coverage. Set `--strainphlan_clades` to that SGB and keep
   the pinned tool's marker filters unchanged. In the pinned CLI, `-r` accepts
   reference FASTAs, but the workflow has no supported reference input. Require
   a Newick tree under `strainphlan/<clade>/output/` with the sample IDs as
   tips. If fewer than four samples remain after filtering, report that the
   fixture did not qualify. Do not count a partial run as validation.

Local taxonomy-to-strain validation is pending.

## Sources

- [StrainPhlAn documentation](https://github.com/biobakery/MetaPhlAn/wiki/StrainPhlAn-4).
- [Pinned `sample2markers.py` source](https://github.com/biobakery/MetaPhlAn/blob/bd764e4cedce407a5daeea38bc072b19b521548d/metaphlan/utils/sample2markers.py).
- [Pinned `strainphlan` source](https://github.com/biobakery/MetaPhlAn/blob/bd764e4cedce407a5daeea38bc072b19b521548d/metaphlan/strainphlan.py).
- [Measured MetaPhlAn image evidence](../reference/software-inventory.json).
