# 8. omixer-rpm (Gut-Brain Modules)

omixer-rpm maps ortholog abundances to module abundance and coverage. For FORM,
the intended input is the HUMAnN KO profile and the reference is the curated
Gut-Brain Modules (GBMs) database.

**State:** implemented as `modules/gbm/omixer_rpm` (`--run_gbm true`, or
`--gbm_kos` for GBM only on an existing merged KO table). It reproduces the
CHILD/BIS/GEMMA TRE production method; `tests/check_gbm.sh` runs it on a
synthetic table in CI. MARBLES delivery 1 GBMs were made with the same script
on 2026-12-11.

## Input checks

Use the original merged KO table. The workflow selects the exact
`merged_kos_<version>.tsv` filename. Standalone mode rejects the standard
`merged_kos_relab_*` filename. If you rename a table, verify its scale first.

At least one unstratified KO must be present, even if it falls outside the
157 required KOs. This prevents an unrelated gene-family table from becoming
an all-zero profile. Missing individual KOs still contribute zero. Duplicate
required KOs, invalid abundances and incomplete rows stop the task.
Set `--gbm_coverage` as a fraction between 0 and 1 (default 0.66).

## Software and major dependencies

| Component | Version or identity | Evidence |
| --- | --- | --- |
| omixer-rpm | **1.2** (`v1.2.0` release, `omixer-rpm-1.2-all.jar`) | Used by the FORM module and the TRE production runs; SHA256 `d56efd6ec090a4235bbed58b4659da4faabf42ea17d127c23e3c38ad17d82ef1`, checked in every task |
| Java | **Temurin 17.0.21** | `eclipse-temurin@sha256:57587209…` (multi-arch index); same JRE version as production |
| HUMAnN KO regrouping | See [HUMAnN](04-humann.md) | Supplies ortholog abundances; its mapping release must be recorded |

The rows below describe an earlier local image (omixer-rpm 1.1, Java 21) that
the module does not use; they are kept as inventory history.

Inspected image: `omixer-rpm:1.1-r1`, platform `linux/amd64`.
The [software inventory](../reference/software-inventory.json) records its local
image ID; a registry digest was not available for that local tag.

SHA256 of `omixer-rpm-1.1.jar`, independently downloaded and matched against
`/opt/omixer/omixer-rpm.jar` in the image:

```text
7a1355e34d7f982003971228de2a7014b2161b8ee9413d9ee5933c02c30dd39f
```

## Databases and sources

The source is the [Raes Lab GBM collection](https://code.raeslab.org/GBMs/),
associated with [Valles-Colomer et al. (2019)](https://doi.org/10.1038/s41564-018-0337-x).
The reference snapshot is pinned to commit
`21a2875d39a1b85338b9b10b5fe21eefa634fc55` of `raeslab/GBMs`.

| Artifact | Bytes | SHA256 |
| --- | ---: | --- |
| `GBMs.zip` | 6005 | `d6af41d68fced6a1f3ec3fd0dd712612bcf0bf841d26801e4fe9f0d90c33091a` |
| `GBM.inputfile.txt` | 4685 | `50f808a781326c706a622e3e9a1da79bc6485a65f422bee171bc7743080fd232` |
| `Supplementary.Data.S1.txt` | 11375 | `4c80595ebe1cda28cc25e26e94a913d4a1d317d130cd87f0e7fac4df3baab92e` |

These are checksums of the actual Git LFS payloads, independently matched to
their upstream LFS object identifiers. Pinned download URLs are in the
[GBM database catalog](../reference/databases.md#omixer-rpm-gut-brain-modules).

The existing local `/Databases/omixer-rpm/GBM.inputfile.txt` is **4914 bytes**, with
SHA256 `a73637f95df556af0322be5b32b549b2304e82120ebbbd5751cae58df71eb082`.
It matches the upstream file after CRLF-to-LF normalization, but its exact bytes
differ. The module requires the 4685-byte LF representation pinned above.

## Integration decisions

Fixed to match production (nf-reads-profiler `infra/gbm_mapping.md`):

| Choice | Setting |
| --- | --- |
| Input | HUMAnN merged RPK table of the `kos` regroup (`map_ko_uniref90.txt.gz`, v4-alpha full mapping) |
| Rows | Unstratified KO rows only; `UNGROUPED`, `UNMAPPED` and `\|` species rows dropped; missing required KOs are 0 |
| Definitions | `GBM.inputfile.txt` minus MGB012: 55 modules, 157 KOs |
| Normalization | None (HUMAnN's abundance scale) |
| omixer-rpm | **1.2** (`v1.2.0` release JAR, SHA256 `d56efd6e…`), `-a 1 -c 0.66 --complex-rule all -s median -e 2` |
| Java | Temurin **17.0.21** (`eclipse-temurin` image pinned by digest) |

Results are KO-only partial evidence: eggNOG/TIGRFAM steps are not annotated,
so low coverage does not prove biological absence. Every choice and checksum is
written to `gbm_provenance.tsv`. GBMs and the related
Gut Metabolic Modules (GMMs) are different reference sets; select the GBM input
file for this stage.

## Sources

- [omixer-rpm 1.1 release](https://github.com/raeslab/omixer-rpm/releases/tag/1.1).
- [omixer-rpm input and module formats](https://github.com/raeslab/omixer-rpm).
- [Pinned GBM source](https://github.com/raeslab/GBMs/tree/21a2875d39a1b85338b9b10b5fe21eefa634fc55).
