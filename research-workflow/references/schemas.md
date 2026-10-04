# Record schemas

Use UTF-8 JSON with two-space indentation, sorted only when a script does so
deterministically, and one trailing newline. Use ISO 8601 timestamps with a timezone.
Represent unknown values as `null`; never use an empty string as a hidden state.

Store repository-relative paths in `task.json` and Markdown records when the target is
inside the same repository. Launch manifests, run records, profiles, and installation
manifests use canonical absolute paths. Reject traversal before any mutation or
submission.

## `task.json`

Keep these top-level fields:

```json
{
  "schema_version": 2,
  "unit_id": "gm-p13-schedule-screen",
  "track_id": "gm",
  "phase_id": "phase1",
  "record_mode": "full",
  "state": "DRAFT",
  "origin": {
    "kind": "master_plan",
    "source_path": "plan_docs/plan_gm_finalize/plan_phase1_cross_arch_rev4_2026_07_27.md",
    "source_reference": "section 4"
  },
  "paths": {
    "plan": "experiments/gm/units/gm-p13-schedule-screen/PLAN.md",
    "ticket": "experiments/gm/units/gm-p13-schedule-screen/TICKET.md",
    "notes": "experiments/gm/units/gm-p13-schedule-screen/notes.md",
    "reviewer_guide": "experiments/gm/units/gm-p13-schedule-screen/REVIEWERS_GUIDE.md",
    "launch_manifest": "experiments/gm/units/gm-p13-schedule-screen/launch_manifest.json",
    "run_record": "experiments/gm/units/gm-p13-schedule-screen/run.json",
    "results": "experiments/gm/units/gm-p13-schedule-screen/RESULTS.md",
    "consolidated_results": "plan_docs/plan_gm_finalize/RESULTS_CONSOLIDATED.md",
    "decision": "experiments/gm/units/gm-p13-schedule-screen/DECISION.md"
  },
  "reviews": [],
  "harvest": {
    "status": "NOT_STARTED",
    "record_path": null
  },
  "verification": null,
  "approved_plan_hash": null,
  "implementation_base_commit": null,
  "implementation_commit": null,
  "owned_paths": [],
  "parent_unit_id": null,
  "next_action": "Obtain researcher-owned hypothesis fields.",
  "blocker": null,
  "blocked_from": null,
  "updated_at": "2026-08-16T00:00:00+05:30"
}
```

Required `state` values are `DRAFT`, `READY`, `IN_PROGRESS`, `RUN_READY`, `RUNNING`,
`HARVESTING`, `NEEDS_DECISION`, `DONE`, `BLOCKED`, `SUPERSEDED`, and `CANCELLED`.
`approved_plan_hash` uses `sha256:<64 lowercase hex characters>` and always hashes the
file named by `paths.plan`.

`record_mode` is `full` or `compact`. In compact mode `ticket`, `notes`, `decision`, and
`reviewer_guide` are `null` and `plan` names `EXPERIMENT.md`. `paths.plan` is the single
contract pointer in both modes.

`DRAFT.md` is Stage A scratch and is **not** a record: it never appears in `paths`, is
never hashed, and is deleted once materialization transfers its content. If a `DRAFT.md`
outlives approval, that is a leftover to remove, not a contract.

`origin` is provenance only — where the unit came from, for a reader reconstructing it
later. It never selects `record_mode`; the drafted plan's complexity and volume do, per
[lifecycle.md](lifecycle.md). `master_plan` above is one example value, not a mode
trigger and not a closed set. The mode is chosen while the unit is `DRAFT` and freezes at
approval, so `record_mode` never changes on an approved unit.

### The frozen contract bytes

`approved_plan_hash` is **not** a plain hash of the file named by `paths.plan`. It is the
digest printed by `scripts/contract_digest.sh`, and both the front door at approval and
the submission helper before `qsub` must obtain it from that script rather than computing
a hash by hand.

- If the contract contains no `<!-- contract:end -->` line, the whole file is frozen.
  Full mode's `PLAN.md` works this way, unchanged.
- If it contains exactly one such line, only the bytes **strictly above it** are frozen.
  Compact mode's `EXPERIMENT.md` must carry it, because that file's `## What changed`,
  `## Diff`, `## Handoff`, and `## Outcome` sections are written after approval by design.
  Hashing the whole file there would invalidate the approval hash the moment the unit was
  implemented, and no compact unit could ever submit.
- More than one marker, or a marker on the first line, stops the submission.

Everything above the marker is frozen at approval and never edited again. Everything below
it is the unit's working record.

**The mode and the marker must agree exactly, in both directions.** `record_mode` must be
literally `full` or `compact` — no other value, and not absent. A compact contract without
the marker is rejected, and so is a full contract that carries one: `contract_digest.sh`
honours a marker in whatever file it is given, so a stray marker in a `PLAN.md` would
silently freeze less than the researcher approved while the submission still passed.

### `verification`

The unit's own wrong-behavior check, run on a compute node. It is `null` until that check
has produced evidence, and submission requires it:

```json
{
  "status": "PASS",
  "command": "pytest GM/tests/test_incumbent_configuration_parity.py",
  "hostname": "amilan004",
  "pbs_job_id": "46685.pbshpc",
  "evidence_path": "experiments/gm/units/gm-p13-schedule-screen/logs/checks/parity.log"
}
```

All five keys are required and `status` must be `PASS`. `hostname` must look like a host
name and must not contain `login`; `pbs_job_id` must look like a PBS job ID. Both have
shapes, and accepting any non-empty string for them would let a check run anywhere satisfy
the compute-node requirement. `evidence_path` is repository-relative, free of `..` and `.`
segments, and **must name a file that exists** — a record pointing at a missing file is not
evidence. `RUN_READY` on its own never proves this check ran, which is why the submission
helper reads the record rather than trusting the state.

`verification` is `null` at the moment a unit becomes `RUN_READY`, and Stage C fills it in
afterwards. The state is the entry condition for running the check; the record is the entry
condition for submitting.

### `blocker` and `blocked_from`

`blocker` is the one-line reason the unit cannot advance, or `null`. Submission requires
it to be `null`.

`blocked_from` is the state the unit must return to when its blocker clears, and it is
set at the same moment `state` becomes `BLOCKED`. Without it a remedied unit has no route
back: `BLOCKED` matches no stage row, so routing would fall through to `status` forever
while submission still demands `RUN_READY`. It is `null` whenever `state` is not
`BLOCKED`.

`phase_id` selects the section of `consolidated_results` that this unit's block belongs
to. A unit without a phase uses `unassigned`.

`implementation_base_commit` is the commit the implementation started from.
`implementation_commit` is the commit that froze every declared execution path. The base
must be an ancestor of the implementation commit; that frozen range is what
`reviewers_guide_diff.sh` renders. A later record-only descendant commit may store
`implementation_commit` without changing those paths.

### `owned_paths` — the unit's lane

The repository-relative source and configuration files this unit may change. Declared at
the start of Stage B, alongside `implementation_base_commit`, and frozen at `RUN_READY`.
Same path rules as everywhere else: relative, no `..` or `.` segment, no control
characters. Submission requires a non-empty array.

A frozen commit range is not enough to say what a unit changed. Two units committing to
one branch in turn produce two failures the range cannot see:

- a foreign commit landing **inside** `implementation_base_commit..implementation_commit`
  is a valid ancestor range, so it passes every guard and its hunks are rendered as this
  unit's work in `REVIEWERS_GUIDE.md` §8;
- a foreign edit to a frozen execution path **after** the unit froze fails submission with
  `execution path differs from implementation_commit`, days later, naming no culprit.

Paths do not interleave the way commits do, so the lane is the stable identity.
`reviewers_guide_diff.sh --task-json` restricts the diff to it, and `check_lane.sh`
compares it against what the unit's commits actually touched.

### The `Unit:` commit trailer

Every commit that changes source carries one trailer line:

```text
Unit: gm-p13-schedule-screen
```

This is the **only** place the workflow reads a commit message; everywhere else a commit
is just a SHA. `lane_common.sh` uses it to attribute each commit in the range, which is
what lets `check_lane.sh` report *which* unit entered another's lane rather than only that
a file changed. A commit with no trailer is attributed to `(untagged)` and still reported
when it touches an owned path. `Unit: none` is the deliberate opt-out.

`assets/git-hooks/commit-msg` enforces the trailer for source commits and exempts
record-only commits. It is shipped inert — the installer wires no hooks — so symlink it
per repository if you want it:

```bash
ln -s <skill-root>/assets/git-hooks/commit-msg .git/hooks/commit-msg
```

### `reviews[]`

One entry, appended only when a gate is actually invoked:

```json
{
  "gate": "G2",
  "status": "PASS_WITH_FINDINGS",
  "record_path": "plan_docs/plan_gm_finalize/reviews/g2_gm_p13_2026_08_16.md",
  "invoked_at": "2026-08-16T10:00:00+05:30",
  "resolution_status": "OPEN",
  "resolved_at": null,
  "resolution_record_path": null
}
```

Every key above is required on every entry. `gate` is `G1`, `G2`, or `G3`. `status` is the
gate's verdict — `PASS`, `PASS_WITH_FINDINGS`, or `BLOCKED` — and is never edited
afterwards. `resolution_status` is `OPEN`, `REMEDIED`, or `ACCEPTED`.

`OPEN` requires `resolved_at` and `resolution_record_path` to both be `null`. Any other
resolution requires both to be present: a resolution that claims to be settled must say
when, and point at the evidence. The same gate may appear more than once when a re-gate
happens; entries stay in invocation order.

An empty array means no gate ever ran. There is no `NOT_RUN` status and no `required`
flag — the absence of an entry carries that meaning exactly.

`harvest` stores `NOT_STARTED`, `PROVISIONAL_WRITTEN`, or `BLOCKED` plus the record path.

Every task, record, and result path is repository-relative, contains no `..` segment, and
names a canonical record or source once non-null. The human-readable contract remains
authoritative for scope, protocol, source paths, and scientific criteria; `task.json` is
the compact state and pointer record.

## Approved launch manifest

Use the exact top-level fields below. The submission helper reads this manifest but
never derives or changes its scientific cells.

```json
{
  "schema_version": 3,
  "unit_id": "gm-p13-schedule-screen",
  "repository_root": "/home/scai/phd/aiz228171/scratch/ESDM",
  "repository_profile_path": "/home/scai/phd/aiz228171/skills/research-workflow/references/profiles/esdm.json",
  "experiment_directory": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen",
  "task_json_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/task.json",
  "approved_plan_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/PLAN.md",
  "approved_plan_hash": "sha256:...",
  "implementation_commit": "...",
  "run_record_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/run.json",
  "receipt_directory": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/receipts",
  "bookkeeping_paths": [
    "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/run.json",
    "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/receipts"
  ],
  "cells": [
    {
      "cell_id": "incumbent",
      "command": [
        "/home/scai/phd/aiz228171/GraphWNO/bin/python",
        "-m",
        "GM.train_gm",
        "--config",
        "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json"
      ],
      "configuration_path": "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json",
      "configuration_hash": "sha256:...",
      "working_directory": "/home/scai/phd/aiz228171/scratch/ESDM",
      "environment": {
        "OMP_NUM_THREADS": "4"
      },
      "modules": [],
      "resources": {
        "project": "neural-operator.spons",
        "queue": "standard",
        "select": "1:ncpus=16:ngpus=1",
        "walltime": "12:00:00"
      },
      "artifact_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/logs/incumbent/results.json",
      "terminal_marker_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/logs/incumbent/terminal.json",
      "execution_paths": [
        "/home/scai/phd/aiz228171/scratch/ESDM/GM/train_gm.py",
        "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json"
      ]
    }
  ]
}
```

Rules:

- The manifest carries no gate object. Whether an invoked gate still blocks is a property
  of `task.json`, which is where the helper reads it.
- Resolve `repository_profile_path` through the installed skill's
  `references/compatibility.json`; require the exact listed path and hash, matching
  repository root, and `submission_approval` equal to `approved`.
- Require `approved_plan_path` to be inside the repository and its SHA-256 to equal
  `approved_plan_hash` after removing the `sha256:` prefix.
- Bind `experiment_directory` to the unit with four checks, not one containment check —
  a manifest declaring the repository root would otherwise pass while writing anywhere:
  1. `experiment_directory` equals `dirname(approved_plan_path)`;
  2. `basename(experiment_directory)` equals `unit_id`;
  3. `experiment_directory` sits directly under the configured `unit_root` of the track
     named by `task.json.track_id`;
  4. `artifact_path`, `terminal_marker_path`, `run_record_path`, and `receipt_directory`
     resolve inside `<experiment_directory>/`, with artifact and marker inside
     `<experiment_directory>/logs/`.
- Require `task_json_path` to be exactly `<experiment_directory>/task.json`, so a task
  record parked somewhere convenient cannot stand in for the unit's own.
- Require `task.json` to be tracked, clean, `schema_version` 2, `state` `RUN_READY`, and
  bound to this manifest by `unit_id`, `paths.plan`, `paths.launch_manifest`,
  `implementation_commit`, and `approved_plan_hash`. Reject any `reviews[]` entry that is
  `BLOCKED` with `resolution_status` `OPEN`, and any entry whose shape is incomplete.
- Require `blocker` to be `null` and `verification` to be a complete `PASS` record.
  `RUN_READY` is a state, not evidence: it is reachable with an open blocker and with the
  wrong-behavior check never run, so both are checked explicitly.
- Require the launch manifest, approved contract, and `task.json` to be tracked, clean
  files disjoint from both bookkeeping paths. Require the run record and receipt directory
  to be disjoint and make them the only two bookkeeping paths.
- Require every `cell_id` to be unique and safe as a record key.
- Store `command` as an argument array. Never store a shell fragment or use `eval`. Reject
  a control character in any argument: the helper renders argv one line at a time, so an
  embedded newline would split one argument into two and run a command nobody wrote.
- Require every declared path to be canonical and absolute. Configuration, artifact,
  marker, working-directory, authority, bookkeeping, and execution paths must reject
  control characters and DEL, and must resolve inside the repository.
- Require `configuration_hash` to match the named source bytes.
- Restrict `environment` to names matching `^[A-Za-z_][A-Za-z0-9_]*$` with control-free
  string values, and `modules` to plain module names. These are the only setup the
  generated script can express, and both are emitted as quoted data rather than
  evaluated. There is deliberately no way to name a file to source, a pipeline, a loop,
  or any other program that would run before the recorded command.
- `resources` may carry one optional field, `min_free_gpu_mib` (positive integer):
  the per-cell GPU headroom requirement. A cell requesting 1–7 GPUs then refuses to
  start until every picked device has that much memory free, waiting up to 15 minutes
  and then failing loudly instead of starting a run that will die of CUDA OOM. The
  field is rejected for 0-GPU and full-node requests, where the generator would
  silently ignore it. Without the field, the script picks the most-free devices and
  starts immediately; a cell whose `environment` sets `CUDA_VISIBLE_DEVICES` skips
  the pick entirely.
- Require `working_directory` to be a canonical absolute directory inside the
  repository. The helper invokes `qsub` from that directory; the job runs command argv
  from the same directory.
- Require `resources.project` to be `neural-operator.spons` and `resources.queue` to be
  `standard` for these Pragya profiles.
- Format `resources.select` as `1:ncpus=<n>:ngpus=<n>` without a `select=` prefix. Param Pragya requires `ncpus` to be exactly 16 times `ngpus` (for example `1:ncpus=16:ngpus=1` or `1:ncpus=32:ngpus=2`), and `qsub` rejects any other ratio.
- Require at least one GPU and format `resources.walltime` as `HH:MM:SS`.
- Read queue limits from live PBS policy and `qsub`; do not encode them here.
- Treat `bookkeeping_paths` as the only allowed post-clean-check mutations before the
  PBS job verifies the recorded commit and clean execution paths.
- Require each execution path to exist in `implementation_commit`, remain byte-identical
  through the submission `HEAD`, and be free of tracked, staged, untracked, or ignored
  changes. Use literal Git pathspecs for every path supplied by a manifest.
- Generate the `#PBS` directives from `resources`, `unit_id`, `cell_id`, and
  `artifact_path`. Nothing parses a hand-written header, because no hand-written header
  reaches `qsub`.
- Immediately before submission, recheck `HEAD`, authority files, execution paths, and
  hashes; write the generated PBS script into the receipt directory under a no-clobber
  link and submit only that immutable file.

The three submission authorities are the launch manifest, the approved contract, and
`task.json`.

## `run.json`

The submission helper creates this file and owns every mutation. Never pre-create it:
the helper's identity check requires a `submission_head` that is not known until it
runs, so a hand-written copy can only fail. The shape below is documentation.
Store cells in an object keyed by `cell_id`, not an array, so a retry cannot create a
second scientific cell by accident.

```json
{
  "schema_version": 3,
  "unit_id": "gm-p13-schedule-screen",
  "repository_root": "/home/scai/phd/aiz228171/scratch/ESDM",
  "launch_manifest_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/launch_manifest.json",
  "implementation_commit": "...",
  "submission_head": "...",
  "cells": {
    "incumbent": {
      "submission_token": "...",
      "state": "SUBMIT_INTENT",
      "command": [
        "/home/scai/phd/aiz228171/GraphWNO/bin/python",
        "-m",
        "GM.train_gm"
      ],
      "working_directory": "/home/scai/phd/aiz228171/scratch/ESDM",
      "environment": {
        "OMP_NUM_THREADS": "4"
      },
      "modules": [],
      "configuration": {
        "path": "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json",
        "sha256": "sha256:..."
      },
      "generated_pbs_script": {
        "path": ".../units/gm-p13-schedule-screen/receipts/gm-p13-schedule-screen_incumbent_<token>.pbs",
        "sha256": "sha256:..."
      },
      "resources": {
        "project": "neural-operator.spons",
        "queue": "standard",
        "select": "1:ncpus=16:ngpus=1",
        "walltime": "12:00:00"
      },
      "artifact_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/logs/incumbent/results.json",
      "terminal_marker_path": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/logs/incumbent/terminal.json",
      "execution_paths": [
        "/home/scai/phd/aiz228171/scratch/ESDM/GM/train_gm.py",
        "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json"
      ],
      "receipt": {
        "directory": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units/gm-p13-schedule-screen/receipts",
        "queue_stdout_path": ".../receipts/gm-p13-schedule-screen_incumbent_<token>.qstat.stdout",
        "queue_stderr_path": ".../receipts/gm-p13-schedule-screen_incumbent_<token>.qstat.stderr",
        "qsub_stdout_path": ".../receipts/gm-p13-schedule-screen_incumbent_<token>.qsub.stdout",
        "qsub_stderr_path": ".../receipts/gm-p13-schedule-screen_incumbent_<token>.qsub.stderr"
      },
      "qstat_exit_code": 0,
      "qsub": {
        "exit_code": null,
        "job_id": null,
        "failure_reason": null
      },
      "timestamps": {
        "registered_at": "2026-08-16T00:00:00+05:30",
        "submit_intent_at": "2026-08-16T00:00:00+05:30",
        "submitted_at": null,
        "submission_failed_at": null
      }
    }
  }
}
```

The helper writes `SUBMIT_INTENT`, then `SUBMITTED` or `SUBMISSION_FAILED`.
`SUBMISSION_FAILED` must retain a null `qsub.job_id` and a factual `failure_reason`.
Preserve exact queue and `qsub` stdout and stderr in the named durable receipt paths even
when parsing fails. Stage E may later classify terminal evidence as `SUCCEEDED`,
`FAILED`, `INCOMPLETE`, `UNKNOWN`, or `CANCELLED` without removing submission provenance.

The receipt paths above are abbreviated for readability; every one of them is stored as a
canonical absolute path.

The current submission `HEAD` must equal or descend from `implementation_commit`. Every
declared execution path must be byte-identical to that commit and clean in the working
tree. This avoids requiring a tracked record to contain its own Git hash while keeping
the executed code tied to one frozen commit.

**The submitted PBS file is generated in full, never copied.** There is no approved PBS
script and no `submit_path_allowlist`. The helper writes the whole file from the manifest
cell:

```bash
#!/bin/bash
#PBS -N gm-p13-schedule-screen_incumbent
#PBS -P neural-operator.spons
#PBS -q standard
#PBS -l select=1:ncpus=16:ngpus=1
#PBS -l walltime=12:00:00
#PBS -o .../logs/incumbent/results.json.out
#PBS -e .../logs/incumbent/results.json.err

# Generated by submit_run.sh from the launch manifest. Do not edit: the
# receipt records this file's hash, and run.json points at this path.
# unit: gm-p13-schedule-screen  cell: incumbent
set -euo pipefail
export OMP_NUM_THREADS=4

exec /home/scai/phd/aiz228171/skills/research-workflow/scripts/run_with_terminal_marker.sh \
  --marker ... --repository-root ... --commit ... --submission-head ... \
  --unit-id ... --cell-id ... --working-directory ... --execution-path ... \
  -- /home/scai/phd/aiz228171/GraphWNO/bin/python -m GM.train_gm
```

Every value is manifest data rendered with `printf '%q'`, so a path containing a space or
a bracket stays one word and nothing is re-parsed as shell. `generated_pbs_script.sha256`
pins the exact bytes submitted, and the file itself stays in the receipt directory under
a no-clobber link.

This is what makes the provenance property hold **by construction** rather than by
inspection: everything ahead of the wrapper `exec` is emitted by the generator itself —
the quoted setup data and, for a cell requesting 1–7 GPUs, a fixed device-selection
block for the sub-node hazard — so a stale training command, a leftover `exit 0`, or a
debugging `exec` has nowhere to sit. It is
also why `source` and free-form setup steps are absent from the schema — a sourced file
is unrestricted shell, and admitting one would move the hole rather than close it. Where
an environment really is needed, name the interpreter absolutely
(`/home/scai/phd/aiz228171/GraphWNO/bin/python`), which is what this repository's PBS
scripts already do.

Selecting GPUs by free memory is deliberately **not** expressible here. It needs a wait
loop, and a loop is a program; if it becomes necessary it belongs in reviewed adapter code
invoked by the wrapper, parameterised by the manifest — not as manifest-supplied shell.

**Open question — decide at the first submission pilot.** `pragya-compute` says to pack
up to eight independent runs into one 8-GPU job, because queue slots are the scarce
resource. A manifest cell records exactly one command and becomes exactly one PBS job, so
a six-arm matrix spends six queue slots. The two rules pull against each other. The
candidate resolution is a reviewed pack adapter — one cell whose recorded command is an
adapter script that launches the arms on their own GPUs — but no such adapter exists yet.
Neither rule may win by silent default: decide this, and record the decision, when the
first multi-arm unit reaches Stage D.

The helper never writes `task.json`. A multi-cell matrix calls it once per cell, and the
unit stays `RUN_READY` throughout; the workflow sets `RUNNING` once, after the last cell
has a durable outcome.

## Terminal marker

The compute-node wrapper writes one atomic marker:

```json
{
  "schema_version": 1,
  "unit_id": "gm-p13-schedule-screen",
  "cell_id": "incumbent",
  "status": "SUCCEEDED",
  "exit_status": 0,
  "started_at": "2026-08-12T00:00:00Z",
  "finished_at": "2026-08-12T01:00:00Z",
  "hostname": "amilan001",
  "pbs_job_id": "12345.pbshpc",
  "implementation_commit": "0123456789abcdef0123456789abcdef01234567",
  "submission_head": "fedcba9876543210fedcba9876543210fedcba98",
  "working_directory": "/home/scai/phd/aiz228171/scratch/ESDM",
  "execution_paths": [
    "/home/scai/phd/aiz228171/scratch/ESDM/GM/train_gm.py",
    "/home/scai/phd/aiz228171/scratch/ESDM/configs/incumbent.json"
  ],
  "failure_reason": null
}
```

The marker's shape is unchanged at workflow 2.0 and stays `schema_version` 1.

Accept only `SUCCEEDED` with exit status zero or `FAILED` with a nonzero exit status.
Require the marker's PBS job ID to match `run.json`. Missing or malformed markers remain
`UNKNOWN` regardless of queue disappearance. The wrapper requires the recorded
`submission_head`, checks that the job's current `HEAD` equals it exactly, and requires
the same canonical working directory recorded for the cell. It also requires the
exported `RESEARCH_WORKFLOW_SUBMISSION_HEAD`, preflights a temporary marker before the
command, refuses an existing marker, and publishes the final marker without clobbering.

## Repository profile

Each profile contains:

- `schema_version` (3), `profile_id`, `repository_root`, and `agent_instruction_path`;
- `tracks` entries, each with a stable `track_id`, `display_name`, literal `source_paths`,
  an approved `unit_root` or `null`, and a `consolidated_results_path` or `null`;
- `results_policy` as one string;
- paper critical-path location or `null`;
- queue-health command as an argument array;
- terminal-marker wrapper path and review-gate policy source;
- conditional skill routes;
- `submission_approval`.

```json
{
  "track_id": "gm",
  "display_name": "Gradient-matching finalization",
  "source_paths": ["/home/scai/phd/aiz228171/scratch/ESDM/GM"],
  "unit_root": "/home/scai/phd/aiz228171/scratch/ESDM/experiments/gm/units",
  "consolidated_results_path": "/home/scai/phd/aiz228171/scratch/ESDM/plan_docs/plan_gm_finalize/RESULTS_CONSOLIDATED.md"
}
```

**`tracks[]` is the only per-track authority.** There is no second array of record roots
beside it; two places holding a `unit_root` is two places that can disagree.

A `null` unit root, consolidated path, or paper path blocks the stage that needs it.
`submission_approval` is the researcher's standing consent that this repository may submit
jobs at all; while it is `pending...` every submission is refused, and `submit_run.sh`
accepts only the exact profile schema with it equal to `approved`. It replaces
`submit_path_allowlist`, which had no referent once the PBS file became generated.
Every entry in `conditional_skill_routes` must name a skill that exists in
`compatibility.json`'s `supporting_skills`. Never infer a path from a legacy script.

## Compatibility manifest

Use these top-level fields:

```json
{
  "schema_version": 1,
  "workflow_version": "2.0",
  "canonical_skills_root": "/home/scai/phd/aiz228171/skills",
  "discovery_roots": [
    {
      "id": "codex",
      "path": "/home/scai/phd/aiz228171/.codex/skills",
      "required": true
    }
  ],
  "supporting_skills": [
    {
      "name": "code-readability",
      "skill_file": "/home/scai/phd/aiz228171/skills/code-readability/SKILL.md",
      "sha256": "<64 lowercase hex characters>",
      "required": true
    }
  ],
  "profiles": [
    {
      "id": "esdm",
      "path": "research-workflow/references/profiles/esdm.json",
      "sha256": "<64 lowercase hex characters>",
      "required": true
    }
  ],
  "managed_files": [
    {
      "id": "workflow-schemas",
      "path": "research-workflow/references/schemas.md",
      "sha256": "<64 lowercase hex characters>",
      "required": true
    }
  ],
  "instruction_files": [
    {
      "id": "codex-global",
      "path": "/home/scai/phd/aiz228171/.codex/AGENTS.md",
      "rule_set": "global_codex",
      "required_lines": [
        "For research work, invoke the global research-workflow skill before acting."
      ],
      "required": true
    },
    {
      "id": "esdm-root",
      "path": "/home/scai/phd/aiz228171/scratch/ESDM/AGENTS.md",
      "rule_set": "repository",
      "required_lines": [
        "For research work, invoke the research-workflow skill first.",
        "Reconstruct state from repository records; never from chat memory.",
        "Lead with Status / Need from you / Next before taking an action.",
        "Load response-readability before writing the first response of a session."
      ],
      "required": true
    }
  ]
}
```

The manifest's own `schema_version` stays 1 — its shape did not change at workflow 2.0.
`workflow_version` is the version the whole package moves together, and it is `"2.0"`.

Every discovery, supporting-skill, profile, managed-file, and instruction entry uses
the exact fields shown by its entry type. IDs and paths are unique. `managed_files`
hashes every core workflow file and every promoted-skill reference, but deliberately
excludes `compatibility.json` to avoid a self-hash. `instruction_files` explicitly lists
the global account instructions and every active repository instruction copy; repository
entries require the same four lines. `doctor` reports every missing or mismatched
required file but never updates or repairs it.

## Markdown record invariants

- Keep the handoff replaceable, never an append-only transcript: `notes.md` in full mode,
  `task.json.next_action` plus `blocker` in compact mode.
- Keep the implementation write-up in execution order and name the wrong-behavior check.
- Create `GATE_REPORT.md` only after a gate has been invoked; never copy or soften a gate
  verdict.
- Keep Stage F `Key findings` exactly `<!-- pending researcher decision -->`.
- Finalize `RESULTS.md` only from the confirmed decision, then write the one marked block
  in `RESULTS_CONSOLIDATED.md` through `update_consolidated_results.sh`.
- Delimit every consolidated unit block with `<!-- unit:<unit_id>:start -->` and
  `<!-- unit:<unit_id>:end -->`, and precede every phase section with
  `<!-- phase:<phase_id> -->`. Unbalanced, duplicated, or nested markers stop the update.
- Add one four-line journal entry per completed scientific decision.
