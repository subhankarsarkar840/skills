---
name: pragya-compute
description: Run compute on the Param Pragya PBS Pro cluster — login-node pre-flight, qsub templates for interactive and batch jobs, per-user queue caps, choosing the queue (standard, standard_ext, high) and the job size from the free GPUs per quota and per node, where implementation checks run (debug queue first, standby allocation as fallback, a short normal job after 10 minutes of neither), the standby allocation for any urgent short interactive work such as plotting a finished checkpoint, GPU packing and CUDA_VISIBLE_DEVICES, tmux for long jobs, conda/venv activation, package installs behind the proxy, and the cluster-specific paths, missing tools and traps of the Anthropic pptx/docx/xlsx/pdf skills. Use whenever the task involves running a training script, sweep, pytest, ablation, or any other compute, or whenever the user mentions qsub, qstat, PBS, tmux, a node, a GPU, a walltime, or "launch the run" — even if they do not name the cluster — and together with any of those four document skills.
allowed-tools: [Read, Bash, Write, Edit, Glob, Grep]
---

# Running compute on Param Pragya

Only one node type exists: **A100 80GB (amdepyc)**. No V100, no A100 40GB, no
`centos=` selector. Project `neural-operator.spons`. The queues this project can
use for GPU jobs are `standard`, `standard_ext` and `high`; which one to use, and
in what job size, is decided from the live state by Step 1b, never by habit.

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

Allowed on a login node: file edits, `mkdir`, `git`, `qsub`/`qstat`/`qdel`,
`ssh`, read-only shell, and package installs (conda solves, pip installs).
Forbidden: anything else consuming CPU or GPU.

## Step 1 — check what is already allocated, and the caps

```bash
qstat -u $USER                                # existing jobs first
qstat -Qf standard | grep -iE "max_run|max_queued|resources_max|max_run_res"
qstat -Bf | grep max_run_res                  # server-wide quotas, e.g. std_high_gpu_quota
bash ~/skills/pragya-compute/scripts/free_gpus.sh   # all of it per queue and per node (Step 1b)
```

| Limit | Value |
| --- | --- |
| Max running jobs per user | 10 **per queue** — `standard` and `standard_ext` each allow 10 (read live 2026-10-08) |
| Max queued jobs per user | 20 per queue |
| Max walltime per job | 96:00:00 (`standard`, `standard_ext`, `high`; read live 2026-10-08) |
| Max GPUs per job | 8 (one node) |
| CPUs per GPU | **not enforced** in `standard`, `standard_ext` or `high`, batch or interactive (tested 2026-10-08); it was enforced on 2026-10-04 — see below |

`qsub` fails immediately when a cap is exceeded — the job is **not** queued.
Always read the `qsub` output rather than assuming submission succeeded.

**The CPU-to-GPU ratio was enforced once and is not enforced now; it can come
back, so test before relying on it.** On 2026-10-04 `qsub` rejected the
interactive standby request `ncpus=8:ngpus=2` with `qsub: Please maintain
cpu/gpu ratio as 16` and exit status 32. On 2026-10-08 (23:40 IST) it was
checked three ways, and no queue enforced it:

- **Held batch probes** (`qsub -h`) of `ncpus=4:ngpus=1`, `8:1`, `8:2` and
  `16:1` were accepted in `high`, `standard` and `standard_ext`, all twelve, and
  `qstat -f` showed the `select` unchanged — no hook raised the CPUs.
- **An interactive probe** in `high`, `ncpus=4:ngpus=1`, was accepted and
  queued (its comment named only `std_high_gpu_quota`).
- **Other users' running jobs**, submitted that day, below 16:1: about 36 batch
  and 7 interactive in `standard`, about 30 batch and 5 interactive in
  `standard_ext`, as low as 4 CPUs per GPU. Every running job in `high` was at
  exactly 16:1, so `high` has no running proof, only the accepted probes.

So the rule is not "sometimes": on 2026-10-08 it was off in all three queues,
for both kinds of job. It was on four days earlier, so the admins switch it.
Before a large submission with fewer than 16 CPUs per GPU, submit one held
throwaway job with the same `select` and queue, read the `qsub` output, and
`qdel` it. An interactive probe needs a terminal: `timeout 25 script -qc "qsub
-I ..." /dev/null` gets the job id or the rejection, and the timeout deletes the
job. Fewer CPUs help only when the scheduler's comment names `ncpus` as the
missing resource.

## Step 1b — find the free GPUs, then size the jobs to fit them

**Do this before every submission of GPU jobs.** A job waits until three things
hold at once: its **quota pool** has room, its **queue** has a free running slot
for this user, and **one node** has as many free GPUs as the job asks for. A job
shaped without looking can wait all night while smaller jobs start at once. On
2026-10-07/08, four 8-GPU jobs and then eight 4-GPU jobs waited 21 hours in
`standard`, while the same 32 cells, resubmitted as 2-GPU jobs to `standard_ext`,
started within one minute.

```bash
bash ~/skills/pragya-compute/scripts/free_gpus.sh   # read-only; allowed on the login node
```

It prints, in this order: every `max_run_res` quota (server-wide from `qstat
-Bf`, and per queue); the free GPUs of each pool; this user's running and queued
jobs per queue against the caps; and every online node with free GPUs and CPUs.

**The pools, as read on 2026-10-08:**

| Pool | Queues | GPU limit | Charge (`cost_factor`) |
| --- | --- | --- | --- |
| `std_high_gpu_quota` (server-wide, `qstat -Bf`) | `standard` and `high` together | 242 | `standard` 1, `high` 2.5 |
| `max_run_res.ngpus` of the queue | `standard_ext` alone | 162 | 1 |
| `max_run_res.ngpus` of the queue | `high_ext` alone | 162 | 2.5 — **disabled** (`enabled = False`, `started = False`) |
| none | `debug` | none | 0, but walltime at most 30 min |

`std_high_gpu_quota` is a **server** limit, so `qstat -Qf standard` does not
show it, and PBS does not print how much of it is in use. The sum of the GPUs in
use in `standard` and `high` is only an estimate: it read 246 against 242 while
2-GPU jobs still started. The exact answer for a waiting job is its comment,
`qstat -f <job> | grep comment`:

| Comment | What is missing | What helps |
| --- | --- | --- |
| `would exceed overall limit on resource std_high_gpu_quota` | room in the `standard`+`high` pool | another pool (`standard_ext`), or smaller jobs |
| `Insufficient amount of resource: ngpus` | one node with that many free GPUs | smaller jobs (fewer GPUs each) |
| `Insufficient amount of resource: ncpus` | free CPUs on a node with the GPUs | fewer CPUs per GPU (test first, Step 1) |

**The decision, in order:**

1. **Check every quota first.** Read all `max_run_res` lines, server-wide and per
   queue, from the script. A quota can block a queue that looks empty.
2. **Check `high_ext` every time.** If it shows `enabled = True` and `started =
   True`, it is a further 162-GPU pool (at 2.5× charge), placed with `high`
   in step 3.
3. **Fill the queues from the lowest cost to the highest.** Cost decides the
   order and free GPUs only break a tie: first the 1× queues (`standard_ext` and
   `standard`), the one with more free GPUs first; then the 2.5× queues (`high`,
   and `high_ext` if enabled). A 2.5× queue is used only for the GPUs that the
   1× queues cannot hold now, even when it has the most free GPUs. Example:
   `high` 13 free, `standard_ext` 8, `standard` 6, 20 GPUs needed → 8 in
   `standard_ext`, 6 in `standard`, and only the remaining 6 in `high`.
   `standard` and `high` share one quota, so GPUs placed in `standard` reduce
   what `high` can take.
4. **Size the jobs to the free GPUs per node, queue by queue.** Within each
   queue, read the free GPUs per node, and choose the job size (GPUs per job) so
   that each job fits on a node that has that many free GPUs now. If the largest
   free block on any node is 2 GPUs, submit 2-GPU jobs, not 4- or 8-GPU jobs.
5. **Respect the per-user caps of each queue.** 10 running and 20 queued per
   queue. When the jobs in one queue reach 10 running, the next ones wait for a
   slot there until a job ends — move them to the next queue instead
   (`qmove <queue> <job>` keeps the job ID and its arguments).
6. **Read every job's comment one scheduler cycle after submission.** A job
   that waits on `ngpus` or a quota while another pool has room is moved or
   resubmitted smaller, not left to wait.

A cell that waits pays its wait in lost epochs at the deadline. Smaller jobs
start sooner; but the per-user cap of 10 running jobs per queue limits how small
they can be — 32 single-GPU cells do not fit in two queues of 10.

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

**Verifying code during implementation goes to `debug` or the standby
allocation first.** A check of 30 minutes or less goes to the free `debug` queue
first; only when neither `debug` nor the standby has worked for more than 10
minutes does the check become a normal compute job with a short walltime. The
choice and its fallbacks are in "Where an implementation check runs" below.
Other urgent short interactive work, such as plotting a finished checkpoint
now, may also run on the standby node (see "Standby allocation" below).
Everything else is submitted here as usual.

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

Queue slots are scarce (10 running per user per queue), so pack several
independent runs into one job — one process per GPU via `CUDA_VISIBLE_DEVICES`,
each with its own log directory — instead of one job per run. **The pack size is
not fixed at 8.** Choose it by Step 1b: as large as the free GPUs on single nodes
allow right now, and no larger. When no node has 8 free GPUs, an 8-GPU pack
waits while 2- or 4-GPU packs of the same runs start at once. Stage submissions
as slots free when the plan needs more than fits. Never self-limit to one GPU or
serialize independent experiment arms that the plan allows to run in parallel.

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

## Standby allocation for implementation and urgent short work

The researcher spends most of the time planning and reviewing, when no GPU is
needed, and implements in short bursts of a few hours. During those bursts an
agent's verification run must not wait in the queue, or implementation stalls.
So one interactive job, `diag_standby` (32 CPUs, 2 GPUs, one node), is held
**only while some research-workflow unit is in state `IN_PROGRESS`** — the
implementation stage — and released as soon as none is.

**Who may use it.** Any short interactive work that is needed now and should
not wait in the queue. Checking code during implementation is the most common
case, but it is not the only one: plotting a finished checkpoint the researcher
wants to see now, or a quick diagnostic, belongs here too (researcher ruling,
2026-10-09). Use it whenever the work is urgent and short. It is not for
training runs, sweeps, or anything else that runs for many hours — those go
through a normal `qsub` (Step 2).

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
the script and read the last lines of the log. Meanwhile, run checks of 30
minutes or less in `debug` (below). A normal compute job is the last resort,
only after both have failed for more than 10 minutes (the table below).

A `qdel` — a release or a renewal — kills everything still running on that job's
node. Keep standby runs short, check the job's remaining walltime before a run
of more than a few minutes, and while two `diag_standby` jobs exist,
start new runs on the one with the most walltime left.

### Where an implementation check runs: `debug` first, standby as the fallback

The `debug` queue was probed on 2026-10-09 (jobs 104610 and 104613). It runs on
the same nodes as the training runs (A100-SXM4-80GB, AMD EPYC 7763, 1 TB RAM),
`~/GraphWNO` works there, and only the requested GPUs and CPUs are visible. It
costs nothing (`cost_factor = 0`), has no GPU quota or per-user cap listed, and
accepts both batch and interactive jobs; both probes started at once.
Its one hard limit: **walltime at most `00:30:00`**. A longer request is
rejected by `qsub` (`Job violates queue and/or server resource limits`, exit
188), and a job that runs past its walltime is killed.

| The check | Run it in |
| --- | --- |
| Fits in 30 minutes | **`debug`** |
| Fits in 30 minutes, but the `debug` job is not running after 5 minutes (about two scheduler cycles) | `qdel` it and run on the **standby** node |
| Fits in 30 minutes, `debug` is not usable (queue disabled or stopped, `qsub` rejects it) | the **standby** node |
| Longer than 30 minutes, or it needs a long tmux session for iterative debugging | the **standby** node |
| Standby GPUs too full for it: on both standby GPUs, free memory (`nvidia-smi --query-gpu=index,memory.free --format=csv`) is below the check's peak | **`debug`**, split into pieces of 30 minutes or less if it is longer |
| No `diag_standby` job is running | **`debug`**, split the same way |
| Neither works (standby full or absent, `debug` waiting more than 5 minutes) | keep the `debug` job queued and recheck both every few minutes; take whichever frees first |
| Neither has worked for **more than 10 minutes** (counted from the first attempt) | `qdel` the waiting `debug` job and submit the check as a **normal compute job**: queue and job size by Step 1b (cheapest queue with free GPUs first), GPUs and CPUs the check needs, walltime the check's need plus a margin — short, not the 14 h of a training run. Record the job ID with the check |

A `debug` job for a check:

```bash
qsub -N <check name> -P neural-operator.spons -q debug \
     -l select=1:ncpus=16:ngpus=1 -l walltime=00:30:00 \
     -o <log>.out -e <log>.err <check script>
qstat -f <JOB_ID> | grep -E "job_state|comment"   # after 5 minutes: R, or fall back
```

Interactive works too (`qsub -I ... -q debug ...`), for 30 minutes. Ask for the
GPUs the check needs (up to 2, like the standby) and set the walltime to the
check's need plus a margin, never above `00:30:00`. `debug` is for checking
code that is being written, not for training, sweeps or scout work.

## Office documents — the Anthropic `pptx`, `docx`, `xlsx` and `pdf` skills

Decks, Word documents, spreadsheets and PDFs are built with the Anthropic skills
`anthropic-skills:pptx`, `:docx`, `:xlsx` and `:pdf`. They are written for a
sandbox that has Poppler and a free `python`; Param Pragya has neither, so read
this section before following them. Everything they need that exists here is
already installed (verified 2026-08-06) — do not install anything to satisfy
their "install only if the import fails" lines; ask me first.

Running any of their commands — `python`, `node`, `soffice`, `markitdown`,
`pypdfium2` — is compute: do it in a PBS job or on the standby node, never on a
login node.

| Need | Where it is on Param Pragya |
| --- | --- |
| Python: `python-pptx`, `python-docx`, `openpyxl`, `pandas`, `markitdown`, `lxml`, `defusedxml`, `pypdf`, `pdfplumber`, `pymupdf`, `pypdfium2`, `reportlab`, `pytesseract` | `~/GraphWNO/bin/python` — call it by path wherever a skill says `python` |
| CLIs `markitdown`, `pdf2txt.py`, `pypdfium2` | `~/GraphWNO/bin/`, which is **not** on `PATH`; call them by path |
| `soffice` (LibreOffice 26.2), `pandoc`, `typst`, `tesseract` | `~/bin/`, already on `PATH` |
| npm: `pptxgenjs` 3.12.0, `docx`, `jszip`, `pdf-lib` | `export NODE_PATH=$HOME/.local/opt/node-v22.23.1-linux-x64/lib/node_modules` first, or every `require()` fails |

Poppler and its relatives are **not installed**. Replace them as follows:

| The skill says | Use instead |
| --- | --- |
| `pdftoppm -jpeg -r 150 out.pdf slide` | `~/GraphWNO/bin/pypdfium2 render out.pdf -o . --prefix slide- --scale 2` (`--scale` × 72 dpi; numbering is not zero-padded) |
| `pdftotext` | `~/GraphWNO/bin/pdf2txt.py in.pdf -o out.txt` |
| `pdfinfo`, `qpdf`, `pdftk`, `pdfimages`, `pdf2image` | `pypdf` or `pymupdf` in Python |
| `react-icons` + `sharp` for slide icons | Not installed; use a PNG or SVG asset |

Three traps:

- **Run `soffice.py` with a private `TMPDIR`.** The skills' `scripts/office/soffice.py`
  compiles a library into `tempfile.gettempdir()` and loads it into LibreOffice
  with `LD_PRELOAD`, reusing any file of that name it finds. `/tmp` is shared with
  other users, so another user's file there would run as you. Prefix every call:
  `mkdir -p ~/.cache/office-tmp && TMPDIR=~/.cache/office-tmp ~/GraphWNO/bin/python scripts/office/soffice.py ...`
- **Never upgrade `pptxgenjs` past 3.12.0.** Version 4.0.1 fails on this Node 22
  (`Error: Not supported` from `loadNodeDeps`, so `writeFile()` writes nothing;
  verified 2026-08-06, PBS job 44325).
- **Markdown to PDF:** `pandoc in.md --from markdown+tex_math_dollars --pdf-engine=typst -o out.pdf`
  is the lightest path; `xelatex` (TeX Live 2025) is the fallback.

Re-check the whole toolchain after any change to `~/GraphWNO` with
`qsub ~/scratch/doctools_setup/run_verify.sh`; it must print
`RESULT: ALL CHECKS PASSED`.

## Installing packages — allowed on login and compute nodes

Packages may be installed on a login node or on a compute node. Both reach the
proxy at `10.10.78.61:3128` (compute nodes verified 2026-08-06 on amilan003,
amilan005 and amilan006, PBS job 44328); any older "compute nodes are
air-gapped" wording is wrong. One caution: `$HOME` is shared, so never install
into an environment while another running job is using it. Export the proxy
first:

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

Then install with the environment's own interpreter, on either node type:

```bash
$HOME/GraphWNO/bin/python -m pip install <pkg>
```

Call the interpreter by path rather than `pip` after an activation, because
`conda` does not exist in a batch shell (trap 2 above). npm works the same way:

```bash
npm install -g <pkg>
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
