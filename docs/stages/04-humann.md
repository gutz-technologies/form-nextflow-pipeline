# 4. HUMAnN

HUMAnN profiles gene families and pathways from cleaned reads using MetaPhlAn's
taxonomic profile. KO regrouping supplies the proposed Gut-Brain Module stage.
Its retained **nucleotide-unaligned** reads supply FORM's default MEDI branch.

**State:** imported through bioBakery; the optional read-export interface is
being updated upstream.

## Select cohort tables per run

Choose a merge mode in the run YAML.

| Mode | Settings | Merged tables |
| --- | --- | --- |
| Full (default) | `run_humann_merge: true` | bioBakery joins every table, raw and `_relab` |
| Off | `run_humann_merge: false` | Per-sample outputs only |
| Selected | `run_humann_merge: false` and `form_humann_merge_tables` | only the listed tables |

```yaml
run_humann_merge: false
form_humann_merge_tables: [kos, ecs]
run_vis: false
run_stats: false
```

In selected mode, bioBakery's HUMAnN tasks run unchanged. FORM then
joins the listed tables from their per-sample outputs
(`subworkflows/humann_select_merge.nf`). The join is bioBakery's own
`humann_join` step, run once per database, and it publishes to the same
`humann/<version>/merged/` folder. The selected tables feed BIOM conversion and the KO table can feed GBM.
`bioms_skip` still applies to BIOM conversion.

When you supply `form_humann_merge_tables`, FORM checks these conditions before launching tasks.

- Set `run_humann_merge: false` and `run_functional_profiling: true` to run only the selected join.
- Supply a nonempty YAML list of unique labels. A command-line
  `--form_humann_merge_tables` is a string, so set the list in a `-params-file`.
- Choose `genefamilies`, `pathabundance`, or an active regroup's
  `output_label`, such as `kos` or `ecs`.
- Use the full join for `_relab` tables. bioBakery saves these per sample but
  does not expose them as a public output channel for selective joining.
- Disable `run_vis` and `run_stats`. The reports consume the upstream full join.
- Include `kos` if `run_gbm` is on.

A run can switch modes on `-resume`. Per-sample HUMAnN tasks are reused if
the regroup mappings, inputs, resources and checkout path stay the same.
`tests/check_humann_merge_selection.sh` checks this. Use a new output folder
when switching modes so merged tables from an earlier run are not left behind.

## Software and major dependencies

| Component | Installed version | Role |
| --- | --- | --- |
| HUMAnN | **4.0.0a2** | Python distribution installed over the Conda package |
| HUMAnN source | `9cb1a8253e11a0a8ed8f58f85f53e04a690e40a6` | Pinned experimental checkout in the candidate image recipe |
| Python | 3.12.16 | Runtime |
| Bowtie2 | 2.5.5 | Nucleotide search |
| DIAMOND | 2.2.8 | Translated protein search |
| MetaPhlAn inside this image | 4.0.6 | HUMAnN dependency; separate from the profiling image's 4.2.5 |
| GLPK | 4.57 | Pathway optimization support |
| NumPy / pandas | 2.5.4 / 3.1.0 | Numerical operations and tables |
| SciPy / Biopython | 1.18.1 / 1.88 | Scientific computing and sequence handling |

Inspected image:
`public.ecr.aws/j5i5h1i5/humann:4.0.0-experimental-nodb-dnanexus-r1`.
The image tag says `4.0.0`, and Conda metadata still records `4.0.0a1`;
Python distribution metadata records the replacement as `4.0.0a2`. The
[software inventory](../reference/software-inventory.json) preserves both.

## Databases and sources

| Reference | Selected portable source | SHA256 |
| --- | --- | --- |
| Deployed bundle | `chocophlan-v4-201901.tar`, a repack of the Klepac-Ceraj lab database image layer | `bd438ecbe0d5f34c2d36427babb0267504e598cea9458fe6148cb1f74e0df8e4` — `humann-bundle` |
| ChocoPhlAn nucleotide database | [v4-alpha archive](https://huttenhower.sph.harvard.edu/humann_data/chocophlan/chocophlan.v4_alpha.tar.gz) from the pinned Hugemiler/HUMAnN downloader | `adb42abe5b9c36b14f8b6c8cba9ec37f2de80eb27c7121c9af14823845ba08c1` — `humann-chocophlan` |
| UniRef90 annotated DIAMOND database | [v4-alpha EC-filtered archive](https://huttenhower.sph.harvard.edu/humann_data/uniprot/uniref_ec_filtered/uniref90_annotated_v4_alpha_ec_filtered.tar.gz) | `901037d7e0cf0a1dbbda2ad70df5ce2e7decbd7d2f8740681be43131451355f2` — `humann-uniref90` |
| Utility mappings | [v4-alpha full-mapping archive](https://huttenhower.sph.harvard.edu/humann_data/full_mapping_v4_alpha.tar.gz) | `39ec086ee209366a8c5012c22fb82248de648f34a08becddd7f33bedc26efb11` — `humann-mappings` |

See the full [HUMAnN database catalog](../reference/databases.md#humann).
The portable README route selects the three archives listed by the pinned
HUMAnN downloader. All three URLs supported ranged downloads on 2026-11-20.
The upstream server does not publish checksum sidecars, so the archive values
above are our own hashes of the archives downloaded on 2026-11-30.

On that date every file in the deployed bundle was compared with the three
archives and matched: 30,094 ChocoPhlAn files, the UniRef90 DIAMOND database,
and all 20 mapping files, including the EC, KO and Pfam tables. The KO regroup
and GBMs use `map_ko_uniref90.txt.gz`
(`88f952aef788cd44e9e75212265782739e078720159dd230e1578cd839c4426f`). The bundle
also carries `full_mapping/map_ko-expanded_uniref90.txt.gz`, which is not in the
published archive and is not read by bioBakery or FORM. Member lists are linked
from the [database catalog](../reference/databases.md#humann).

## MEDI handoff

The required reads are the Bowtie2 nucleotide-search leftovers, before the
translated search. They are not the final reads left after all HUMAnN searches.
Retain the temporary read artifact and expose it as a declared workflow output.
The default MEDI mode requires the nucleotide search and must not remove its
temporary output before the consumer can stage it.

## Sources

- [Pinned HUMAnN source](https://github.com/biobakery/humann/tree/9cb1a8253e11a0a8ed8f58f85f53e04a690e40a6).
- [Pinned database downloader](https://github.com/biobakery/humann/blob/9cb1a8253e11a0a8ed8f58f85f53e04a690e40a6/humann/tools/humann_databases.py).
- [Measured image and recipe evidence](../reference/software-inventory.json).
