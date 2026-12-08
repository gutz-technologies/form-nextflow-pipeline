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

Each DNAnexus job requests one instance type. For HUMAnN, the sample name selects a type
from the ordered list, so retries and changes in submission order preserve the
thread count in the task command. Keep the same overlay when resuming an older
run. Changing the selection rule or type list can cause completed tasks to run
again. Other steps rotate types by task index and advance on a Nextflow retry. A platform spot
restart keeps the same type and `task.attempt`. The tools take their thread
limits from `task.cpus`.

## Termination and resume

Running `dx terminate` on a single Nextflow subjob terminates the whole job
tree, including the Nextflow head job. The terminated run leaves no
`cache.tar` to use for resume.

The same happens when DNAnexus fails the tree: a spot subjob that is
interrupted `maxRestarts` times (default and maximum 9) fails with
`SpotInstanceInterruption`, and the whole tree fails with `JobTreeFailure`.
The generated head script uploads `cache.tar` only in its exit trap, which
never runs when the platform kills the head.

To keep a resume point, patch the applet after `dx build --nextflow` so the
head tries to upload a checkpoint `cache.tar` every 15 minutes while
`preserve_cache` is on:

```bash
dx build --nextflow . --destination project-xxxx:/applets/form
dx get project-xxxx:/applets/form -o form-applet
python dnanexus/patch_cache_checkpoint.py form-applet    # --interval SECONDS: minimum 30, default 900
dx build form-applet --destination project-xxxx:/applets/form-ckpt
```

Patch a fresh `dx get` of the unpatched applet. The script refuses an applet
that carries an older or different checkpoint patch. Set the checkpoint period
with `--interval` when preparing the applet.

Each checkpoint copies `.nextflow` with `dnanexus/cache_snapshot.py`. The copy is
published only when it matches the source, file for file and by SHA-256,
before and after copying. It must also hold the session's LevelDB (`CURRENT`
and the manifest it names), its `index.*` file and a `history` entry. Otherwise
that checkpoint is skipped. A skipped or failed checkpoint leaves the previous
one in place. The head needs `python3`.

Resume already picks the newest `cache.tar` in the session folder. The patch
also makes it skip a `cache.tar` left open by an upload that a kill cut off.
After a kill, resume can rerun tasks completed since the last published checkpoint.
The recovery window can exceed one interval when the cache keeps changing or an upload fails.
Published outputs under `--outdir` are kept either way. Each successful upload
adds an archive to the session folder. Include those archives in the project’s
cleanup once the results are verified and the session can be retired.

Tested in Dev (2026-12-04) with the earlier plain-copy version of the patch and
an 8-task toy pipeline. A patched run terminated after 4 tasks resumed with only
the 4 missing tasks. An unpatched run terminated after 2 tasks failed to resume
(`Cannot find any .../cache.tar`). The verified-copy version has only offline
tests (`tests/check_cache_snapshot.py`, `tests/check_cache_snapshot.sh`); it has
not been run on DNAnexus yet.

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

The shim changes the task hash of every KneadData, MetaPhlAn and HUMAnN task,
even with `store_dir` off: the `eval` commands are part of Nextflow's task
hash. A run started with an app built before the shim cannot `-resume` those
tasks with an app built after it. Finish such a run on its original app.

See DNAnexus's [Nextflow build and run guide](https://documentation.dnanexus.com/user/running-apps-and-workflows/running-nextflow-pipelines)
for the platform's parameter-file input, source-folder requirements, and native
execution controls.
