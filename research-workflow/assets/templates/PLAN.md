# Plan — __UNIT_ID__: __TITLE__

**State:** DRAFT  
**Track:** __TRACK_ID__  
**Phase:** __PHASE_ID__  
**Results record:** __RESULTS_PATH__  
**Source authority:** __SOURCE_PATH_AND_SECTION__

## One-screen decision surface

## Researcher ownership checksum

The researcher supplies or materially corrects every field in this section before
approval.

**Claim:** __FALSIFIABLE_CLAIM__  
**Mechanism or explicit exploratory status:** __MECHANISM__  
**Prediction:** __DIRECTION_OR_NUMBER__  
**Falsifying observation:** __FALSIFIER__

## Frozen scientific contract

**Baseline:** __BASELINE__  
**Dataset and split:** __DATASET_AND_SPLIT__  
**Metric and decision rule:** __METRIC_AND_RULE__  
**Held constant:** __INVARIANTS__  
**Known confounds:** __CONFOUNDS__

## Approval

**Researcher approval:** pending  
**Approved at:** null  
**G1 record:** __PATH_IF_THE_RESEARCHER_INVOKED_G1_OR_NONE__

Approval covers both this decision surface and the completed technical appendix below.

## Technical appendix

Everything below is the frozen operational detail supporting the decision surface.

## Smallest valid unit

__IMPLEMENTATION_AND_PROTOCOL__

## Run matrix

| Cell ID | Treatment | Seed or pairing | Budget | Expected artifact |
| --- | --- | --- | --- | --- |
| __CELL_ID__ | __TREATMENT__ | __SEED__ | __BUDGET__ | __PATH__ |

## Expected results shape

One worked table in the shape this unit's real output will take, so the reader knows
what a finished run looks like before it runs. Column headings come from the artifact
the run actually writes. Real values plain, invented values in `[square brackets]`,
legend line above the table. This shows the shape and is never a prediction. See
`response-readability`, "Illustrative tables".

__EXPECTED_RESULTS_TABLE__

## Checks before submission

| Check | Exact command | Required evidence |
| --- | --- | --- |
| __TEST_PATH__::__TEST_NAME__ | __COMPUTE_NODE_COMMAND__ | __EVIDENCE_PATH__ |

## Preregistered branches

| Observation | Meaning allowed by this plan | Next question or stop |
| --- | --- | --- |
| __OBSERVATION__ | __INTERPRETATION_BOUNDARY__ | __NEXT_QUESTION__ |

## Budget and deadline rule

**Requested resources:** __GPU_HOURS_AND_JOBS__  
**Latest useful completion:** __TIMESTAMP__  
**Stopping rule:** __STOPPING_RULE__  
**Cut or fallback rule:** __CUT_RULE__

## Implementation scope

**Canonical execution path:** __PATHS_IN_READING_ORDER__  
**Allowed source and test paths:** __PATHS__  
**Explicit exclusions:** __EXCLUSIONS__

After approval, hash this frozen file and store that hash in `task.json`. Do not edit the
approved body. Changed science creates a child unit.
