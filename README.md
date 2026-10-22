# ~/skills — the global agent-skills system, on one page

This file is a map for a reader returning after a break. Procedures live in
the skills themselves; this page only says what exists and how the pieces
connect.

## The shape of the system

Every skill is a directory `~/skills/<name>/` holding a `SKILL.md`, plus
whatever `scripts/`, `references/`, `assets/` or `tests/` it needs. `~/skills`
is a git repository, and it is the only copy of every skill: each agent
(Claude Code, Codex, Kimi Code, OpenCode, and the two rotation Claude
profiles) sees the same directories through symlinks that
`sync_skill_links.sh` maintains from a Claude Code `SessionStart` hook.
Editing a skill therefore means editing it here, and only here — there is no
second copy to keep in step. The full procedure, including the hash-refresh
cases, is in skill `skill-add-edit`.

Two scripts live beside the skills. `sync_skill_links.sh` is current and owns
the symlink mirror. `setup_global_agent_skills.sh` is the legacy installer: its
skill-linking role is superseded by the sync script and its hardcoded skill
list is stale, but it still owns three one-time configuration duties nothing
else covers — the OpenCode configuration file, the Copilot instruction
settings, and the Gemini extension links. Do not run it casually.

One research skill is deliberately not here: `krr-cmmd-math` lives inside the
ESDM repository at `ESDM/.claude/skills/`, because it is that repository's own
kernel notation.

## The skill families

| Family | Skills | Role |
| --- | --- | --- |
| Front door | `research-workflow` | Reconstructs a unit from repository records, routes to one next action, and owns the submission machinery. |
| Writing contracts | `response-readability`, `code-readability`, `experiment-record` | How prose, code, and results records must be written. |
| Compute | `pragya-compute` | Everything about running on Param Pragya safely. |
| Governance, explicit-only | `review-gate`, `discuss` | They run only on their explicit request triggers. `autonomous-campaign` and `deep-debug` are disabled. |
| Researcher-invoked helpers | `scout`, `teach`, `grill`, `plan-comprehension`, `code-comprehension` | Bounded diagnosis and teaching; none of them changes task state. |
| System maintenance | `skill-add-edit` | How to change this system itself. |
| Documents and machine fixes | `pdf`, `docx`, `pptx`, `kindle-epub`, `vscode-remote-ssh-old-linux` | They use the compute and writing contracts without requiring an experiment. |
| Session and billing utilities | `open-claude-session`, `api`, `pro` | They perform only the requested session or billing operation. |

The ownership boundaries and handoffs are defined in
[skill coordination](research-workflow/references/skill-coordination.md). A standalone
utility or skill-maintenance request does not require a research unit.

One agent definition in `~/.claude/agents/` serves the governance layer:
`advisor` is a GPT-6-astra second opinion that argues and never decides. The
reviewers of `review-gate` and the analysts of `discuss` have no agent
definition; any main agent starts them with
`review-gate/scripts/run_reviewer.sh`.

## The verification loop

| Tool | What it does | When to run it |
| --- | --- | --- |
| `research-workflow/scripts/doctor.sh --mode global` | Reports on manifest shape, profile and script hashes, discovery symlinks, and the boot lines in every instruction file. Read-only. | Any time. |
| `research-workflow/scripts/refresh_compatibility.sh` | Records the bytes on disk as the new pinned hashes, after showing the drift for review. It verifies nothing. | After editing any pinned file. |
| `research-workflow/tests/run_all.sh` | Runs the behavioural regression suites for the workflow scripts (helpers, doctor, lanes, unit tree, `check_unit.sh`). | After editing anything under `scripts/`; run it once in the `debug` queue. |

Doctor pins hashes only for code and the data that code reads: the scripts, the
git hook, `references/schemas.md`, and the repository profiles. Templates and
prose carry no pin; git holds their history.

The workflow's own scripts are `check_unit.sh` (the six record checks),
`units.sh` (unit list, overlap report and thread graphs), `contract_digest.sh`,
`reviewers_guide_diff.sh`, `check_lane.sh`, `freeze_and_submit.sh` (every cell
submission), `release_frozen_copies.sh` (called by the harvest job),
`esdm_status.sh` and `doctor.sh`.
The unit templates are `task.json`, `PLAN.md`, `LOG.md`, `reimpl.md`,
`REVIEWERS_GUIDE.md` and `RESULTS.md`; the ledger templates are `THREAD.md`,
`RESEARCH_MAP.md` and `BEST_ARM_LEDGER.md`; ESDM also keeps
`PAPER_CRITICAL_PATH.md`. The retired submission helper and its tests are in
`research-workflow/archive/`.

## Where research state lives

The skills hold no research state. A track's durable records live in its own
repository: per-unit records under the profile's `unit_root`
(`experiments/<track_id>/units/` in ESDM), and, in both repositories, three
ledgers per track in the track's `track_info/` folder beside `units/` —
`RESEARCH_MAP.md`, one thread file per problem under `threads/`, and
`best_arms/LEDGER.md`. The two repository profiles,
`research-workflow/references/profiles/esdm.json` and `pipe.json`, are the
path authority for this. Every research cell is submitted through
`research-workflow/scripts/freeze_and_submit.sh`, which calls `qsub` with a frozen
implementation copy. Its hand-written PBS script writes the per-cell provenance files
(`pragya-compute/references/rw_handoff.md`).

## Standing rules, repeated so they are never in only one place

Never run compute on a Param Pragya login node. Review gates run only when the
researcher asks for one. The researcher owns every scientific decision.
gpt-6-astra never runs above reasoning effort `high`.

## Switching Claude between API billing and Pro

These commands control the same billing switch as the `/api` and `/pro`
commands inside Claude Code. The switch applies to the terminal `claude`
command and the Claude Code VS Code extension on this account.

To select Experiential Labs API billing, run:

```bash
claude-billing api
```

To return to the saved Claude Pro account, run:

```bash
claude-billing pro
```

To check the billing mode selected for the next launch, run:

```bash
claude-billing status
```

After changing the mode, apply it to the interface you use:

- In VS Code, press `Ctrl+Shift+P` and run **Developer: Reload Window**.
- In a terminal, close the running Claude session and start `claude` again.

Existing Claude processes retain their billing mode until restarted. The
status command reports the next-launch selection; it does not change a
running session. Keep the saved Pro login: use `/pro` or `claude-billing pro`
to return to Pro instead of running `/logout`.

The slash-command definitions are [api/SKILL.md](api/SKILL.md) and
[pro/SKILL.md](pro/SKILL.md). The shared controller is `~/bin/claude-billing`.
