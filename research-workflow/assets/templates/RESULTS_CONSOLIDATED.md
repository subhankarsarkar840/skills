# __TRACK_DISPLAY_NAME__ — consolidated results

One per track. This is the level-2 index: a router that says which unit answered which
question and where the detailed record lives. It is **written once per unit, at decision
time only** — never at harvest, because every line in it is the researcher's
interpretation. In-flight units are visible through the `status` route instead.

`scripts/update_consolidated_results.sh` performs every edit to this file. Do not edit a
unit block by hand: the markers below are load-bearing, and a hand edit that leaves them
unbalanced makes the next update refuse to run.

## How the markers work

- Each phase section is preceded by `<!-- phase:<phase_id> -->` on its own line.
  `task.json.phase_id` selects a section by that marker, never by heading text — so the
  `## Phase` headings below can be renamed freely.
- Each unit block is delimited by `<!-- unit:<unit_id>:start -->` and
  `<!-- unit:<unit_id>:end -->`. Finalization replaces everything strictly between them,
  which makes re-finalizing a unit idempotent.
- A unit with no `phase_id` belongs under `<!-- phase:unassigned -->`.

Delete this section and the example below when the first real unit lands.

<!-- phase:__PHASE_ID__ -->
## Phase __PHASE_ID__

<!-- unit:__UNIT_ID__:start -->
### __DATE__ · __UNIT_ID__ · __OUTCOME__
Question: __ONE_LINE_QUESTION__
Headline: __ONE_LINE_RESULT_WITH_NUMBERS__
Record: __RESULTS_PATH__
Decision: __DECISION_PATH_OR_EXPERIMENT_MD_OUTCOME__   Commit: __COMMIT__   Job: __PBS_JOB_ID__
<!-- unit:__UNIT_ID__:end -->
