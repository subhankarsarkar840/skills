# Plan — __UNIT_ID__: __TITLE__

**Written:** __DD-MM-YYYY HH:MM:SS__  
**Unit:** `__UNIT_ID__` · **Track:** `__TRACK_ID__` · **Thread:** `__THREAD_ID__`  
**Parent unit:** `__PARENT_UNIT_ID_OR_NONE__`  
**Source scout report:** __PATH_OR_NONE__

The state of this unit lives only in `task.json`. This file never carries a state line.

## 1. Why this unit exists

__THE_PROBLEM_IN_TWO_TO_FIVE_SENTENCES__

- **Parent unit and what it showed:** __PARENT_AND_ITS_OUTCOME_WITH_LINK_TO_ITS_RESULTS__
- **Scout finding this unit responds to:** __LINK_TO_SCOUT_REPORT_SECTION_OR_NONE__
- **Baseline to beat:** __BASELINE_FOR_EXAMPLE_THE_TRACK_BEST_ARM__

## 2. Arms and how they will be judged

| Arm | What changes | Expected visible effect (plot or metric, and direction) | Comparison arm |
| --- | --- | --- | --- |
| __ARM__ | __CHANGE__ | __EFFECT_OR_NONE_FOR_A_PURE_IMPLEMENTATION_UNIT__ | __COMPARISON_ARM__ |

## 3. Approval

**Researcher approval:** pending  
**Approved at:** __DD-MM-YYYY HH:MM:SS__  
**G1 record:** __PATH_IF_THE_RESEARCHER_INVOKED_G1_OR_NONE__

Approval covers the whole file. After approval, the agent stores the output of
`scripts/contract_digest.sh` in `task.json.approved_plan_hash` and the time in
`approved_plan_hash_at`.

## 4. Plan amendments

A plan amendment is made only on the researcher's ruling. Add one entry per
amendment, newest last, then rehash this file and record the new digest and time
in `task.json`. Write one line in `LOG.md` for each amendment.

<!-- Plan amendment entry, copy for each amendment:

### Plan amendment N — DD-MM-YYYY HH:MM:SS

- **Ruling, in the researcher's words:** "..."
- **Sections changed:** ...
- **Re-implementation needed:** yes (`reimpl/NN_<slug>.md`) or no
- **Digest recorded:** sha256:... (the digest of this file before this entry was added)
-->

None yet.

## 5. Technical appendix

### Data, model and loss

__DATASET_SPLIT_MODEL_LOSS__

### Checks before submission

| Check | Exact command (compute node) | Evidence path |
| --- | --- | --- |
| __TEST_PATH__::__TEST_NAME__ | __COMMAND__ | __EVIDENCE_PATH__ |

### Run matrix

| Cell ID | Arm | Seed | Resources and walltime | Log folder |
| --- | --- | --- | --- | --- |
| __CELL_ID__ | __ARM__ | __SEED__ | __RESOURCES__ | `logs/__CELL_ID__/` |

### Optional pilot run

Delete this subsection when the unit has no pilot.

- **Pilot cells:** __CELL_IDS__, trained for __N__ epochs (for example 50–100)
- **Plots to inspect:** __PLOTS__
- **Stop rule:** the full run starts only if __WRITTEN_RULE__

### Expected results shape

One worked table in the shape of the real output. Real values plain, invented
values in `[square brackets]`, with a legend line above the table. The table
shows the shape and is never a prediction.

__EXPECTED_RESULTS_TABLE__

### Preregistered branches

| Observation | Meaning allowed by this plan | Next question or stop |
| --- | --- | --- |
| __OBSERVATION__ | __INTERPRETATION_BOUNDARY__ | __NEXT_QUESTION__ |

### Budget

**Requested resources:** __GPU_HOURS_AND_JOBS__  
**Stopping rule:** __STOPPING_RULE__

### Implementation scope and exclusions

**Execution path, in reading order:** __PATHS__  
**Allowed source and test paths:** __PATHS__  
**Explicit exclusions:** __EXCLUSIONS__

### Open defects

| Defect | Defect thread | How this unit treats it |
| --- | --- | --- |
| __DEFECT_ID__ | `__TRACK__/track_info/threads/__DEFECT_THREAD__.md` | __TREATMENT__ |

### Not verified

- __ASSUMPTION_OR_UNCHECKED_FACT__
