---
name: experiment-record
description: Write or finalize the durable record after a training run, ablation, sweep, gate check, distillation evaluation, or baseline comparison produces numbers. Use before ending any session with results, including failed or incomplete runs. Support a provisional facts-only record after harvest and a final record only after the researcher confirms the scientific decision.
allowed-tools: [Read, Write, Edit, Glob, Grep, Bash]
---

# Durable experiment record

Write one durable Markdown record for every run that produced results. Raw logs and
machine-readable result files are evidence, not the indexed record.

Records come in two levels:

- **Level 1 — `RESULTS.md`,** one per unit, at `task.json.paths.results`. The detailed
  authority. This skill owns its format.
- **Level 2 — `RESULTS_CONSOLIDATED.md`,** one per track, at
  `task.json.paths.consolidated_results`. A phase-sectioned index of one short block per
  finished unit. Written **only** on the final route.

Never merge the two and never let level 2 hold detail that belongs in level 1.

## Required handoff

Require these inputs before writing:

- `repository_profile_path`, `profile_id`, and the resolved repository root;
- `unit_id`, `phase_id`, `record_mode`, and lifecycle stage (`harvest` or `decide`);
- `task_json_path` and its exact `paths.results` value, plus `paths.consolidated_results`
  when finalizing;
- the contract path (`PLAN.md` in full mode, `EXPERIMENT.md` in compact mode) and the
  frozen decision rule;
- the run manifest, executed command and configuration, code identity, job ID, and
  terminal-marker status;
- raw result and artefact paths;
- the researcher-confirmed decision path when finalizing — `DECISION.md` in full mode, the
  `## Outcome` section of `EXPERIMENT.md` in compact mode.

Read `references/repository-profiles.md` before resolving either path. Stop when the
profile is unknown, the root is ambiguous, `paths.results` is unresolved, or two paths
claim to be the level-1 record. Never create a second summary beside an existing record.

## Provisional route: harvest facts

Use this route immediately after a run produces numbers, before the session ends. It
writes **level 1 only**.

1. Read `references/template.md` and write or update the level-1 record.
2. Mark the record `PROVISIONAL` and include the repository profile and `unit_id`.
3. Validate and record the commit, command, configuration, job ID, terminal marker,
   expected cells, and artefact paths.
4. Fill `Why this was run`, `Setup`, `Results`, `Not verified`, and `Artefacts` with
   facts only. Include failed, incomplete, cancelled, unknown, and missing cells.
5. Put exactly `<!-- pending researcher decision -->` beneath `## Key findings`.
6. Return the level-1 path and unresolved evidence. Stop before scientific
   interpretation or a recommended branch.

**Write nothing to level 2 on this route.** Every line of the consolidated index —
"REFUTED", "no separation" — is the researcher's interpretation, and this stage has none
yet. In-flight units are visible through the workflow's `status` route.

Do not write phrases such as "this suggests," "the likely cause," or "therefore the
method" in a provisional record. A negative, invalid, or incomplete run still requires
a record.

**Never put an illustrative or bracketed-placeholder table in a results record.**
`response-readability` requires worked example tables when *planning* or *explaining* an
experiment. A record is neither. Every number here is a measurement that was taken. A
cell with no measurement is reported as failed, incomplete, cancelled, unknown or
missing — never filled with a plausible value, and never bracketed as illustrative.

## Final route: researcher-confirmed decision

Use this route once the researcher has confirmed the decision. If a G3 record exists,
read its findings and set its `resolution_status` first; if none exists, proceed — a gate
that was never requested is not a blocker.

1. Verify that the existing level-1 record is `PROVISIONAL` and its `unit_id`, run
   provenance, and result path match the handoff.
2. Read the confirmed decision containing the researcher's outcome, rival explanation,
   and next question or stop decision.
3. Replace only the pending marker with a concise `Key findings` account derived from
   that confirmed decision and the already-recorded facts. Add no independent
   interpretation.
4. Mark the same record `FINAL`. Preserve failed cells, limitations, raw values, and
   provenance.
5. Write the level-2 block. Compose the unit's block — date, `unit_id`, outcome,
   question, one-line headline with numbers, and pointers to the level-1 record, the
   decision, the commit, and the job ID — into a temporary file, then run:

   ```bash
   <skills root>/research-workflow/scripts/update_consolidated_results.sh \
     <consolidated_results_path> <phase_id> <unit_id> <block_file>
   ```

   That helper owns the markers and the atomic replacement. **Never edit the consolidated
   file by hand**, and never hand-write its `<!-- unit:...:start -->` markers. Re-running
   the helper replaces the unit's block in place, so finalization is idempotent.
   In compact mode the block's `Decision:` line points at `EXPERIMENT.md#outcome`, because
   there is no `DECISION.md`. If the unit has no `paths.consolidated_results`, there is no
   level 2 for this track and the route ends at step 4.
6. Return both record paths and the final status.

If the researcher has not authored and confirmed the scientific conclusion, leave the
record provisional and report that finalization is blocked.

## Content requirements

The level-1 record must contain:

1. **Why this was run** — the question, contract step, and correction if applicable.
2. **Setup** — split, conditions, seeds, architecture, features, hyperparameters,
   metric definition, protocol, environment, and hardware.
3. **Results** — each condition, mean and standard deviation where applicable, gates,
   and per-seed raw values in a collapsible block.
4. **Key findings** — the exact pending marker while provisional, or the confirmed
   researcher's conclusion while final.
5. **Not verified** — missing evidence, assumptions, and single-seed limitations.
6. **Artefacts** — exact paths to results, logs, configuration, cached data, and plots.

Use `$ ... $` for inline math and `$$ ... $$` for display math in Markdown files. For
kernel mathematics, use the repository's own math skill when it provides one — in ESDM
that is `.claude/skills/krr-cmmd-math/` — and define every symbol and shape.

## Return contract

Return `unit_id`, `record_status`, `results_path`, `consolidated_results_path` (or `none`),
and `unresolved_items`. Print the level-1 path in the final chat response. Do not change
workflow task state or rewrite another skill's record.
