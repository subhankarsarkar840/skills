# Gate G3 — results validity review

The material below is the output of a completed experiment, plus the plan that
pre-registered it. **No interpretation has been written yet** — you are seeing
the numbers before anyone has explained them, on purpose.

Your job is not to say whether the result is good. It is to say whether the
experiment was **correctly done**, and whether the numbers can carry the weight
the plan wants to put on them.

## 1. Completeness

- Is every condition the plan specified actually present in the results?
- Is every seed present for every condition, or is the table ragged?
- Are there cells that are silently absent rather than reported as failed? A
  missing cell that nobody notices is indistinguishable from a cell that was
  dropped because it looked bad.
- If the run was sharded, does the count of completed units equal the count the
  manifest expected?

## 2. Contaminated runs counted as valid

Check the logs excerpted in the packet for:

- NaN or inf appearing during training, and whether that run still contributed
  a number.
- Out-of-memory, CUDA errors, or a walltime kill — a job killed at walltime can
  leave a checkpoint that looks like a normal finish.
- Runs that stopped improving long before the reported stopping point, or that
  ended at a different step count than their peers.
- Any condition whose runs differ in wall-clock or step count from the others
  by a factor that the plan does not explain.

## 3. Protocol adherence

- Was the checkpoint reported the one the pre-registered rule selects?
- Were the seed streams the ones the plan named, and disjoint where required?
- Was test evaluated the number of times the plan permits, and no more?
- Did anything about the protocol change between conditions?

## 4. Does the verdict follow?

- Apply the plan's stated decision rule to these numbers yourself. Do you get
  the same verdict the plan's rule implies?
- Is the effect larger than the noise floor the plan's own health gate
  measured? Compare the gap between conditions against the spread within a
  condition.
- Is the claimed significance computed across the right unit of variation?
- Was any threshold, metric, or comparison changed after the data existed?

## 5. The alternative explanation

**What explains these numbers other than the plan's hypothesis?**

This is the most important question in this gate. Give at least one concrete
alternative and the specific check that would separate it from the plan's
explanation. "The effect is real" is not the only reading of a positive
result, and "the method does not work" is not the only reading of a negative
one — a null result from a broken harness looks exactly like a null result
from a true null.

State which of the two this is, and how you would tell.

---

Now read the response schema, then the plan and the results.
