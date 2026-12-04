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
| HUMAnN | `mem3_ssd2_v2_x32`, `mem3_ssd1_v2_x16`, `mem3_ssd2_v2_x16` | 32 on x32, 16 on x16 |
| Every other process without its own `machineType` | `mem3_ssd1_v2_x16`, `mem3_ssd2_v2_x16` (instead of bioBakery's `mem3_ssd2_v3_x16`) | from `conf/base.config` |

Each DNAnexus job requests one instance type. The overlay rotates types by
task index and advances to the next type on a Nextflow retry. A platform spot
restart keeps the same type and `task.attempt`. The tools take their thread
limits from `task.cpus`.

## Termination and resume

Running `dx terminate` on a single Nextflow subjob terminates the whole job
tree, including the Nextflow head job. The terminated run leaves no
`cache.tar` to use for resume.

See DNAnexus's [Nextflow build and run guide](https://documentation.dnanexus.com/user/running-apps-and-workflows/running-nextflow-pipelines)
for the platform's parameter-file input, source-folder requirements, and native
execution controls.
