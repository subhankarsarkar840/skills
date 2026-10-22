# Record schemas

Use UTF-8 JSON with two-space indentation and one trailing newline. Use ISO 8601
timestamps with a timezone in JSON, and `dd-mm-yyyy hh:mm:ss` timestamps in Markdown
headers. Represent unknown values as `null`; never use an empty string as a hidden state.

Store repository-relative paths in `task.json` and Markdown records. Profiles and the
compatibility manifest use canonical absolute paths. Reject `..` segments and control
characters in every path.

## `task.json` (schema version 3)

```json
{
  "schema_version": 3,
  "unit_id": "turb3d-fd-flux-lift-revival",
  "track_id": "pipe_turbulent_3d",
  "thread_id": "fd-turbulence-collapse",
  "state": "NEEDS_DECISION",
  "origin": {"kind": "researcher_request", "source_path": "...", "source_reference": "..."},
  "parent_unit_id": "turb3d-fd-mass-flux-conserved-gated-lift",
  "source_scout": "pigno_pipe/.../units/turb3d-fd-mass-flux-conserved-gated-lift/scout/SCOUT_lift.md",
  "paths": {
    "plan": "pigno_pipe/.../units/turb3d-fd-flux-lift-revival/PLAN.md",
    "reviewer_guide": "pigno_pipe/.../units/turb3d-fd-flux-lift-revival/REVIEWERS_GUIDE.md",
    "results": "pigno_pipe/.../units/turb3d-fd-flux-lift-revival/RESULTS.md",
    "log": "pigno_pipe/.../units/turb3d-fd-flux-lift-revival/LOG.md"
  },
  "approved_plan_hash": "sha256:<64 lowercase hex characters>",
  "approved_plan_hash_at": "2026-10-03T11:20:00+05:30",
  "implementation_base_commit": "<sha>",
  "implementation_commit": "<sha>",
  "verification": {"status": "PASS", "command": "...", "hostname": "amilan019", "pbs_job_id": "104600.pragya", "evidence_path": "..."},
  "owned_paths": ["pigno_pipe/experiments/pino_straight_pipe_turbulant_3d/train_turbulant_3d_fully_dev.py"],
  "runs": [
    {"cell_id": "FDR-PO-L4-XE", "job_id": "104634.pragya", "log_folder": "pigno_pipe/.../units/turb3d-fd-flux-lift-revival/logs/FDR-PO-L4-XE", "submitted_at": "2026-10-05T10:00:00+05:30", "implementation_commit": "7480c45...", "code_copy": "/home/.../scratch/frozen/turb3d-fd-flux-lift-revival_7480c45d1e2f"}
  ],
  "harvest": {"status": "PROVISIONAL_WRITTEN", "record_path": "...", "harvested_at": "...", "cells_harvested": ["FDR-PO-L4-XE"], "harvest_job_id": "104700.pragya"},
  "reviews": [],
  "open_items": ["DEF-NUM-1 is still open."],
  "superseded_by": null,
  "next_action": "Ask the researcher for the one-line ruling.",
  "blocker": null,
  "blocked_from": null,
  "updated_at": "2026-10-09T18:00:00+05:30"
}
```

`pigno_pipe/...` abbreviates the full repository-relative path for this page only; real
records always store the full path.

| Field | Meaning |
| --- | --- |
| `schema_version` | `3`. `check_unit.sh` prints only `LEGACY <unit_id>` for a version 2 record. |
| `unit_id`, `track_id` | Stable identifiers. `unit_id` equals the unit folder name. |
| `thread_id` | The thread file `<thread_root>/<thread_id>.md` this unit belongs to |
| `state` | One of `DRAFT`, `READY`, `IN_PROGRESS`, `RUN_READY`, `RUNNING`, `HARVESTING`, `NEEDS_DECISION`, `DONE`, `BLOCKED`, `SUPERSEDED`, `CANCELLED` |
| `origin` | Provenance only: where the unit came from |
| `parent_unit_id` | The only stored edge of the unit graph. A wrong or missing edge is corrected here, never in a drawing. |
| `source_scout` | The scout report this unit responds to, or `null` |
| `paths` | Exactly `plan`, `reviewer_guide`, `results` and `log` |
| `approved_plan_hash` | `contract_digest.sh` output at approval, or at the newest recorded plan amendment |
| `approved_plan_hash_at` | When that digest was recorded. Check 1 compares it with the date of the newest plan amendment. |
| `implementation_base_commit` | Set once, when implementation first starts; **never overwritten**. The cumulative diff starts here. |
| `implementation_commit` | The newest commit that changed owned code and has verification evidence. It moves forward after every re-implementation. The base must be its ancestor. |
| `verification` | The check that ran at `implementation_commit` (below) |
| `owned_paths` | The unit's lane (below) |
| `runs` | One entry per cell: `cell_id`, `job_id`, `log_folder` (repository-relative), `submitted_at`, `implementation_commit`, the implementation in force when the cell was submitted, and `code_copy`, the absolute path of the frozen copy the job runs from. `freeze_and_submit.sh` writes every entry. Cells packed into one job share its `job_id` and its `code_copy`. Entries written before the frozen copies existed have no `code_copy`. A re-implementation moves the unit's `implementation_commit` forward, but never changes the entries of cells already submitted. |
| `harvest` | `status` (`NOT_STARTED`, `PARTIAL`, `PROVISIONAL_WRITTEN`, `BLOCKED`), `record_path`, `harvested_at`, `cells_harvested`, `harvest_job_id` |
| `reviews` | Gates actually invoked (below) |
| `open_items` | Short facts that are still unresolved |
| `superseded_by` | The child unit, when `state` is `SUPERSEDED`; otherwise `null` |
| `next_action` | One sentence only |
| `blocker`, `blocked_from` | Below |
| `updated_at` | Time of the last change |

The fields `record_mode`, `phase_id`, `paths.ticket`, `paths.notes`, `paths.decision`,
`paths.launch_manifest`, `paths.run_record` and `paths.consolidated_results` do not exist
in version 3.

### The plan digest

`approved_plan_hash` is the output of `scripts/contract_digest.sh <PLAN.md>`: the SHA-256
of the whole file, written as `sha256:<hex>`. Obtain it from the script, never by hand.
Because the plan amendments live inside `PLAN.md`, every plan amendment changes the
digest, and the agent records the new digest and time at once.

### `verification`

```json
{
  "status": "PASS",
  "command": "pytest tests/test_fully_dev_lift.py",
  "hostname": "amilan004",
  "pbs_job_id": "46685.pragya",
  "evidence_path": "pigno_pipe/.../units/<unit>/logs/checks/lift.log"
}
```

All five keys are required and `status` must be `PASS`. `hostname` must not contain
`login`; `pbs_job_id` must look like a PBS job ID. `evidence_path` is repository-relative
and must name a file that exists. It is `null` until Stage C has produced evidence.

### `blocker` and `blocked_from`

`blocker` is the one-line reason the unit cannot advance, or `null`. `blocked_from` is the
state the unit returns to when its blocker clears, set at the same moment `state` becomes
`BLOCKED`, and `null` otherwise.

### `owned_paths` — the unit's lane

The repository-relative source and configuration files this unit may change. Declared at
the start of Stage B with `implementation_base_commit`. Relative, no `..` or `.` segment,
no control characters. A unit in a terminal state releases its lane. A unit in `RUNNING`,
`HARVESTING` or `NEEDS_DECISION` whose every run has a `code_copy` has also released it,
because no queued job reads the live files; a re-implementation claims it again.
`reviewers_guide_diff.sh --task-json` restricts the diff to the lane, and `check_lane.sh`
compares it against what the unit's commits actually touched.

### The `Unit:` commit trailer

Every commit that changes source carries one trailer line, `Unit: <unit-id>`. It is the
only place the workflow reads a commit message. `Unit: none` is the deliberate opt-out for
a commit that belongs to no unit. `assets/git-hooks/commit-msg` enforces the trailer; it
is shipped inert, so link it per repository if wanted:

```bash
ln -s <skill-root>/assets/git-hooks/commit-msg .git/hooks/commit-msg
```

### `reviews[]`

```json
{
  "gate": "G2",
  "status": "PASS_WITH_FINDINGS",
  "record_path": "<review folder>/G2_<topic>_2026_08_16.md",
  "invoked_at": "2026-08-16T10:00:00+05:30",
  "resolution_status": "OPEN",
  "resolved_at": null,
  "resolution_record_path": null
}
```

Every key is required. `gate` is `G1`, `G2` or `G3`. `status` is `PASS`,
`PASS_WITH_FINDINGS` or `BLOCKED` and is never edited afterwards. `resolution_status` is
`OPEN`, `REMEDIED` or `ACCEPTED`; anything other than `OPEN` carries both `resolved_at`
and `resolution_record_path`. An empty array means no gate ever ran.

## Per-cell provenance files

Every PBS script that trains a cell writes three files into the cell's `log_folder`, with
exactly these names and no suffix:

| File | Content |
| --- | --- |
| `submission_provenance.txt` | Line 1 `cell=<cell> job=<PBS job ID> host=<host> started=<time>` (a `gpu=` field may follow `host=`); line 2 `commit=<git rev-parse HEAD>`, run inside the frozen copy so that it equals `FROZEN_COMMIT`; a `code_copy=` line may follow; further lines may record the mode, the arguments and the cache folder |
| `executed_working_tree.diff` | `git diff` of the source tree at the start of the job; empty when the tree was clean |
| `terminal_status.txt` | First line `training_exit=<code> finished=<time>`, followed by the content of `run_status.json` when the trainer wrote one |

The folder must exist before `qsub`, because PBS opens the `#PBS -o` and `#PBS -e` paths
outside the script. `pragya-compute` holds the PBS template.

A run's commit, for check 2, is `environment.git_commit` of the `header` record (the
first line) of `metrics.jsonl` when that file exists, and otherwise the `commit=` line of
`submission_provenance.txt`. The run had uncommitted changes when
`environment.source_files_uncommitted_changes` of that header is not empty, or, without a
header, when `executed_working_tree.diff` is not empty.

## Unit Markdown records

| File | Invariant |
| --- | --- |
| `PLAN.md` | Starts with a `dd-mm-yyyy hh:mm:ss` timestamp. Sections 1 why, 2 arms, 3 approval, 4 plan amendments, 5 technical appendix. No state line. Each plan amendment is a `### Plan amendment N — dd-mm-yyyy hh:mm:ss` heading under section 4. |
| `LOG.md` | Newest entry first; one to three lines per event, each with a pointer to its evidence |
| `reimpl/NN_<slug>.md` | Status line under the title, then a timestamp |
| `REVIEWERS_GUIDE.md` | Header line `**Base:** \`<base>\` → **Implementation:** \`<commit>\``, equal to `task.json` |
| `RESULTS.md` | Facts only between `<!-- facts:start -->` and `<!-- facts:end -->`; `## Researcher ruling` holds `<!-- pending researcher decision -->` until the ruling |
| `scout/SCOUT_<slug>.md` | Status line under the title, then a timestamp |

## Ledgers above the unit level

| Ledger | Path | Authority for | Changed by |
| --- | --- | --- | --- |
| Research map | track `research_map_path` (one per track) | Which problems and defects exist, and whether each is open or closed | The agent when a thread opens; the researcher's ruling when a thread or defect closes |
| Thread file | `<thread_root>/<thread_id>.md` | Which units worked on the problem, in which order, and why | The agent at approval, harvest, ruling and supersession. The graph block is changed only by `units.sh`. |
| Best-arm ledger | track `best_arm_ledger` | Which arm is best, with its numbers and arguments | Only the researcher's ruling |

**One authority per fact.** The map holds only the best arm's name and a link to the
ledger, and only the thread's file path, not its units. Each thread row holds only a link
to the unit's `RESULTS.md`, not its numbers. Each defect (for example DEF-WALL-1) has its
own thread file and its own map row.

The graph block of a thread file lies between a line that starts with
`<!-- graph:start` and the line `<!-- graph:end -->`. Exactly one of each must exist, in
that order. Every unit whose `thread_id` names the thread has one row in the table, and
every row names an existing unit (check 6).

## Repository profile

Each profile contains exactly these fields:

- `schema_version` (4), `profile_id`, `repository_root`, `agent_instruction_path`;
- `tracks`, each with `track_id`, `display_name`, literal `source_paths`, `unit_root`
  (or `null`), `research_map_path` (or `null`), `thread_root` (or `null`) and
  `best_arm_ledger` (or `null`). The three ledger paths of a track lie in
  `<track>/track_info/`: `RESEARCH_MAP.md`, `threads/` and `best_arms/LEDGER.md`;
- `results_policy` as one string;
- `paper_critical_path` or `null`;
- `queue_health_command` as an argument array;
- `review_gate_policy_source`;
- `conditional_skill_routes`.

```json
{
  "track_id": "pipe_turbulent_3d",
  "display_name": "3D turbulent straight-pipe flow",
  "source_paths": ["/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/pigno_pipe/experiments/pino_straight_pipe_turbulant_3d"],
  "unit_root": "/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/pigno_pipe/experiments/pino_straight_pipe_turbulant_3d/units",
  "thread_root": "/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/pigno_pipe/experiments/pino_straight_pipe_turbulant_3d/track_info/threads",
  "best_arm_ledger": "/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/pigno_pipe/experiments/pino_straight_pipe_turbulant_3d/track_info/best_arms/LEDGER.md",
  "research_map_path": "/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/pigno_pipe/experiments/pino_straight_pipe_turbulant_3d/track_info/RESEARCH_MAP.md"
}
```

**`tracks[]` is the only per-track authority.** A ledger path may name a file that does
not exist yet; it is created when its first entry is written. Every entry in
`conditional_skill_routes` must name a skill listed in `compatibility.json`'s
`supporting_skills`.

## Compatibility manifest

```json
{
  "schema_version": 2,
  "workflow_version": "3.0",
  "canonical_skills_root": "/home/scai/phd/aiz228171/skills",
  "discovery_roots": [
    {"id": "codex", "path": "/home/scai/phd/aiz228171/.codex/skills", "required": true}
  ],
  "supporting_skills": [
    {"name": "code-readability", "skill_file": "/home/scai/phd/aiz228171/skills/code-readability/SKILL.md", "required": true}
  ],
  "profiles": [
    {"id": "esdm", "path": "research-workflow/references/profiles/esdm.json", "sha256": "<64 lowercase hex characters>", "required": true}
  ],
  "managed_files": [
    {"id": "workflow-schemas", "path": "research-workflow/references/schemas.md", "sha256": "<64 lowercase hex characters>", "required": true}
  ],
  "instruction_files": [
    {
      "id": "pipe-root",
      "path": "/home/scai/phd/aiz228171/scratch/pipe_project_agent_small/AGENTS.md",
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

**Pinned files.** Only code, and data that code reads, keep a pinned hash: every file
under `research-workflow/scripts/`, `research-workflow/assets/git-hooks/commit-msg`,
`research-workflow/references/schemas.md`, and the profiles. `doctor.sh` checks every
pinned hash. A supporting skill is checked for existence only and carries no hash, because
its prose is meant to improve as the workflow is used. `compatibility.json` itself is
never listed, to avoid a self-hash.

Every entry uses the exact fields shown for its type, and IDs and paths are unique.
`instruction_files` lists the global account instructions and every active repository
instruction copy; repository entries require the same four lines. `doctor` reports every
missing or mismatched required file but never updates or repairs it.
