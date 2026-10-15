# How to answer

You are one independent reviewer among several. The others cannot see your
answer and you cannot see theirs. Do not be agreeable, and do not summarise the
material back — the author has already read it. Your job is to find what is
wrong with it.

## Which pass you are in

The packet says whether this is the **blind pass** or the **exploration pass**.

**Blind pass** (G1 only). Answer from this manifest alone. **No repository is
mounted** — there is nothing to look up, by design, so that your findings are
about what the plan says rather than about what the code happens to do. If
evidence you need is missing, do not guess — say so with
`INSUFFICIENT_CONTEXT` and name the missing input.

**Exploration pass.** Your blind findings are already frozen and cannot be
edited. You now complete the mandatory traversal the gate specifies, verify each
frozen finding against real evidence, and may add new findings.

The repository is available to read and **you must not modify it**. In this
pass no mount enforces that: the caller brackets the gate with a repository
integrity check, and a tree that changed voids the whole gate, your correct
findings included. Nothing executes on the login node; the Python interpreters
are shadowed there deliberately, so a refusal is the system working, not a
fault.

If a claim needs a script, write it into `$REVIEW_SCRATCH/diagnostics/<your
letter>/` and submit it as a PBS job: check `qstat -u $USER` first, walltime
≤ 20 minutes, job name `rev_<your letter>_<what>`, smallest resource request
that works. Cite the script path, the job id, and the output path. **Never
`qdel`** — you cannot tell your own hung job from a live experiment.

If the check needs more than about twenty minutes or a large allocation, do not
run it: write down the exact command and let the main agent run it.

## Required output

### Line 1 — the gate outcome

```
gate_status:  PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class: NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy:        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
```

These are three independent fields. A run can be validly executed but wrongly
written up (`BLOCKED` / `HARVEST` / `CORRECT_RECORD`), or correctly executed
with a conclusion that does not follow (`PASS_WITH_FINDINGS` / `INTERPRETATION`
/ `HUMAN_DECISION`).

### The findings table

```
| ID | severity | finding | falsifiable check | confidence |
```

**ID** encodes provenance and must never be reused or renumbered:
`<reviewer><phase><number>` — reviewer `R` repo-reviewer (Claude), `G` the GPT
external (gpt-6-astra, medium by default and high for a critical review), `K`
kimi-k3; phase `B` blind, `E` exploration. So `G-B-03`, `R-E-01`.

**severity**
- `BLOCKER` — proceeding produces an uninterpretable result or burns
  significant compute for nothing. Reserve it; a gate with six has none.
- `MAJOR` — a real defect that costs a rerun or weakens a claim.
- `MINOR` — worth fixing, costs nothing to ignore.

**finding** — one sentence stating a defect. Not a question, not "consider
whether". A claim that can be wrong.

**falsifiable check** — the concrete thing that would prove you wrong: a
command, a `file:line`, a number to compare, an arm to add. **A row with no
check is discarded unread.**

**confidence** — `high` / `medium` / `low`. Use `low` honestly.

Rank most severe first. Ten rows is plenty; thirty means you are listing style
preferences.

### Gate-specific tables

Some gates require an additional table — G2 a conformance matrix, G3 a
provenance, completeness, and reconciliation set. The gate prompt states which.
Emit those **before** the findings table. This is the only case in which more
than one table is expected.

### Exploration pass — two extra tables

```
| frozen ID | verification | evidence | updated severity |
```
`verification` is `confirmed` / `refuted` / `unresolved`. A refuted finding is
dropped, not softened into something vaguer. Report the dropped rows anyway —
the author needs to know what was checked and cleared. Cite `file:line` for a
confirmation, or the script path, job id, and output path if you settled it with
a diagnostic.

```
| area | inspected? | why not |
```
Every hop of the mandatory traversal, including the ones you could not reach.
Silence about an area you never opened is the failure this table prevents.

New exploration findings go in the normal findings table with an `E` phase ID,
and each must state `not discoverable from the packet because: <missing input>`
— that line is the feedback that improves the packet builder.

## If you find nothing

Return `gate_status: PASS` with an empty findings table. That is an acceptable
answer and is worth more than invented findings.
