# Repository-profile rules

Treat the profile selected by `research-workflow` as the path authority. Confirm that
its repository root resolves to the current repository before using any convention.

Resolve the two record paths **separately and in this order**. They are different
records; never merge one into the other and never let one stand in for the other.

## Level 1 — the unit's `RESULTS.md`

1. Read `task.json` and use the exact `paths.results` value already recorded for the unit.
2. If that value is unresolved, derive it as `<unit directory>/RESULTS.md` from the
   track's `unit_root` in the profile's `tracks[]`, then persist it in `task.json` before
   writing.
3. Stop if the derived path and an existing record disagree, or if two files both claim to
   be this unit's results. Do not copy or merge records until the researcher names the
   authority.

Both profiles use `results_policy: "unit_local_RESULTS_md"`. The record lives beside the
unit's contract, not in a shared results directory.

## Level 2 — the track's `RESULTS_CONSOLIDATED.md`

1. Read `task.json.paths.consolidated_results`.
2. If it is unresolved, use the `consolidated_results_path` of the track named by
   `task.json.track_id` in the profile's `tracks[]`, then persist it in `task.json`.
3. If both are `null`, that track has no consolidated index. Finish at level 1 and say so.

Resolve `phase_id` from `task.json`. A unit without one belongs under the `unassigned`
phase. Never select a phase section by heading text — the helper matches the
`<!-- phase:<phase_id> -->` marker, which is what makes headings safe to rename.

## Track metadata lives in `tracks[]`

Each entry carries `track_id`, `display_name`, literal `source_paths`, `unit_root`, and
`consolidated_results_path`. There is no separate array of record roots. A `null`
`unit_root` blocks record creation for that track; report it rather than inventing a
location.

Never correct a historical directory spelling when resolving a path. `pino_straight_pipe_turbulant_3d`
is the real directory name.
