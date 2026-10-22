---
name: pragya-compute
description: Run compute on the Param Pragya PBS Pro cluster — login-node pre-flight, per-user caps, choosing the queue and job size from the free GPUs, qsub templates, batch-script traps, GPU packing and CUDA_VISIBLE_DEVICES, the debug queue and the standby allocation for implementation checks and urgent short work, tmux, and package installs behind the proxy. Use for any training run, sweep, pytest or other compute; whenever qsub, qstat, PBS, tmux, a node, a GPU, a walltime or "launch the run" is mentioned; and together with the pptx, docx, xlsx and pdf skills.
allowed-tools: [Read, Bash, Write, Edit, Glob, Grep]
---

# Running compute on Param Pragya

Every node is an A100 80GB (amdepyc) node with 8 GPUs. The project is
`neural-operator.spons`. GPU jobs go to `standard`, `standard_ext` or `high`;
Step 1 chooses the queue and the job size from the live state, never by habit.
The dated evidence behind each rule is in `references/evidence.md`.

This skill supplies execution mechanics, not scientific authorization. For a research
unit, `research-workflow` owns its state, approved cells and provenance; read
`references/rw_handoff.md` before submission. A generic `qsub` example below applies to
standalone checks and utilities, not to a research cell. Never cancel, replace or retry
a research cell without the researcher's authorization, and never reuse its log folder
for a replacement. Queue-selection advice below does not override that boundary.

## Step 0 — the login-node check

The hard rule in `~/.claude/CLAUDE.md` applies. Before any compute command, run
`hostname` and `echo $PBS_JOBID`. Proceed only when the hostname has no `login`
and the job ID is non-empty. Otherwise, use an existing allocation:

```bash
qstat -u $USER                          # existing jobs
qstat -f <JOB_ID> | grep exec_host      # the node of an interactive job
ssh <node>                              # e.g. amilan033; reuses the allocation
```

## Step 1 — read the caps and the free GPUs before every GPU submission

**Never copy the queue of an older script or an earlier job.** The aim of every
submission is that the job starts as soon as possible at the lowest charge. The
free GPUs of each pool change from hour to hour, so a queue that suited an
earlier job may be full now. Before every submission outside `debug`, choose
the queue again by the decision at the end of this step, and pass it at
submission (`qsub -q <queue>`), so that a committed script need not change.

**`standard_ext` is the most likely queue to have free GPUs.** `standard` and
`high` share one pool of 242 GPUs, which most users fill, while `standard_ext`
has its own pool of 162 at the same 1× charge. On 2026-10-08 and on 2026-10-16
jobs waited in `standard` on that shared pool while `standard_ext` had free GPUs,
and the same jobs submitted to `standard_ext` started within a minute
(`references/evidence.md`). Look at `standard_ext` first, but still read the
live free GPUs: this is an observation, not a guarantee.

```bash
bash ~/skills/pragya-compute/scripts/free_gpus.sh   # read-only; allowed on the login node
```

The script prints every `max_run_res` quota (server-wide and per queue), the
free GPUs of each pool, this user's running and queued jobs per queue, and
every online node with its free GPUs and CPUs.

| Limit (read 2026-10-08) | Value |
| --- | --- |
| Running jobs per user | 10 per queue |
| Queued jobs per user | 20 per queue |
| Walltime per job | 96:00:00 in `standard`, `standard_ext` and `high` |
| GPUs per job | 8 (one node) |
| CPUs per GPU | Not enforced on 2026-10-08; enforced as 16:1 on 2026-10-04 |

`qsub` rejects a job that exceeds a cap at once, and the job is not queued.
Always read the `qsub` output.

**The CPU-to-GPU ratio can be switched on again by the admins.** Before a large
submission with fewer than 16 CPUs per GPU, submit one held probe (`qsub -h`)
with the same `select` and queue, read the output, and `qdel` it. An
interactive probe needs a terminal: `timeout 25 script -qc "qsub -I ..."
/dev/null` prints the job ID or the rejection, and the timeout deletes the job.

**The pools (read 2026-10-08):**

| Pool | Queues | GPU limit | Charge (`cost_factor`) |
| --- | --- | --- | --- |
| `std_high_gpu_quota` (server-wide, `qstat -Bf`) | `standard` and `high` together | 242 | `standard` 1, `high` 2.5 |
| `max_run_res.ngpus` of the queue | `standard_ext` alone | 162 | 1 |
| `max_run_res.ngpus` of the queue | `high_ext` alone | 162 | 2.5 — disabled on 2026-10-08 |
| none | `debug` | none | 0; walltime at most 30 minutes |

PBS does not print how much of `std_high_gpu_quota` is in use, so the sum over
`standard` and `high` is only an estimate. The exact reason a job waits is its
comment, `qstat -f <job> | grep comment`:

| Comment | What is missing | What helps |
| --- | --- | --- |
| `would exceed overall limit on resource std_high_gpu_quota` | room in the `standard`+`high` pool | another pool (`standard_ext`), or smaller jobs |
| `Insufficient amount of resource: ngpus` | one node with that many free GPUs | smaller jobs |
| `Insufficient amount of resource: ncpus` | free CPUs on a node with the GPUs | fewer CPUs per GPU, after a probe |

**The decision, in order:**

1. Read every quota, server-wide and per queue. A quota can block a queue that
   looks empty.
2. Check `high_ext`. If it shows `enabled = True` and `started = True`, it is a
   further 2.5× pool, used together with `high`.
3. Fill the 1× queues (`standard_ext`, `standard`) first, the one with more free
   GPUs first. Use a 2.5× queue only for the GPUs that the 1× queues cannot hold
   now. Example: `high` 13 free, `standard_ext` 8, `standard` 6, 20 needed →
   8 in `standard_ext`, 6 in `standard`, 6 in `high`. GPUs placed in `standard`
   reduce what `high` can take, because the two share one quota.
4. In each queue, choose the GPUs per job so that each job fits on a node that
   has that many free GPUs now. If the largest free block is 2 GPUs, submit
   2-GPU jobs. Example: `free_gpus.sh` reports 7 free GPUs in `standard_ext`,
   but its node list shows them as 2 + 2 + 2 + 1 on four nodes, and 6 GPUs are
   needed → three 2-GPU jobs, which start at once. One 6-GPU job would wait
   with the comment `Insufficient amount of resource: ngpus`, because no single
   node has 6 free GPUs, although the pool total is enough.
5. When a queue reaches 10 running jobs, send the next jobs to the next queue
   (`qmove <queue> <job>` keeps the job ID).
6. Read every job's comment one scheduler cycle after submission. Subject to the
   authorization boundary above, a job that
   waits while another pool has room is deleted and submitted again to that
   pool, or submitted smaller. Do not rely on `qmove` for a job that waits on
   `std_high_gpu_quota`: a job moved from `standard` to `standard_ext` kept that
   comment, while the same job submitted afresh to `standard_ext` started at once.
7. Check again every job that has been queued for more than 10 minutes. A long
   wait often means that points 1–4 were not followed: the job was sent to the
   wrong queue, or it asks for more GPUs per job than any node has free. Run
   `free_gpus.sh` again and apply points 1–4 to the current free GPUs. The wait
   is correct only when no queue and no smaller job size could start the job
   now, so that the comment reports a real shortage of GPUs. Otherwise, within the
   authorization boundary above, delete
   the job and submit it again with the correct queue and the correct GPUs per
   job, as in point 6.

## Step 2 — submit

Use a batch job for anything longer than a few minutes or anything that must
survive a disconnect. Use an interactive job for short debugging. Implementation
checks and urgent short work follow Step 4 instead.

**Interactive** (other terminals can `ssh` into the node):

```bash
qsub -I -lselect=1:ncpus=128:ngpus=8 -lwalltime=00:10:00 \
     -P neural-operator.spons -q standard_ext -m bea
```

**Batch** (no `ssh` into the node; read the `.o<jobid>` and `.e<jobid>` logs):

```bash
#!/bin/bash
#PBS -N my_job
#PBS -l select=1:ncpus=128:ngpus=8
#PBS -l walltime=04:00:00
#PBS -P neural-operator.spons
#PBS -q standard_ext   # chosen by Step 1; standard_ext is the most likely to have free GPUs
#PBS -m bea
#PBS -o /home/scai/phd/aiz228171/job.out
#PBS -e /home/scai/phd/aiz228171/job.err

hostname
printf 'PBS_JOBID=%s\n' "${PBS_JOBID:-}"
if [[ "$(hostname)" == *login* || -z "${PBS_JOBID:-}" ]]; then
    echo "An active PBS compute allocation is required." >&2
    exit 1
fi
cd "$PBS_O_WORKDIR"
PY=$HOME/GraphWNO/bin/python      # trap 2: no conda in a batch shell
$PY my_script.py
```

```bash
qsub my_job.sh          # returns e.g. 910889.pbshpc
qstat -u $USER          # Q=queued, R=running, E=exiting
```

Request only the GPUs and the walltime that the task needs.

### Batch-script traps

Each trap kills the job at once and costs a full submission round trip.

1. **`ngpus=0` is rejected**, even for CPU-only work. Request
   `ncpus=16:ngpus=1` and leave the GPU idle.
2. **`conda` does not exist in a batch shell.** Do not use `conda activate` or
   `module load`; call the environment's own interpreter by path
   (`$HOME/GraphWNO/bin/python`, `$HOME/GraphWNO/bin/pip`).
3. **`source ~/.bashrc` fails under `set -u`**, because `/etc/bashrc` reads the
   unset `BASHRCSOURCED`. If sourcing is needed, wrap it in `set +u` / `set -u`.
4. **A `grep` with no match fails the job under `set -e`.** Append `|| true` to
   every `grep` whose output is only for the log.

PBS **requeues** a failed job when `Rerunable = True`. A job that seems dead can
restart on another node and overwrite the log of its replacement. Check
`qstat -f <jobid> | grep job_state` before assuming a job is gone, and `qdel`
it if it came back.

## Step 3 — pack, do not serialize

Running slots are few (10 per user per queue), so pack independent runs into
one job: one process per GPU through `CUDA_VISIBLE_DEVICES`, each with its own
log directory. Choose the pack size by Step 1, as large as the free GPUs on one
node allow now. Stage the submissions when the plan needs more than fits. Never
limit yourself to one GPU, and never serialize arms that the plan allows to run
in parallel.

**Sub-node hazard.** For a job with 1–7 GPUs, PBS usually does not set
`CUDA_VISIBLE_DEVICES`, so two such jobs on one node both use device 0 and run
out of memory. On some nodes the variable arrives pre-set as a GPU UUID.
Respect a pre-set value; when it is absent, pick the GPU with the most free
memory and apply a headroom check. Every PBS script is hand-written, so the
script must do both itself; `units/turb3d-fully-developed/run_matrix_cell.pbs`
of the pipe project shows a pick with a wait for free memory.

**Dead-node hazard.** Some nodes appear free but refuse `ssh`. Check that the
node is reachable before relying on an allocation. `qalter` can repin a queued
job without breaking an `afterok` dependency.

Packing under research-workflow is allowed: each packed cell keeps its own log
folder and its own entry in `task.json.runs`. A research-workflow cell script
runs from a frozen copy of its commit and is submitted by `freeze_and_submit.sh`
of research-workflow; the template and the rules are in `references/rw_handoff.md`.

## Step 4 — where an implementation check or urgent short work runs

Two places avoid the queue wait:

- **`debug` queue.** It is free (`cost_factor = 0`), runs on the training nodes,
  and accepts batch and interactive jobs. The walltime is at most `00:30:00`; a
  longer request is rejected (exit 188), and a job past its walltime is killed.
  It is for checking code under development, not for training, sweeps or
  scout work. It is also the queue of the research-workflow harvest job, which
  waits on the cell jobs with `-W depend=afterany:...` and reads only text files
  (`research-workflow/references/roles/harvester.md`).
- **`diag_standby`.** It is one interactive job (32 CPUs, 2 GPUs), held
  automatically while some research-workflow unit is `IN_PROGRESS`. It serves
  any urgent short interactive work: implementation checks, plotting a finished
  checkpoint, or a quick diagnostic (ruling 2026-10-09). It is not for training
  runs or sweeps.

| Situation | Run it in |
| --- | --- |
| The check fits in 30 minutes | `debug` |
| The `debug` job is not running after 5 minutes, or `debug` rejects it | `qdel` it; use the standby |
| The check needs more than 30 minutes, or a long tmux session | the standby |
| No standby is running, or both standby GPUs have less free memory than the check needs | `debug`, split into pieces of 30 minutes or less |
| Neither is available | keep the `debug` job queued, recheck both every few minutes, and take whichever frees first |
| Neither has worked for more than 10 minutes since the first attempt | `qdel` the `debug` job; submit a normal job sized by Step 1, with walltime = the check's need plus a margin; record the job ID with the check |

A `debug` job (ask for at most 2 GPUs):

```bash
qsub -N <check name> -P neural-operator.spons -q debug \
     -l select=1:ncpus=16:ngpus=1 -l walltime=00:30:00 \
     -o <log>.out -e <log>.err <check script>
qstat -f <JOB_ID> | grep -E "job_state|comment"   # after 5 minutes: R, or fall back
```

**Using the standby.** Find the `diag_standby` job with `qstat -u $USER`, check
that `qstat -f <JOB_ID>` shows `job_state = R`, and `ssh` to its `exec_host`.
Run each check in its own named tmux session (Step 5). The sub-node hazard of
Step 3 applies, and other agents may share the same two GPUs, so check free
memory first (`nvidia-smi --query-gpu=index,memory.free --format=csv`).

- A `qdel` of a standby job, for release or renewal, kills everything on it.
  Keep runs short and check the remaining walltime first. While two standby
  jobs exist, use the one with more walltime left.
- **Never submit or `qdel` a `diag_standby` job by hand.** Change the unit state,
  then run `~/skills/pragya-compute/scripts/diag_standby_watch.sh` right after a
  unit enters or leaves `IN_PROGRESS`. Cron also runs it every hour.
- If no standby is in state `R` while a unit is `IN_PROGRESS`, run the script
  and read the end of `~/logs/diag_standby_watch.log`. The watcher's rules are
  in `references/standby_watcher.md`.

## Step 5 — environment and tmux

The environments are listed in `~/.claude/CLAUDE.md`. In an interactive shell,
`conda activate` works after the `anaconda/2025.06` module is loaded; in a batch
script, use trap 2. Never create or reinstall `BGCN_torch`.

Interactive compute longer than a few minutes runs in a named tmux session **on the
compute node**, so that it survives agent restarts. PBS batch jobs already survive
disconnects. The explicitly requested session launcher follows `open-claude-session`;
its idle agent session is not a compute job.

```bash
tmux new-session -d -s <job_name> \
  "conda run -p ~/GraphWNO python <script.py> <args> 2>&1 | tee logs/tmux_<job_name>.out; exec bash"
tmux capture-pane -pt <job_name>       # or read the job's own log
```

## Installing packages

Installs are allowed on login and compute nodes; both reach the proxy. `$HOME`
is shared, so never install into an environment that a queued or running job is using.

```bash
proxies() {
  p="http://10.10.78.61:3128"
  export HTTP_PROXY="$p" http_proxy="$p"
  export HTTPS_PROXY="$p" https_proxy="$p"
  export FTP_PROXY="$p" ftp_proxy="$p"
  export ALL_PROXY="$p" all_proxy="$p"
  export NO_PROXY="localhost,127.0.0.1,::1"   # without it, local servers look dead
  export no_proxy="$NO_PROXY"
}
proxies
$HOME/GraphWNO/bin/python -m pip install <pkg>
npm install -g <pkg>
export NODE_PATH=$HOME/.local/opt/node-v22.23.1-linux-x64/lib/node_modules
```

Global npm packages resolve through `require()` only with `NODE_PATH` set, and
only top-level packages resolve. A library that exists only as a nested
dependency must be installed in its own right.

## Reference files — read only when needed

| File | Read it when |
| --- | --- |
| `references/office_docs.md` | using the pptx, docx, xlsx or pdf skills |
| `references/budget.md` | checking the project budget or per-user spend (`amgr`) |
| `references/rw_handoff.md` | research-workflow submits a run: the frozen-copy PBS template, `freeze_and_submit.sh`, and the harvest job |
| `references/standby_watcher.md` | the standby job is missing or behaves unexpectedly |
| `references/evidence.md` | a rule here seems wrong and its dated evidence is needed |
