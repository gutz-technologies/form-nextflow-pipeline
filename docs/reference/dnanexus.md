# DNAnexus interface

Use the `dnanexus_download` profile to configure worker resources, containers,
and reference downloads for DNAnexus. For local runs, see the
[README](https://github.com/gutz-technologies/form-nextflow-pipeline#quick-start-download-hg39t2t-and-run-kneaddata).

## Launch inputs

| Input | Meaning |
| --- | --- |
| `readsdir` | Folder containing the reads, such as `dx://project-id:/inputs/reads` |
| Run YAML | File supplied through the platform's built-in `nextflow_params_file` input |

FORM's root `nextflow_schema.json` exposes only `readsdir`. The YAML input is
provided by DNAnexus itself; it is not a duplicate pipeline parameter in the
schema. Tool switches, database selection, containers, and resource overrides
belong in the YAML or bundled defaults. The schema does not expose a samplesheet
input. DNAnexus may also present its own execution controls, such as cache/resume
and destination settings.

The [samplesheet builder](../stages/01-samplesheet.md) is the planned first FORM
module. It will turn the folder into explicit read assignments before bioBakery
starts. That handoff still requires the upstream workflow input interface.

## Packaging and reference access

Build the FORM source tree with its populated, pinned `biobakery/` dependency.
The applet must contain every imported workflow, included config, helper script,
and linked asset. A Git submodule declaration alone is not the dependency's
source payload. Each cached Docker image tar needs the `image_digest` file
property with the digest of the image it contains so DNAnexus can match it to
the requested image.

Database URIs and container-visible paths are different things. The profile
must stage the selected references on the workers and expose the paths expected
by each tool. In particular, MEDI currently reads its database directly from
`medi_db`; a project URI in the YAML alone does not implement that staging.

The program-selected KneadData host reference is
[hg39T2T / GCA_009914755.4, Bowtie2 bundle v0.2](kneaddata-host.md).
Point the run configuration at that verified index directory.

## Optional spot worker sizing

With `dnanexus_download`, supply
[`conf/dnanexus_spot.config`](https://github.com/gutz-technologies/form-nextflow-pipeline/blob/main/conf/dnanexus_spot.config)
through the app's `nextflow_soft_confs` input. When invoking Nextflow directly,
use `-c conf/dnanexus_spot.config`. Set job priority separately. Runs that omit
the overlay use the standard `dnanexus_download` resources.

| Step | Instance types | Task CPUs |
| --- | --- | --- |
| Read checks | `mem1_ssd1_v2_x4`, `mem2_ssd1_v2_x4`, `mem3_ssd1_v2_x4` | 2 |
| KneadData and MetaPhlAn | `mem3_ssd1_v2_x16`, `mem3_ssd2_v2_x16` | 16 |
| HUMAnN | `mem3_ssd3_x24` (i3en.6xlarge), `mem3_ssd2_v2_x32` | 24 on i3en, 32 on x32 |
| Every other process without its own `machineType` | `mem3_ssd1_v2_x16`, `mem3_ssd2_v2_x16` (instead of bioBakery's `mem3_ssd2_v3_x16`) | from `conf/base.config` |

Each DNAnexus job requests one instance type. The overlay rotates types by
task index and advances to the next type on a Nextflow retry. A platform spot
restart keeps the same type and `task.attempt`. The tools take their thread
limits from `task.cpus`.

## Termination and resume

Running `dx terminate` on a single Nextflow subjob terminates the whole job
tree, including the Nextflow head job. The terminated run leaves no
`cache.tar` to use for resume.

## Output store (storeDir)

A lost DNAnexus cache, or a terminated run, means a relaunch redoes every
sample. To keep finished samples across runs, set `store_dir` in the run YAML
or on the command line:

```yaml
store_dir: dx://project-xxxx:/form_store/cohort_a
```

[`conf/storedir.config`](https://github.com/gutz-technologies/form-nextflow-pipeline/blob/main/conf/storedir.config)
then gives KneadData, MetaPhlAn and HUMAnN a Nextflow
[`storeDir`](https://docs.seqera.io/nextflow/reference/process#storedir), one
folder per sample:

| Step | Store folder |
| --- | --- |
| KneadData | `<store_dir>/kneaddata/<sample>/` |
| MetaPhlAn | `<store_dir>/metaphlan/<metaphlan_index>/<sample>/` |
| HUMAnN | `<store_dir>/humann/<humann_version>/<sample>/` |

A later run skips a sample's task when its outputs are already in that folder
(the log shows `[skipping] Stored process`) and passes the stored files on to the
merge steps, MEDI and the reports. It needs no `-resume` and no cache. The option
works the same way outside DNAnexus with a local or shared path. It is off by
default (`store_dir: null`).

!!! warning "Presence of files is the only check"
    Nextflow skips a stored task when its output files exist. It does not compare
    the reads, parameters, container or database that made them. Use one store per
    cohort and settings, and keep sample IDs stable. A changed read file with the
    same sample ID is not rerun. To redo a sample, delete its store folder.

Each task's outputs are kept twice: in the store and, as before, under the
output directory. That includes MetaPhlAn's uncompressed SAM file next to its
`.sam.bz2`. Plan project storage for both copies.

bioBakery's KneadData, MetaPhlAn and HUMAnN processes each report their tool
version through an `eval` output, and `storeDir` cannot be used with those.
FORM therefore runs copies of those modules without the `eval` outputs
(`shim/`, checked against the submodule by `tests/check_biobakery_shim.sh`).
A small task per tool and run reports the same versions instead (on DNAnexus a
`mem1_ssd1_v2_x2` subjob each, with no reference download). They appear in
`pipeline_info/software_versions.tsv` as before, also for runs where every
sample came from the store.

See DNAnexus's [Nextflow build and run guide](https://documentation.dnanexus.com/user/running-apps-and-workflows/running-nextflow-pipelines)
for the platform's parameter-file input, source-folder requirements, and native
execution controls.
