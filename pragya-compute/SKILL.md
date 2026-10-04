---
name: pragya-compute
description: Run compute on the Param Pragya PBS Pro cluster — login-node pre-flight, qsub templates for interactive and batch jobs, per-user queue caps, GPU packing and CUDA_VISIBLE_DEVICES, tmux for long jobs, conda/venv activation, and offline package installs behind the proxy. Use whenever the task involves running a training script, sweep, pytest, ablation, or any other compute, or whenever the user mentions qsub, qstat, PBS, tmux, a node, a GPU, a walltime, or "launch the run" — even if they do not name the cluster.
allowed-tools: [Read, Bash, Write, Edit, Glob, Grep]
---

# Running compute on Param Pragya

Only one node type exists: **A100 80GB (amdepyc)**. No V100, no A100 40GB, no
`centos=` selector. Project `neural-operator.spons`, queue `standard`.

## Step 0 — the non-negotiable check

Before any `python`, `python3`, `pytest`, `jupyter`, `torchrun`, `accelerate`,
or training-script command:

```bash
hostname
echo $PBS_JOBID
```

If `hostname` contains `login`, **stop**. Do not run the command. Get a compute
node first, or `ssh` into an existing allocation listed by `qstat -u $USER`.
Proceed only when the hostname has no `login` **and** `$PBS_JOBID` is non-empty.

Allowed on a login node: file edits, `git`, `qsub`/`qstat`/`qdel`, `ssh`, and
read-only shell. Forbidden: anything consuming CPU or GPU, including conda
environment solves and large pip installs.

## Step 1 — check what is already allocated, and the caps

```bash
qstat -u $USER                                # existing jobs first
qstat -Qf standard | grep -iE "max_run|max_queued|resources_max|max_run_res"
```

| Limit | Value |
| --- | --- |
| Max running jobs per user | 10 |
| Max queued jobs per user | 20 |
| Max walltime per job | 96:00:00 (queue `standard`, read live 2026-09-24) |
| Max GPUs per job | 8 |
| CPUs per GPU | 16 — request `ncpus = 16 × ngpus` |

`qsub` fails immediately when a cap is exceeded — the job is **not** queued.
Always read the `qsub` output rather than assuming submission succeeded.

**The CPU-to-GPU ratio is enforced.** Since about 2026-10, `qsub` rejects any
request whose `ncpus` is not 16 times its `ngpus`, with `qsub: Please maintain
cpu/gpu ratio as 16` and exit status 32. So 1 GPU takes `ncpus=16`, 2 GPUs take
`ncpus=32`, and 8 GPUs take `ncpus=128`. This was first seen on 2026-10-04, when
the standby request `ncpus=8:ngpus=2` was rejected. Older scripts and documents
that request `ncpus=1`, `ncpus=4` or `ncpus=8` with GPUs no longer submit, so
correct the `select` line before reusing one.

## Check the project budget and per-user usage

The Budgets service lives on the internal host `wlm01`. Login shells export an
external HTTP proxy, which makes `amgr` fail with `Tunnel connection failed:
404 Not Found`. Disable proxy variables for each `amgr` command; do not remove
the proxy exports from the shell profile.

```bash
amgr_direct() {
  env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
      -u ALL_PROXY -u all_proxy amgr "$@"
}

amgr_direct login
amgr_direct checkbalance project --name neural-operator.spons
```

`checkbalance` returns the remaining allocation in `pragyaCost` units. To see
who has consumed the shared project allocation, use the project ledger (not
`report user`, which is a separate personal Budgets account):

```bash
amgr_direct report project --name neural-operator.spons --user-wise
```

Interpret each row as: `total_debits_reconciled` = finalized actual cost;
`total_debits_authorized` = budget held but not yet finalized; `total_used` =
their sum. The project-wide current spend is `total_credits - net_balance`,
which should equal the sum of all users' `total_used` values.

If an interactive allocation already exists, `ssh` into it instead of
submitting a new job:

```bash
qstat -f <JOB_ID> | grep exec_host    # get the node name
ssh amilan033                          # reuses the same allocation
```

## Step 2 — choose the submission shape

**Prefer non-interactive** for anything running longer than a few minutes or
that must survive a shell disconnect. Use interactive for short debugging,
sanity checks, and REPL-style work.

**Verifying code during implementation does not get a new job.** While a unit
is `IN_PROGRESS`, it runs in the standby allocation — see "Standby allocation
for implementation" below. Everything else is submitted here as usual.

**Interactive** (ssh into the node from other terminals is supported):

```bash
qsub -I -lselect=1:ncpus=128:ngpus=8 -lwalltime=00:10:00 \
     -P neural-operator.spons -q standard -m bea
```

**Batch script** (no ssh into the node — read the `.o<jobid>` / `.e<jobid>` logs):

```bash
#!/bin/bash
#PBS -N my_job
#PBS -l select=1:ncpus=128:ngpus=8
#PBS -l walltime=04:00:00
#PBS -P neural-operator.spons
#PBS -q standard
#PBS -m bea
#PBS -o /home/scai/phd/aiz228171/job.out
#PBS -e /home/scai/phd/aiz228171/job.err

cd $PBS_O_WORKDIR
# Call the env's interpreter directly — see "Batch-script traps" below for why
# "conda activate" does not work in a batch script.
PY=$HOME/GraphWNO/bin/python
$PY my_script.py
```

### Batch-script traps

Four things that make a batch script die instantly. Each one is worth a check
before `qsub`, because each costs a full submission round trip.

1. **`ngpus=0` is rejected.** `qsub` fails immediately with `Please request at
   least one GPU using "ngpus=<value>"`, even for pure-CPU work such as an
   offline `pip install`. Request `ncpus=16:ngpus=1` and leave the GPU idle.

2. **`conda` does not exist in a batch shell.** There is no conda init in
   `~/.bashrc` and no `conda.sh` anywhere under `$HOME`; conda comes from the
   `anaconda/2025.06` module. Do not try to fix this with `module load` — call
   the environment's own interpreter instead (`$HOME/GraphWNO/bin/python`,
   `$HOME/GraphWNO/bin/pip`). This works without any activation and is what every
   working PBS script in the ESDM repo already does.

3. **`source ~/.bashrc` dies under `set -u`.** `/etc/bashrc` reads the unset
   `BASHRCSOURCED`, so a script with `set -euo pipefail` aborts on the sourcing
   line. Given trap 2 there is rarely a reason to source it at all; if you must,
   wrap it in `set +u` / `set -u`.

4. **A no-match `grep` kills the job under `set -e`.** An informational line like
   `pip list | grep torch` exits 1 when nothing matches, which `set -e` treats as
   failure. Append `|| true` to every grep whose output is only for the log.

Also note PBS **requeues** a failed job when `Rerunable = True`. A job you
believe is dead can restart on another node and clobber the log its replacement
is writing, which looks like corrupted output. Confirm with
`qstat -f <jobid> | grep job_state` before assuming a job is gone, and `qdel` it
if it came back.

```bash
qsub my_job.sh          # returns e.g. 910889.pbshpc
qstat -u $USER          # Q=queued, R=running, E=exiting
tail -f my_job.o910889  # stdout
```

Request only the GPUs and walltime the task needs.

## Research-workflow handoff

When `research-workflow` requests submission, accept only an approved run manifest. The
handoff must contain:

- `unit_id`, lifecycle state, and allowed transition;
- exact `repository_profile_path`, `repository_profile_sha256`,
  `compatibility_manifest_path`, and `compatibility_manifest_sha256`;
- canonical manifest path and hash;
- approved PBS script path and hash;
- recorded commit, working directory, command, configuration, resources, and expected
  artefact paths;
- run-record registration target, durable-receipt directory, and terminal-marker path;
- the experiment directory and the unit's `task.json` path.

Do not require a review gate. Gates are the researcher's to invoke, and most units have
none; the helper reads `task.json` to see whether a gate that *was* invoked came back
blocked and is still unresolved.

Reject missing, unresolved, ambiguous, or unapproved inputs. Apply this skill's existing
hostname, PBS, queue, environment, and submission rules. The registration helper
generates the unique submission token, performs bookkeeping and `qsub`, and may not run
training on the login node.

Return exact submission facts:

```
unit_id             <unchanged input value>
submission_token    <helper-generated unique token>
submission_status   SUBMITTED | SUBMISSION_FAILED
qsub_exit_status    <integer>
qsub_stdout         <exact captured stdout>
qsub_stderr         <exact captured stderr>
job_id              <validated PBS job ID, absent on failure>
receipt_path         <canonical durable receipt path>
terminal_marker     <expected success/failure marker path>
resume_command      <exact read-only resume command, only after success>
```

Never synthesize a job ID. Preserve the durable receipt even when `qsub` fails. Return
facts only: do not change workflow task state, select the next experiment, or interpret
results. A missing terminal marker remains `UNKNOWN` to the caller.

## Step 3 — pack, do not serialize

GPUs are plentiful; queue slots are not. Pack up to 8 independent runs into one
8-GPU job — one process per GPU via `CUDA_VISIBLE_DEVICES`, each with its own log
directory — instead of submitting 8 jobs. Stage submissions as slots free when
the plan needs more than fits. Never self-limit to one GPU or serialize
independent experiment arms that the plan allows to run in parallel.

**Sub-node hazard.** PBS usually does **not** set `CUDA_VISIBLE_DEVICES` for
jobs that request fewer than 8 GPUs (proven 2026-07-12, job 35247), so two
co-scheduled jobs both land on device 0 and OOM-collide. On some nodes it HAS
arrived pre-set as a GPU UUID (amilan006, 2026-08-19, job 49324) — never assume
either way: respect a pre-set value, pick a device yourself when it is absent. Any script requesting 1–7 GPUs must pick its device by most-free
memory with a headroom gate rather than trusting device 0. The research-workflow
submission helper emits this pick automatically into its generated PBS scripts
(since 2026-08-18), and a cell that declares `resources.min_free_gpu_mib` in its
launch manifest also gets the bounded headroom gate — wait up to 15 minutes for
that much free memory, then fail loudly. Hand-written scripts must still do
both themselves.

**Research-workflow interaction — currently an open question.** A
research-workflow launch-manifest cell records exactly one command and becomes
exactly one PBS job, so packing several arms into one job under that workflow
needs a reviewed adapter script as the cell's command, and no such adapter
exists yet. The question is recorded beside the run-record schema in
`research-workflow/references/schemas.md` and is to be decided at the first
submission pilot.

**Dead-node hazard.** Some nodes advertise as free but refuse ssh. Check
reachability before relying on an allocation; `qalter` can repin a queued job
without breaking an `afterok` dependency.

## Step 4 — activate the environment on the compute node

```bash
conda activate ~/GraphWNO              # default: py3.11, torch 2.0.1, PyG 2.4.0
source ~/GraphWNO_cu118/bin/activate   # pinned venv (NOT conda): py3.10, torch 2.1.0+cu118
```

`conda activate` only works in an interactive shell where the `anaconda/2025.06`
module has been loaded. **In a batch script it is not available at all** — use
`$HOME/GraphWNO/bin/python` instead, per trap 2 above.

Keep one environment active for the whole session. If a Python command fails on
a missing package, verify activation before diagnosing anything else. Never
create or reinstall `BGCN_torch` — that env belongs to the retired machine.

## Step 5 — long jobs go in tmux

Anything expected to run more than a few minutes goes in a named tmux session so
it survives agent restarts. A plain background process dies with the session.
This runs **inside the interactive allocation on the compute node** — never on
the login shell, because the command inside the session is Python.

```bash
tmux new-session -d -s <job_name> \
  "conda run -p ~/GraphWNO python <script.py> <args> 2>&1 | tee logs/tmux_<job_name>.out; exec bash"
```

Monitor with the job's own log file or `tmux capture-pane -pt <job_name>`.

## Standby allocation for implementation

The researcher spends most of the time planning and reviewing, when no GPU is
needed, and implements in short bursts of a few hours. During those bursts an
agent's verification run must not wait in the queue, or implementation stalls.
So one interactive job, `diag_standby` (32 CPUs, 2 GPUs, one node), is held
**only while some research-workflow unit is in state `IN_PROGRESS`** — the
implementation stage — and released as soon as none is.

**Who may use it.** Only an agent verifying its own code during implementation:
a unit is `IN_PROGRESS` and the agent is checking that the change it just made
runs and behaves. It is not for training runs, sweeps, scout diagnoses, or
anything done while planning or reviewing — those go through a normal `qsub`
(Step 2).

**Everything is automatic.** `~/skills/pragya-compute/scripts/diag_standby_watch.sh`
reads every unit root named in `research-workflow/references/profiles/*.json`
and, on each run, does at most one of these:

| Situation | Action |
| --- | --- |
| Two `diag_standby` jobs running | `qdel` the one with less time left |
| No unit `IN_PROGRESS`, a job exists | `qdel` it — release the GPUs |
| A unit `IN_PROGRESS`, no job exists | Submit one (`qsub -I` inside a login-node tmux session) |
| A unit `IN_PROGRESS`, running job has ≤ 2 h of its 24 h left | Submit the next one; the first row then removes the old one |

It runs hourly from the crontab on `login01` and logs every action, plus a
daily status and a warning for any unit `IN_PROGRESS` without an update for over
24 hours, to `~/logs/diag_standby_watch.log`. It uses only `jq`, `qstat`,
`qsub`, `qdel` and `tmux`, so it is allowed on the login node.

**Run it by hand at both edges of implementation**, so the GPUs arrive and leave
without waiting for the next hourly run:

```bash
~/skills/pragya-compute/scripts/diag_standby_watch.sh   # right after a unit enters IN_PROGRESS
~/skills/pragya-compute/scripts/diag_standby_watch.sh   # right after it leaves IN_PROGRESS
```

Never submit or `qdel` a `diag_standby` job by hand; change the unit state and
run the script.

**Use it.** Before a verification run, find the job:

```bash
qstat -u $USER                                        # find the diag_standby job
qstat -f <JOB_ID> | grep -E "job_state|exec_host"     # must be R; gives the node
ssh <node>                                             # e.g. amilan033
hostname                                               # must not contain login
```

Run each verification in its own named tmux session on that node (Step 5). Two
GPUs is fewer than eight, so the sub-node hazard in Step 3 applies: the other
GPUs on the node belong to other jobs. Respect a pre-set `CUDA_VISIBLE_DEVICES`;
otherwise pick the GPU with the most free memory
(`nvidia-smi --query-gpu=index,memory.free --format=csv`). Other agents may be
verifying on the same two GPUs, so check free memory before starting.

If no `diag_standby` job is in state `R` although a unit is `IN_PROGRESS`, run
the script and read the last lines of the log; do not fall back to a fresh
`qsub -I`.

A `qdel` — a release or a renewal — kills everything still running on that job's
node. Keep verification runs short, and while two `diag_standby` jobs exist,
start new runs on the one with the most walltime left.

## Installing packages — login node only

**Compute nodes are not air-gapped.** The proxy at `10.10.78.61:3128` is
reachable from them — verified 2026-08-06 on amilan003, amilan005 and amilan006
(PBS job 44328). Any older "only login nodes reach the proxy" wording is wrong,
and architecting around that non-existent constraint wastes effort.

Install from the login node anyway. The reason is discipline, not connectivity:
a staged install happens once, is reproducible, and cannot race with another job
writing the same shared `$HOME`. Export the proxy first:

```bash
proxies() {
  p="http://10.10.78.61:3128"
  export HTTP_PROXY="$p" http_proxy="$p"
  export HTTPS_PROXY="$p" https_proxy="$p"
  export FTP_PROXY="$p" ftp_proxy="$p"
  export ALL_PROXY="$p" all_proxy="$p"
  export NO_PROXY="localhost,127.0.0.1,::1"
  export no_proxy="$NO_PROXY"
}
proxies
```

Then stage wheels on the login node and install them offline inside the job:

```bash
pip download --only-binary=:all: <pkg> -d ~/wheelhouse       # login node
pip install --no-index --find-links ~/wheelhouse <pkg>       # compute job
```

`--only-binary=:all:` keeps the login-node step a pure download: without it pip
may build an sdist there, which is exactly the CPU work the login-node rule
forbids.

Remember `conda` does not exist in a batch shell (trap 2 above), so the compute
side is `$HOME/GraphWNO/bin/python -m pip install ...`, not `pip` after an
activation.

npm follows the same shape. Its packages are pure downloads, so a single
login-node command is enough — use `--ignore-scripts` so no postinstall step
compiles anything there:

```bash
npm install -g --ignore-scripts <pkg>                        # login node
```

Global npm packages are **not** on `require()`'s search path. Any script using
them needs:

```bash
export NODE_PATH=$HOME/.local/opt/node-v22.23.1-linux-x64/lib/node_modules
```

and only **top-level** packages resolve that way — a library that exists solely
as a nested dependency of another package must be installed in its own right.

Note that `NO_PROXY` must be set: without it, requests to `127.0.0.1` are sent to
the proxy and come back as HTML errors, which makes local servers look dead.

## Reference

Full PBS-Pro workflow, node types, and node-selection guide: `~/AGENTS.md`
sections 1–7. Read it if a case here is not covered.
