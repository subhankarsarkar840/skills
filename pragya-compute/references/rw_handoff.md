# Research-workflow handoff

When `research-workflow` reaches Stage D, the agent submits each cell by a direct
`qsub` of a hand-written PBS script. There is no submission helper and no launch
manifest. Several arms may be packed into one job; each packed cell is still one entry
of `task.json.runs`, and the entries share the job ID.

Do not require a review gate. Gates are the researcher's to invoke. Read `task.json`
only to see whether a gate that *was* invoked came back `BLOCKED` and is still `OPEN`.

## 1. Create every output folder before `qsub`

PBS opens the `#PBS -o` and `#PBS -e` paths outside the script, before the script
starts, so the script cannot create that folder. A missing folder holds the job: job
`98538.pragya` was held after 21 failed start attempts for this reason. Just before each
`qsub`, run:

```bash
mkdir -p <unit>/logs/<cell>
```

The script itself creates any further folder that it writes to.

## 2. The per-cell provenance block

Every PBS script that trains a cell writes three files into `logs/<cell>/`, with
exactly these names and no suffix. The block below is modelled on
`units/turb3d-fully-developed/run_matrix_cell.pbs` (lines 103–121) of the pipe project.

```bash
#!/bin/bash
#PBS -N <unit>_<cell>
#PBS -P neural-operator.spons
#PBS -q <queue chosen by Step 1>
#PBS -l select=1:ncpus=16:ngpus=1
#PBS -l walltime=<HH:MM:SS>
#PBS -o <repository>/<unit>/logs/<cell>/<cell>.pbs.out
#PBS -e <repository>/<unit>/logs/<cell>/<cell>.pbs.err

repository=<absolute repository root>
log_folder=<absolute path of logs/<cell>>
python_executable=/home/scai/phd/aiz228171/GraphWNO/bin/python   # trap 2: no conda in a batch shell

# The provenance of this run: host, job, commit and any uncommitted change.
cd "$repository"
{
    echo "cell=<cell> job=$PBS_JOBID host=$(hostname) started=$(date -Is)"
    echo "commit=$(git rev-parse HEAD)"
    echo "arguments=<the trainer arguments of this cell>"
} > "$log_folder/submission_provenance.txt"
git diff -- <source folder> > "$log_folder/executed_working_tree.diff" || true

cd <trainer folder>
"$python_executable" <trainer>.py <arguments> --log-folder "$log_folder"
training_exit=$?
# The trainer may exit 0 although the run failed, so the terminal status also
# carries run_status.json when the trainer writes one.
echo "training_exit=$training_exit finished=$(date -Is)" | tee "$log_folder/terminal_status.txt"
cat "$log_folder/run_status.json" >> "$log_folder/terminal_status.txt" 2>/dev/null || true
exit "$training_exit"
```

A packed job repeats the provenance block and the training command once per cell, each
with its own `log_folder` and its own GPU (Step 3 of `SKILL.md`).

## 3. Record each job and submit the harvest

After each `qsub`, add one entry to `task.json.runs`: `cell_id`, `job_id`, `log_folder`
(repository-relative), `submitted_at`, and `implementation_commit` (the unit's
`implementation_commit` at submission). Never synthesize a job ID; a failed `qsub` is
reported with its exact output and gets no entry.

When every cell has a job ID, submit the repository's harvest job to the `debug` queue
with `-W depend=afterany:<job1>:<job2>:...` on every cell job. The exact command is in
`research-workflow/references/roles/harvester.md`. Then set the unit to `RUNNING`.

Return facts only: do not select the next experiment or interpret results.
