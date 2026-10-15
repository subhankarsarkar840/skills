# Re-implementation __NN__ — __SLUG__

**Status:** current

**Written:** __DD-MM-YYYY HH:MM:SS__  
**Unit:** `__UNIT_ID__`  
**Reason:** __PLAN_AMENDMENT_N_OR_CODE_CHANGE_WITH_THE_SAME_PLAN__

Save this file as `reimpl/NN_<slug>.md`. When the re-implementation is
finished, change the status line to `done on DD-MM-YYYY (commit <sha>)`, or to
`superseded by <file>` if a later re-implementation replaces it.

## 1. Why the code must change

__THE_PROBLEM_IN_COMPLETE_SENTENCES_WITH_EVIDENCE_PATHS__

## 2. What will change

| File | Change |
| --- | --- |
| __PATH__ | __CHANGE__ |

## 3. What will not change

__INVARIANTS_THAT_STAY_BYTE_IDENTICAL__

## 4. Verification

| Check | Exact command (compute node) | Evidence path |
| --- | --- | --- |
| __CHECK__ | __COMMAND__ | __EVIDENCE_PATH__ |

## 5. Effect on runs already submitted

__WHICH_CELLS_ARE_CANCELLED_KEPT_OR_RESUBMITTED__

When this re-implementation ends, move `task.json.implementation_commit` forward
together with new `verification` evidence, rewrite `REVIEWERS_GUIDE.md`
sections 1–7 for the whole change since `implementation_base_commit`, and add
one `LOG.md` line.
