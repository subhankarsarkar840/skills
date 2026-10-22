---
name: experiment-record
description: Write or finalize the durable record after a training run, ablation, sweep, gate check, distillation evaluation, or baseline comparison produces numbers. Use before ending any session with results, including failed or incomplete runs. Support a provisional facts-only record after harvest and a final record only after the researcher confirms the scientific decision.
allowed-tools: [Read, Write, Edit, Glob, Grep, Bash]
---

# Durable experiment record

Write one durable Markdown record for every unit that produced results. Raw logs and
machine-readable result files are evidence, not the indexed record.

There is **one results format**: each unit has one `RESULTS.md` at
`task.json.paths.results`. Its facts sections lie between `<!-- facts:start -->` and
`<!-- facts:end -->`, and its last section is `## Researcher ruling`. This skill owns the
content of every section; the skeleton is `references/template.md`, which is the same
skeleton as `research-workflow/assets/templates/RESULTS.md`.

Above the unit there is no results index. The thread file holds a one-line outcome per
unit with a link to its `RESULTS.md`, and the track's best-arm ledger holds the best
arm's numbers (`research-workflow`, "Ledgers above the unit level" in `schemas.md`).

## Required handoff

Require these inputs before writing:

- `repository_profile_path`, `profile_id`, and the resolved repository root;
- `unit_id`, `thread_id`, and the lifecycle stage (`harvest` or `decide`);
- `task_json_path` and its exact `paths.results` value;
- `PLAN.md` and its run matrix;
- `task.json.runs` and, for each cell, its `logs/<cell>/` folder with the three
  provenance files;
- the researcher's ruling when finalizing.

Read `references/repository-profiles.md` before resolving the path. Stop when the profile
is unknown, the root is ambiguous, `paths.results` is unresolved, or two files claim to
be the unit's record. Never create a second summary beside an existing record.

## Provisional route: harvest facts

The harvest job in the `debug` queue, or the first session after the runs end, takes this
route without an instruction (harvester role of `research-workflow`).

1. Create `RESULTS.md` from `references/template.md` if it is missing. Mark it
   `PROVISIONAL`.
2. Write only between `<!-- facts:start -->` and `<!-- facts:end -->`: the cell table
   (cell, job, commit, status, best epoch, test L2 physical and normalised, per-field
   relative L2, plots), the provenance table, the plot index, and `Not verified`.
   Include failed, `FAILED_RUN`, unknown, not-reached and "format not recognised" cells.
3. Leave `## Researcher ruling` holding exactly `<!-- pending researcher decision -->`.
4. Return the path and the unresolved evidence. Stop before any interpretation.

Do not write phrases such as "this suggests", "the likely cause", or "therefore the
method" in a provisional record. A negative, invalid, or incomplete run still requires a
record.

**Never put an illustrative or bracketed-placeholder table in a results record.**
`response-readability` requires worked example tables when *planning* or *explaining* an
experiment. A record is neither. Every number here is a measurement that was taken. A
cell with no measurement is reported as failed, unknown, not reached or missing — never
filled with a plausible value, and never bracketed as illustrative.

## Final route: the researcher's ruling

Use this route once the researcher has answered the one ruling question (stage G of
`research-workflow`). The ruling may be one line. If a G3 record exists, read its
findings first and return any resolution update to `research-workflow`, which owns
`task.json.reviews`. If no G3 record exists, proceed.

1. Verify that the record is `PROVISIONAL` and that its `unit_id` and cells match
   `task.json`.
2. Replace the pending marker under `## Researcher ruling` with the ruling in the
   researcher's own words, the date, and the time. Add no independent interpretation.
3. Mark the record `FINAL`. Never change the facts block on this route.
4. Complete the unit's row in its thread file with the ruling (the "Outcome" cell).
5. **Best-arm ledger.** If the ruling declares a new best arm, propose the edit to the
   track's best-arm ledger and to the research-map row, with the numbers copied from the
   facts block. Make both edits only after the researcher confirms them.
6. Return the record path and the final status.

If the researcher has not given a ruling, leave the record provisional and report that
finalization is blocked.

## Content requirements

The facts block must contain:

1. **Cells** — one row per entry of `task.json.runs`, with its status from the harvester's
   classification table.
2. **Provenance** — for each cell, whether the three provenance files exist, whether the
   run had uncommitted changes, and the `training_exit` line.
3. **Plots** — links to the plot files of each cell.
4. **Not verified** — missing evidence, cells not reached, formats not recognised, and
   single-seed limitations.

Use `$ ... $` for inline math and `$$ ... $$` for display math in Markdown files. For
kernel mathematics, use the repository's own math skill when it provides one — in ESDM
that is `.claude/skills/krr-cmmd-math/` — and define every symbol and shape.

## Return contract

Return `unit_id`, `record_status`, `results_path`, and `unresolved_items`. Print the path
in the final chat response. Do not change workflow task state or rewrite another skill's
record.
