# Repository-profile rules

Treat the profile selected by `research-workflow` as the path authority. Confirm that
its repository root resolves to the current repository before using any convention.

## The unit's `RESULTS.md`

1. Read `task.json` and use the exact `paths.results` value already recorded for the unit.
2. If that value is unresolved, return the missing path to `research-workflow`. The
   workflow may resolve `<unit directory>/RESULTS.md` from the track's `unit_root` and
   persist it before calling this skill again. This skill does not edit `task.json`.
3. Stop if the derived path and an existing record disagree, or if two files both claim to
   be this unit's results. Do not copy or merge records until the researcher names the
   authority.

Both profiles use `results_policy: "unit_local_RESULTS_md"`. The record lives beside the
unit's plan, not in a shared results directory.

## The ledgers above the unit

The profile names them; this skill never invents their paths:

| Ledger | Profile field | Written by this skill |
| --- | --- | --- |
| Thread file | track `thread_root`, plus `task.json.thread_id` | The unit's "Outcome" cell: facts only at harvest (harvester role), then the ruling on the final route |
| Best-arm ledger | track `best_arm_ledger` | Only after the researcher confirms the proposed edit |
| Research map | track `research_map_path` | The best-arm cell of the row, only after confirmation |

A `null` field means the repository keeps no such ledger; finish at
`RESULTS.md` and say so.

## Track metadata lives in `tracks[]`

Each entry carries `track_id`, `display_name`, literal `source_paths`, `unit_root`,
`research_map_path`, `thread_root` and `best_arm_ledger`. The three ledger paths lie
in the track's `track_info/` folder. There is no separate array of record roots. A `null`
`unit_root` blocks record creation for that track; report it rather than inventing a
location.

Never correct a historical directory spelling when resolving a path.
`pino_straight_pipe_turbulant_3d` is the real directory name.
