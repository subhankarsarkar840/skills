# Research-workflow handoff

When `research-workflow` reaches Stage D, the agent submits each cell job through
`~/skills/research-workflow/scripts/freeze_and_submit.sh`, never by a direct `qsub`. The
job runs the trainer from a **frozen copy**: a read-only git worktree of the unit's
`implementation_commit`. Code edited or committed while the job waits in the queue
therefore cannot reach it. Several arms may be packed into one job; each packed cell is
still one entry of `task.json.runs`, and the entries share the job ID and the copy.

Do not require a review gate. Gates are the researcher's to invoke. Read `task.json`
only to see whether a gate that *was* invoked came back `BLOCKED` and is still `OPEN`.

## 1. What comes from the copy, and what does not

| Item | Where the job takes it from |
| --- | --- |
| The trainer and every imported module | The copy, `$CODE_COPY` |
| The data, the caches (`data/`, `processed_data/`) | The original repository, through literal absolute paths. The copy also links its `data/` and `processed_data/` to the originals, so a default path that the PBS script forgot still reaches the original folder. |
| `log.txt`, checkpoints, plots, the three provenance files, the PBS `.out` and `.err` | The cell's `logs/<cell>/` folder of the original repository |
| The Python environment | `$HOME/GraphWNO`, shared and not frozen: do not install packages while jobs wait |

The copy is read-only, so a run that tries to write into it fails at once instead of
losing its output when the copy is removed.

## 2. The frozen-copy PBS template

`freeze_and_submit.sh` passes `CODE_COPY` and `FROZEN_COMMIT` through `qsub -v`, and it
creates every cell's `logs/<cell>` folder before `qsub` (PBS opens the `#PBS -o` and
`#PBS -e` paths before the script starts; a missing folder held job `98538.pragya` after
21 failed start attempts).

Write every path into the original repository as a **literal absolute path**, one per
line, so that `freeze_and_submit.sh` can check that it exists before `qsub`. Such a path
may name only untracked content (data, caches, logs). A literal path to tracked content
of the live repository, such as a trainer file or the unit folder, is refused, because
code must come from the copy.

```bash
#!/bin/bash
#PBS -N <unit>_<cell>
#PBS -P neural-operator.spons
#PBS -q <queue chosen by Step 1>
#PBS -l select=1:ncpus=16:ngpus=1
#PBS -l walltime=<HH:MM:SS>
#PBS -o <absolute path of the unit>/logs/<cell>/<cell>.pbs.out
#PBS -e <absolute path of the unit>/logs/<cell>/<cell>.pbs.err

# Refuse compute outside an active PBS compute allocation.
hostname
printf 'PBS_JOBID=%s\n' "${PBS_JOBID:-}"
if [[ "$(hostname)" == *login* || -z "${PBS_JOBID:-}" ]]; then
    echo "An active PBS compute allocation is required." >&2
    exit 1
fi

log_folder=<absolute path of the unit>/logs/<cell>
data_directory=<absolute path into the original data/>
cache_root=<absolute path of the original processed_data/>
python_executable=/home/scai/phd/aiz228171/GraphWNO/bin/python   # trap 2: no conda in a batch shell

# The frozen copy of the code, passed by freeze_and_submit.sh through qsub -v.
if [[ -z "${CODE_COPY:-}" || -z "${FROZEN_COMMIT:-}" ]]; then
    echo "Submit this script through freeze_and_submit.sh." >&2
    exit 1
fi
cd "$CODE_COPY"
if [[ "$(git rev-parse HEAD)" != "$FROZEN_COMMIT" ]]; then
    echo "The copy $CODE_COPY does not hold $FROZEN_COMMIT." >&2
    exit 1
fi

# The provenance of this run: host, job, commit and any uncommitted change.
{
    echo "cell=<cell> job=$PBS_JOBID host=$(hostname) started=$(date -Is)"
    echo "commit=$(git rev-parse HEAD)"
    echo "code_copy=$CODE_COPY"
    echo "arguments=<the trainer arguments of this cell>"
} > "$log_folder/submission_provenance.txt"
git diff -- <source folder> > "$log_folder/executed_working_tree.diff" || true

cd "$CODE_COPY/<trainer folder, relative to the repository root>"
"$python_executable" <trainer>.py <arguments> \
    --data-directory "$data_directory" --cache-root "$cache_root" \
    --log-folder "$log_folder"
training_exit=$?
# The trainer may exit 0 although the run failed, so the terminal status also
# carries run_status.json when the trainer writes one.
echo "training_exit=$training_exit finished=$(date -Is)" | tee "$log_folder/terminal_status.txt"
cat "$log_folder/run_status.json" >> "$log_folder/terminal_status.txt" 2>/dev/null || true
exit "$training_exit"
```

Pass every data and cache argument that the trainer has, not only these two. For example,
the fully developed trainer of the pipe project also reads `--journal` (a file under
`data/`) and `--wall-geometry-cache-directory` (a folder under `processed_data/`). The
pipe trainers name their dataset cache folder inside `--cache-root` by a contract hash;
run one cache preflight job before the cells when the unit changed the code that builds
the cache (Stage D of research-workflow).

A packed job repeats the provenance block and the training command once per cell, each
with its own `log_folder` and its own GPU (Step 3 of `SKILL.md`); a cell variable such as `$CELL` may complete a literal path, as in
`log_folder=<absolute path of the unit>/logs/$CELL`.

## 3. Submit, record, and submit the harvest

```bash
~/skills/research-workflow/scripts/freeze_and_submit.sh \
    --task-json <absolute task.json path> --pbs <PBS script> \
    --cell <cell> [--cell <cell> ...] [--variables CELL=<cell>,EPOCHS=300] \
    [-- -N <unit>_<cell>]
```

The script prints every refusal and submits nothing when one applies. When it submits, it
appends one entry per cell to `task.json.runs`, with `cell_id`, `job_id`, `log_folder`,
`submitted_at`, `implementation_commit` and `code_copy`. Never synthesize a job ID; a
failed `qsub` is reported with its exact output, gets no entry, and leaves no new copy.

When every cell has a job ID, submit the repository's harvest job to the `debug` queue
with `-W depend=afterany:<job1>:<job2>:...` on every cell job. The exact command is in
`research-workflow/references/roles/harvester.md`. The harvest job removes the copies
whose runs have ended. Then set the unit to `RUNNING`.

Return facts only: do not select the next experiment or interpret results.
