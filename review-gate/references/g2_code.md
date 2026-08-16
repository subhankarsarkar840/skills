# Gate G2 — implementation conformance review

The material below is a research plan section and the code diff that claims to
implement it. The code has not been run yet. Your job is to decide whether the
code does **exactly** what the plan says, and whether it would produce a valid
measurement if run.

Research code on this account has lost whole experiments to this gap before — an
evaluation leak that made a metric meaningless, and a batch of bugs found only
after a run had already been interpreted. **Assume the same class of defect is
present until you have checked for it**, and check rather than reason about
whether it is likely.

## 1. Conformance table — do this first

Before any other objection, walk the plan's numbered steps in order and build:

```
| plan step | implemented? | where (file:line) | deviation |
```

`implemented?` is `yes` / `no` / `partial`. A step you cannot locate in the
diff is `no` — say so rather than assuming it lives in code you were not
shown. Any `no` or `partial` on a step the plan marks as load-bearing is at
least `MAJOR`.

Put this table in your answer **before** the objection table.

## 2. Measurement validity

Check each of these explicitly and say which you verified:

- **Evaluation leak.** Does anything from the validation or test split reach
  training, feature construction, normalization statistics, or model selection?
- **Metric definition.** Does the computed quantity match the plan's stated
  formula — same normalization, same reduction order, same units?
- **Checkpoint selection.** Is the reported checkpoint chosen by the
  pre-registered rule, or by whichever scored best?
- **Seeds.** Are the seed streams actually disjoint where the plan says
  disjoint? Does a seed control everything the plan claims it controls?
- **Split policy.** Is test touched more than the plan permits?

## 3. Silent-failure paths

- Can a run produce a plausible number after a step silently failed — an empty
  tensor, a skipped batch, a `try/except` that swallows, a default used because
  a config key was missing?
- Does any failure of a single unit get counted as a valid result rather than
  dropped?
- If work is sharded, does the partition cover every cell exactly once, with no
  overlap and no gap?

## 4. Launch script

- Does the PBS resource request match what the code needs?
- Is the walltime enough for the slowest unit, given the plan's own timing?
- Does it pick GPUs by free memory rather than trusting the device index?
  (On this cluster PBS does not always set `CUDA_VISIBLE_DEVICES`, so two jobs
  can land on the same GPU and OOM.)
- Is the environment activated inside the script?
- Is there a completion sentinel, so a killed job is distinguishable from a
  finished one?

## 5. Reproducibility

Could someone re-run exactly this from what is committed — are the config, the
manifest, and the input paths pinned rather than resolved at runtime from
whatever happens to be newest?

## Mandatory traversal

G2 is an exploration gate — there is no blind pass, because reviewing a diff
without its surrounding code produces speculation rather than findings. Walk
this route and record every hop, including the ones you could not reach:

PBS script → actual CLI arguments → argument parser → resolved configuration →
selected implementation branch → data loader and split → trainer → checkpoint
rule → evaluator → result writer.

---

Now read the response schema, then the plan section and the diff.
