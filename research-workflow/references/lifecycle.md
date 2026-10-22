# Lifecycle

Use one state for the scientific unit. Keep per-cell detail in `task.json.runs` and in
each cell's `logs/<cell>/` folder.

Ledger steps below apply only when the selected profile supplies that ledger path.
When a ledger field is `null`, preserve the unit's own records, skip that ledger update
and report the absence. Do not invent ledger paths for an ESDM track.

## States

```text
DRAFT → READY → IN_PROGRESS → RUN_READY → RUNNING → HARVESTING → NEEDS_DECISION → DONE
                     ↑______________|_________|   (re-implementation: back to IN_PROGRESS)
side states: BLOCKED, SUPERSEDED, CANCELLED
plan amendment: allowed in any non-terminal state; it does not change the state
```

Use `BLOCKED`, `SUPERSEDED`, or `CANCELLED` only when their literal meaning applies.
`DONE`, `SUPERSEDED` and `CANCELLED` are terminal. Never use `DONE` to mean positive; a
negative, inconclusive, or invalid outcome is `DONE` after the researcher rules.

Before every change of `state`, run `scripts/check_unit.sh <task.json>`. After every
change of `state`, add one `LOG.md` line, update `next_action`, and regenerate the
graph of the unit's thread with `scripts/units.sh <unit_root> --tree --thread <thread_id>
--write-thread <thread file>`.

## Review gates are the researcher's to invoke

Review gates are invoked by the researcher only. Never invoke `review-gate` on your own
initiative and never wait for one. If a gate ran, honour its verdict and remedy. If it
did not run, proceed. A `BLOCKED` verdict pauses work only until its `resolution_status`
becomes `REMEDIED` or `ACCEPTED`. `task.json.reviews` starts empty and gains one entry
each time a gate is actually invoked.

## One record layout

Every unit has the same files (`task.json`, `PLAN.md`, `LOG.md`, `REVIEWERS_GUIDE.md`,
`RESULTS.md`, and, when needed, `reimpl/` and `scout/`). A small unit has a short
`PLAN.md`; there is no second mode.

## Stage A — plan and approve

1. Preserve the source prompt, master-plan pointer or scout report as `origin`. If a
   scout report seeds the unit, set `source_scout` and copy its "Seed for the child unit"
   paragraph into section 1 of `PLAN.md`.
2. Draft `PLAN.md` from [the template](../assets/templates/PLAN.md) in the unit folder.
   Draft into the file, never into chat alone. Write `task.json` in `DRAFT` and the first
   `LOG.md` line.
3. Choose `thread_id`. If the unit works on an existing problem, use that thread. If it
   opens a new problem, propose a new thread ID and title to the researcher.
4. Obtain explicit approval. Record it in section 3 of `PLAN.md`, then store
   `scripts/contract_digest.sh <PLAN.md>` in `approved_plan_hash` and the time in
   `approved_plan_hash_at`. Set `READY`.
5. At approval, add the unit's row to its thread file (create the thread file from
   [the template](../assets/templates/THREAD.md) for a new problem, and add a row to the
   research map), then regenerate the thread graph.
6. **Close by child.** If the unit has a `parent_unit_id`, set the parent to
   `SUPERSEDED` with `superseded_by` naming this unit, add a `LOG.md` line to the parent,
   and fill the parent's "Next" cell in the thread row. The parent's harvest still runs,
   and its claims on files (`owned_paths`) are released.

Stop for the researcher whenever the science, the scope, the baseline, the split, the
metric or the claim remains ambiguous. If the researcher asks for G1, route it through
`review-gate`, append the verdict to `reviews[]` unchanged, and stop. Do not offer it.

### Optional pilot run

`PLAN.md` may define a pilot: a group of cells trained for a short time (for example
50–100 epochs), with named plots to inspect and a written stop rule for whether the full
run starts. A pilot needs no new state. Its cells are ordinary entries of `runs`, and its
stop rule is applied by the researcher, who rules after looking at the pilot's plots.

## Plan amendment (event)

A plan amendment is made only on the researcher's ruling, in any non-terminal state:

1. Add an entry to `## 4. Plan amendments`: "Plan amendment N", the date and time, the
   ruling in the researcher's words, the sections it changes, and whether a
   re-implementation is needed.
2. Make the changes to the named sections.
3. Rehash `PLAN.md` with `contract_digest.sh`, and record the new digest in
   `approved_plan_hash` and the time in `approved_plan_hash_at`.
4. Add one `LOG.md` line that starts with "Plan amendment N:".

A plan amendment does not require a child unit unless the researcher asks for one. Check 1
of `check_unit.sh` accepts a changed digest only when the newest plan amendment is dated
after `approved_plan_hash_at`; any other edit of an approved `PLAN.md` is reported.

## Stage B — implement

Use the implementer role and load `code-readability` before editing.

1. Set `implementation_base_commit` once, when implementation first starts. It is
   **never overwritten**; the cumulative diff of the unit starts here.
2. Declare `owned_paths` in the same edit, after `scripts/units.sh <unit_root>` confirms
   that no live unit already claims one of them.
3. Give every commit a `Unit: <unit-id>` trailer.
4. Add or adapt a check that fails on the wrong behaviour.
5. Set `implementation_commit` to the commit that holds the finished code.
6. Write `REVIEWERS_GUIDE.md` (see "The reviewer's guide" below) and run
   `scripts/check_lane.sh <task.json>`.
7. Set `RUN_READY` only when check 5 of `check_unit.sh` passes.

Right after setting `IN_PROGRESS`, and again right after leaving it, run
`~/skills/pragya-compute/scripts/diag_standby_watch.sh`. It holds a 2-GPU standby job for
verifying the implementation only while some unit is `IN_PROGRESS`.

`verification` is still `null` when the unit reaches `RUN_READY`. Stage C fills it.

## Re-implementation (transition)

A re-implementation moves a unit from `RUN_READY` or `RUNNING` back to `IN_PROGRESS`. It
happens because a plan amendment needs new code, or because the code must change while
the plan stays the same.

1. Write `reimpl/NN_<slug>.md` from [the template](../assets/templates/reimpl.md), with
   the status line `current`, and add one `LOG.md` line that starts with
   "Re-implementation NN:".
2. Set `IN_PROGRESS`. Record in the plan file which submitted cells are cancelled, kept
   or resubmitted; never cancel a job without the researcher's ruling. A unit that left
   `RUNNING` had released its lane: run `scripts/units.sh <unit_root>` and stop if another
   live unit now claims one of its `owned_paths`, and report that unit to the researcher.
3. Implement, commit with the `Unit:` trailer, and run the unit's check again on a compute
   node.
4. Move `implementation_commit` forward together with the new `verification` evidence.
   `implementation_base_commit` does not change.
5. **Rewrite** `REVIEWERS_GUIDE.md` sections 1–7 for the whole change since
   `implementation_base_commit`, and regenerate section 8.
6. Set the plan file's status line to `done on DD-MM-YYYY (commit <sha>)`, and set
   `RUN_READY`.

## The reviewer's guide

The guide is mandatory and cumulative.

1. **Mandatory.** Route 11 cannot set `RUN_READY` until check 5 passes. Check 5 passes
   when the guide exists and its header names the same base commit and implementation
   commit as `task.json`.
2. **Cumulative.** The diff runs from the fixed `implementation_base_commit` to the newest
   `implementation_commit`, restricted to `owned_paths`. After every re-implementation,
   sections 1–7 are rewritten to describe the current total change; they are never
   appended to.
3. **New code bases.** When most of the diff is new files, section 2 walks through the new
   files in execution order with one link per function, and the full diff moves to an
   appendix.
4. **Links in the diff.** `scripts/reviewers_guide_diff.sh --task-json <task.json> --links`
   writes, above each hunk, a link to the new-file line range of that hunk, relative to
   the guide.
5. **Links in snippets.** Every code snippet in sections 1–2 carries a link to its full
   line range, or to the whole function.
6. **Line drift.** Check 5 compares each linked range in the working tree with the same
   lines at `implementation_commit`, and warns when they differ.

## Stage C — verify

Run the unit's wrong-behaviour check through `pragya-compute` on a PBS compute node, after
both the hostname and `PBS_JOBID` preflight. **This is not a gate**; it is the unit's own
executable check. Record the result in `task.json.verification`: `status`, `command`,
`hostname`, `pbs_job_id`, and a repository-relative `evidence_path`. `verification`
always describes the check that ran at `implementation_commit`.

If the researcher asks for G2, route it through `review-gate`, append the verdict to
`reviews[]` unchanged, and stop at that verdict.

## Leaving and re-entering `BLOCKED`

Set `BLOCKED` only for an unresolved blocking finding or a real blocker. Set
`blocked_from` to the state the unit is leaving and write `blocker` in one line. To
recover: complete the named remedy, set the blocking review's `resolution_status` to
`REMEDIED` or `ACCEPTED`, clear `blocker`, restore `state` from `blocked_from`, and set
`blocked_from` back to `null`.

## Stage D — submit

Every cell job runs from a **frozen copy**: a read-only git worktree of
`implementation_commit` under `~/scratch/frozen/<unit>_<12-character commit>`. Code that
is edited or committed while the job waits in the queue therefore cannot reach the job.
Only the code comes from the copy. The data, the caches, the logs and the Python
environment are still those of the original repository.

1. Write one PBS script per job from the frozen-copy template of `pragya-compute`. The
   script runs `cd "$CODE_COPY"`, checks that `HEAD` equals `$FROZEN_COMMIT`, passes
   every data and cache path to the trainer as a literal absolute path into the original
   repository, and writes `submission_provenance.txt`, `executed_working_tree.diff` and
   `terminal_status.txt` into the cell's `logs/<cell>/` folder of the original
   repository.
2. Submit every cell job with `scripts/freeze_and_submit.sh --task-json <task.json>
   --pbs <script> --cell <cell> [--cell <cell> ...] [--variables NAME=VALUE,...]
   [-- <further qsub arguments>]`. Never run `qsub` directly for a cell. The script:
   - refuses when the unit is not `RUN_READY` or `RUNNING`, or `verification.status` is
     not `PASS`;
   - in `RUN_READY` only, refuses when the code files of `owned_paths` have uncommitted
     or untracked changes, when their content at `HEAD` differs from
     `implementation_commit`, or when `check_lane.sh` fails;
   - refuses a PBS script that does not use `CODE_COPY` and `FROZEN_COMMIT`, that names
     tracked content of the live repository by a literal path, or that names a literal
     path that does not exist;
   - creates `logs/<cell>` for every cell, creates or reuses the copy, links the copy's
     `data/` and `processed_data/` to the original folders, makes the copy read-only,
     runs `qsub`, and appends one `task.json.runs` entry per cell with `code_copy` set.

   Several cells packed into one job share its `job_id` and its copy.
3. Submit the harvest job to the `debug` queue with `-W depend=afterany:<job1>:<job2>...`
   on every cell job, and record its ID in `harvest.harvest_job_id`. The exact command is
   in the harvester role. The harvest job removes the copies when their runs have ended.
4. Set `RUNNING` once every intended cell has a job ID, and add one `LOG.md` line with
   the job IDs.

**The lane is released at `RUNNING`.** Once the unit is `RUNNING`, `HARVESTING` or
`NEEDS_DECISION` and every entry of `runs` has a `code_copy`, `units.sh` no longer counts
its `owned_paths` as claimed, so another unit may start editing the same files. A unit
that has any run without a frozen copy keeps its lane until it is terminal. A
re-implementation claims the lane again (see "Re-implementation" above).

**Cache preflight.** A cache that a queued job reads must never be rebuilt in place,
because the caches are shared and are not frozen. When the trainer names its cache folder
by a hash of the code and data that build it (the pipe project's FD and CI trainers do,
through `--cache-root`), changed code finds or builds its own folder. Before the first
cell of a unit is submitted, one job builds that folder (for the pipe trainers, the
trainer with `--epochs 0`), so that every cell only reads it and no two cells build the
same folder at the same time. A unit whose code does not change the cache needs no
preflight, because the folder already exists.

## Stage E — wait

Report the progress of the cells with the profile's queue-health command. Never infer
success because a job left the queue. Check 4 of `check_unit.sh` detects that the runs
have ended.

## Stage F — harvest, without an instruction

The `debug`-queue harvest job, or the first session after the runs end, writes the facts
into `RESULTS.md` and sets `HARVESTING` and then `NEEDS_DECISION`. The agent then fills
the "Outcome" cell of the unit's thread row with facts only. The harvester role holds the
cell classification and the limits. A superseded or cancelled unit still receives its
missing harvest, but retains its terminal state.

## Stage G — decide, in one line

The next session asks one question, for example "Which cell was best, or what did you
conclude?". Then:

1. Write the researcher's answer under `## Researcher ruling` in `RESULTS.md`, in the
   researcher's words, and set the record status to `FINAL` (`experiment-record`).
2. Complete the unit's thread row with the ruling.
3. If the ruling declares a new best arm, propose the edit to the track's best-arm ledger
   and to the research-map row, and make both only after the researcher confirms.
4. If the ruling closes a defect, set that defect's thread and research-map row to closed,
   naming the unit that fixed it.
5. Set `DONE`, add a `LOG.md` line, and regenerate the thread graph.

## State-update rule

At every stop after authorized lifecycle work, update `task.json` (`next_action` is one
sentence) and add a `LOG.md` line. Read-only teaching, comprehension and installation
checks do not write these records. History goes to `LOG.md`, the plan and its amendments to `PLAN.md`, the state to
`task.json`, the results to `RESULTS.md`, the chain of units to the thread file, and the
best arm to the track's ledger.
