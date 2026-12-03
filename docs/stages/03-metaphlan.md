# 3. MetaPhlAn

MetaPhlAn estimates microbial taxonomic abundances and produces marker alignments.
In FORM's shotgun workflow, MetaPhlAn consumes cleaned FASTQ files when
KneadData is enabled. Its taxonomic profiles feed HUMAnN and BAQLaVa. When
strain profiling is enabled, MetaPhlAn's task uses the uncompressed SAM
to produce consensus markers for [StrainPhlAn](06-strainphlan.md).

**State:** FORM runs the bioBakery MetaPhlAn module and pins the 4.2.5 image in
`local,form_docker`. A real-sample run through all taxonomy outputs is still
pending. See [Local run checks](#local-run-checks).

## Software and major dependencies

| Component | Installed version | Role |
| --- | --- | --- |
| MetaPhlAn | **4.2.5** | Taxonomic profiling |
| Python | 3.8.20 | Runtime |
| Bowtie2 | 2.5.5 | Marker alignment |
| SAMtools | 1.25 | Alignment handling |
| NumPy | 1.24.4 | Numerical operations |
| pandas | 2.0.3 | Tables |
| SciPy | 1.10.1 | Scientific computing |
| Biopython | 1.83 | Sequence handling |

Inspected image:
`public.ecr.aws/j5i5h1i5/metaphlan:4.2.5-nodb-dnanexus-r1`.
See its registry digest and package build identifiers in the
[software inventory](../reference/software-inventory.json).

## Databases and sources

| Reference | Selected identity | Download | SHA256 |
| --- | --- | --- | --- |
| Marker metadata | `mpa_vOct22_CHOCOPhlAnSGB_202403.tar` — contains the `.pkl` and marker FASTA | [Archive](https://cmprod1.cibio.unitn.it/biobakery4/metaphlan_databases/mpa_vOct22_CHOCOPhlAnSGB_202403.tar) · [MD5](https://cmprod1.cibio.unitn.it/biobakery4/metaphlan_databases/mpa_vOct22_CHOCOPhlAnSGB_202403.md5) | **Pending SHA256**; distributor MD5 `91d57912faab6bfd3526a49d9e83da8c` |
| Bowtie2 index | `mpa_vOct22_CHOCOPhlAnSGB_202403_bt2.tar` — contains the `.bt2l` files | [Archive](https://cmprod1.cibio.unitn.it/biobakery4/metaphlan_databases/bowtie2_indexes/mpa_vOct22_CHOCOPhlAnSGB_202403_bt2.tar) · [MD5](https://cmprod1.cibio.unitn.it/biobakery4/metaphlan_databases/bowtie2_indexes/mpa_vOct22_CHOCOPhlAnSGB_202403_bt2.md5) | **Pending SHA256**; distributor MD5 `6618ecfbed7f2964b9185b0c6f090020` |

One MetaPhlAn index needs **both** archives, extracted into the same directory:
the marker `.tar` provides the `.pkl`, and `bowtie2_indexes/..._bt2.tar` provides
the `.bt2l` index. These are the URLs the MetaPhlAn database installer uses. All
four public URLs returned successful ranged downloads on 2026-11-20. The
neighboring deployment uses corrected extracted indexes in its project reference
folder; the public MD5 files do not verify that project copy. Capture a manifest
of the files actually used by the run.

MetaPhlAn's software version, its database release, and the workflow's
`metaphlan_version` CLI compatibility setting are different identifiers. FORM
locks them to MetaPhlAn 4.2.5, `mpa_vOct22_CHOCOPhlAnSGB_202403`, and
`metaphlan_v4`. The run refuses another MetaPhlAn index unless the explicit FORM
index check is disabled. Record all three when validating a run.

Use the two official distributor archives above for local runs and for the
database staged by `dnanexus_download`. Keep the `.pkl` and Bowtie2 shards from
that release together. The image-derived corrected index duplicates all
45,872 viral reference entries and causes StrainPhlAn's `sample2markers.py`
to fail. The index basename alone cannot distinguish these bundles, so verify
the distributor MD5s before extraction.

## Local run checks

1. Download both archives and check each distributor MD5 before extraction.
   Extract both archives into one directory that you choose. Pass that
   directory, not either archive, to `--metaphlan_db`.
2. Check for the nonempty `.pkl` and all six large-index shards. Set
   `METAPHLAN_DB` to the absolute path of the extracted directory:

   ```bash
   index=mpa_vOct22_CHOCOPhlAnSGB_202403
   (
     set -eu
     test -s "${METAPHLAN_DB:?Set METAPHLAN_DB to the database directory}/$index.pkl"
     for shard in 1 2 3 4 rev.1 rev.2; do
       test -s "$METAPHLAN_DB/$index.$shard.bt2l"
     done
   )
   ```

3. Leave `metaphlan_db_location` at its default, `host`. With that default,
   the run stops early if `--metaphlan_db` does not exist. It stages the
   directory as a task input, and Nextflow mounts staged inputs into the Docker
   container. If MetaPhlAn reports a missing database, inspect the shard
   names before downloading again. For the pinned CLI, include `--offline` in
   `--metaphlan_options` so MetaPhlAn does not check for database updates.
4. Expect one MetaPhlAn task per sample. It writes the profile and the SAM and
   compresses the SAM itself. A merge task then builds the cohort table. The
   pinned bioBakery workflow has no separate MetaPhlAn species-count task.

## Expected outputs

Paths are relative to `--outdir`. `<index>` is the database release above.

| Output | Path |
| --- | --- |
| Per-sample taxonomic profile | `metaphlan/<index>/<sample>_<index>_profile.tsv` |
| Per-sample marker hits (`--mapout`) | `metaphlan/<index>/<sample>_<index>_bowtie2.tsv` |
| Per-sample uncompressed alignment | `metaphlan/<index>/<sample>_<index>.sam` |
| Per-sample compressed alignment | `metaphlan/bzip/<sample>_<index>.sam.bz2` |
| Cohort abundance table | `metaphlan/merged_metaphlan_profiles.tsv` |

The uncompressed SAM is also published. It is much larger than the
`.sam.bz2` copy.

For a two-sample check, use two distinct real read sets. Require both
profiles, both readable compressed alignments, and both sample IDs in the
cohort outputs. Record the image digest, database release and checksums. A
MetaPhlAn profile alone does not establish that a sample has enough marker
coverage for a StrainPhlAn tree.

## Sources

- [MetaPhlAn source and database installation](https://github.com/biobakery/MetaPhlAn).
- [Container environment recipe snapshot](https://github.com/Hugemiler/biobakery-containers/blob/a8d779ba245722b9806bc9431391b1c59141f279/packages/metaphlan/4.2.5/nodb/environment.yaml).
- [Measured image evidence](../reference/software-inventory.json).
