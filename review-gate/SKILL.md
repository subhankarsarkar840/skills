---
name: review-gate
description: Run the multi-reviewer gate at a plan (G1), code (G2), or results (G3) checkpoint with gpt-6-astra and Claude Opus as independent reviewers, then adjudicate the findings into a durable record. Works from any main agent (Claude, codex, kimi) through one shell launcher. The roster scales with the GPU-hours at risk. INVOKE ONLY WHEN THE USER EXPLICITLY ASKS FOR A GATE, A REVIEW, OR THIS SKILL BY NAME. Never load it on your own initiative — not before qsub, not before writing code, not after a wave of results — and never for a refactor, a parameter change, a re-run of an existing experiment, or any other incremental change. Cost alone is never the trigger.
allowed-tools: [Read, Glob, Grep, Bash]
---

# The review gate

The main agent writes the plan, writes the code, runs it and reads its own
logs. That is a closed loop with no independent check. This skill adds the
independent check: reviewers from other model families who did not write the
work.

This file is written for any main agent. Every reviewer is started by one shell
command, so nothing here depends on the tools of a particular agent.

## When the gate runs

**Only the user starts a gate.** Never load this skill on your own initiative
and never offer it.

The gate is meant for a **large implementation built from scratch**: a new
trainer, a new physics-loss subsystem, or a new experiment protocol. It is not meant for a refactor, a parameter change, a
re-run, a bug fix in code that already ran, or a submit script copied from a
proven template.

## The three gates

| Gate | Checks | Central question |
| --- | --- | --- |
| **G1** | objective against plan | If the plan is implemented exactly and runs without bugs, will it answer the research question? |
| **G2** | approved plan against code | Does this exact code implement the approved plan, without bugs that invalidate the measurement? |
| **G3** | plan and code against run and record | Did the run match the plan and code, and does the record faithfully report the raw evidence? |

G2 may return `REVISE_PLAN`, because a plan ambiguity found during coding must
not be resolved silently in code. The checklist of each gate is in
`references/g1_plan.md`, `g2_code.md` and `g3_results.md`; the manifest builder
inserts it automatically.

## Reviewers

| ID letter | Reviewer | Started as |
| --- | --- | --- |
| `G` | gpt-6-astra (codex) | `run_reviewer.sh gpt ...` |
| `R` | Claude Opus (claude) | `run_reviewer.sh claude ...` |

**Effort.** Use `medium` by default. Use `high` only for a critical review, such
as a from-scratch physics kernel, and write the reason in the record. The
launcher also accepts `low`, but a gate does not use it. Never use `xhigh`,
`max` or `ultra`; the launcher refuses them.

**Independence.** A reviewer from the same model family as the main agent is
weaker, because it shares the author's blind spots. When the roster has room
for only one reviewer, choose the family that differs from the main agent: a
Claude main agent uses `G`, and a GPT main agent uses `R`. Any other main agent
uses `G`.

## Roster size

The number of reviewers depends on the GPU-hours that would be wasted if the
defect went through. For G1 this is every wave that the plan authorises.

| GPU-hours at risk | Roster |
| --- | --- |
| < 10 | self-review by the main agent; G1 is skipped |
| 10–100 | one reviewer, from the family that differs from the main agent |
| > 100 | both reviewers, `G` and `R` |

The user may always ask for a bigger roster. When a gate ran with one reviewer,
say so in the report, because one reviewer finds less than two.

## Who rules

The procedure is the same in every session. Only one thing changes:

- **The user is present:** the main agent proposes a disposition for each
  finding, and the user rules.
- **Autonomous session** (only when the user explicitly made it unattended):
  the main agent rules, but **consults the advisor once before acting** on the
  findings. The advisor is a model from a family other than the main agent
  (see step 5).

In both cases, **every G3 writes its durable review record and stops for the user**,
including a G3 that found only execution or completeness problems. Record competing
interpretations without choosing one. G3 never selects a winner, initiates a rerun or
finalizes `RESULTS.md`; the researcher owns the ruling.

## Sequence

```
manifest → blind pass (G1 only) → freeze → exploration → freeze → adjudicate → advisor (autonomous only) → act
```

### 1. Pre-flight and manifest

Run everything from the root of the repository under review.

```bash
export REVIEW_SCRATCH=$(mktemp -d /tmp/review-gate.XXXXXX)
hostname; qstat -u $USER
git status --porcelain -uall > "$REVIEW_SCRATCH/tree_before.txt"
bash ~/skills/review-gate/scripts/review_manifest.sh <g1|g2|g3>:<blind|explore> "$REVIEW_SCRATCH/manifest_<pass>.md" <inputs...>
```

The manifest carries pointers, the commit, the gate checklist, the response
schema, and an index of every record, so that the reviewer chooses what to read.
Never put your own reasoning or expected answer into it.

### 2. Blind pass — G1 only

Each reviewer reads only the objective and the plan, with no repository. This
prevents the reviewer from anchoring on what the code does instead of what the
plan failed to say. The launcher enforces the blindness: `G` runs inside
bubblewrap with an empty repository, and `R` runs with no tools at all.

```bash
L=~/skills/review-gate/scripts/run_reviewer.sh
bash $L gpt    blind "$REVIEW_SCRATCH/manifest_blind.md" "$REVIEW_SCRATCH/G_blind.md" &
bash $L claude blind "$REVIEW_SCRATCH/manifest_blind.md" "$REVIEW_SCRATCH/R_blind.md" &
wait
```

Freeze both outputs before exploration begins. G2 has no blind pass. G3 uses
two manifests in order: envelope A (decision rule, expected matrix, actual
arguments, raw results) and, only after A is answered, envelope B (the
written record).

### 3. Exploration

Each reviewer reads the real repository with full read access and may submit
its own short PBS diagnostics. For G1, append the frozen blind findings of
**both** reviewers to the prompt, so that each reviewer verifies all of them:

```bash
cat "$REVIEW_SCRATCH/manifest_explore.md" "$REVIEW_SCRATCH"/*_blind.md > "$REVIEW_SCRATCH/prompt_explore.md"
bash $L gpt    explore "$REVIEW_SCRATCH/prompt_explore.md" "$REVIEW_SCRATCH/G_explore.md" &
bash $L claude explore "$REVIEW_SCRATCH/prompt_explore.md" "$REVIEW_SCRATCH/R_explore.md" &
wait
git status --porcelain -uall | diff "$REVIEW_SCRATCH/tree_before.txt" -
```

**If the repository changed, the gate is void.** Discard the findings and show
the diff to the user.

Each reviewer must return the gate's traversal table (areas inspected and not
inspected), and every finding must carry `file:line` evidence or a falsifiable
check. Launch details, the diagnostic rules and failure handling are in
`references/safety.md`.

### 4. Adjudicate

Read every finding yourself, and fill `references/adjudication_template.md`.

- Drop a finding that has no falsifiable check.
- Never renumber IDs (`G-B-01`, `R-E-03`). Keep every row, including dropped
  ones, so that the record shows what was cleared.
- Keep **verification** (`confirmed` / `refuted` / `unresolved`) separate from
  **disposition** (`fix` / `accept-risk` / `defer` / `user-decision`). A
  confirmed finding may be knowingly accepted as a limitation.
- Accept by evidence, never by vote. One verified finding outranks an
  unverified finding raised by both reviewers.
- Re-run every reviewer-written diagnostic before relying on it.

### 5. Advisor — autonomous sessions only

Before acting, send the frozen findings, your proposed disposition for each
with reasons, and the checks already run to the advisor. The advisor must be
from a family other than the main agent:

```bash
bash $L gpt    advise "$REVIEW_SCRATCH/advisor_question.md" "$REVIEW_SCRATCH/advice.md" high   # Claude main agent
bash $L claude advise "$REVIEW_SCRATCH/advisor_question.md" "$REVIEW_SCRATCH/advice.md" high   # GPT main agent
```

A Claude main agent may instead use its `advisor` agent, which runs the same
command. The advisor argues and never decides. It may not overturn a finding
on its own authority; only a check that you then run can do that. Record the
exchange under *Consultation*, and use at most three exchanges. If the
disagreement remains, record both positions and park the item for the user.

### 6. Act

- **G1:** return any proposed plan amendment to `research-workflow`. An already approved
  plan changes only on the researcher's ruling, recorded in its plan-amendments section.
- **G2:** fix the code. After any `BLOCKER` fix, one reviewer receives only the
  accepted findings and the fix diff (a re-gate). Escalate to a full gate if
  the fix changes the plan or the protocol. When the unit is already `RUN_READY`
  or `RUNNING`, the fix is a re-implementation under `research-workflow`: a
  `reimpl/NN_<slug>.md` file, new verification, and a rewritten reviewer's guide.
- **G3:** write the findings and limitations in the durable gate record, then stop for
  the researcher. Return any proposed correction of `RESULTS.md` to the harvester and
  `experiment-record`; do not edit another skill's record from this gate.

A disposition of `fix` with no fix, or proceeding past an unresolved
`BLOCKER`, is a protocol violation.

## Verdict fields

```
gate_status   PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
```

**Minimum evidence.** G1: objective, complete plan, decision rule, primary
control, compute limits, record index. G2: approved plan, complete
implementation including untracked files, launch path, configuration. G3:
frozen plan, code identity, actual arguments, expected cells, raw results,
written record. A missing minimum item gives `INSUFFICIENT_CONTEXT`.

## Research-workflow handoff

When `research-workflow` invokes a gate, it passes `unit_id`, the gate, the
lifecycle state, the profile and compatibility paths with their sha256, and the
canonical plan, code, run-manifest, raw-result and record paths. A path that
does not apply is marked not applicable. A required path that is missing or
ambiguous yields `INSUFFICIENT_CONTEXT`; do not search for a replacement.

The workflow maps `gate_status` to `reviews[].status` without changing the verdict.
If the result is `INSUFFICIENT_CONTEXT`, preserve that result in the gate record and
set the workflow blocker to the missing context. The current task schema accepts only
`PASS`, `PASS_WITH_FINDINGS` and `BLOCKED` in `reviews[].status`, so do not invent a
replacement verdict or insert an invalid entry.

Return exactly:

```
unit_id       <unchanged input value>
gate_status   PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
record_path   <canonical durable gate record path>
```

Do not change workflow task state, and do not copy gate policy into the handoff.

## The record and the report

Write the record as `<gate>_<topic>_YYYY_MM_DD.md` in the folder that already
holds the repository's gate records. In the pipe project that folder is
`<track>/plan_docs/reviews/`; in ESDM it is `plan_docs/<plan folder>/reviews/`.
For a research unit, `research-workflow` passes this path in the handoff and
stores it in `reviews[].record_path`. When the repository has no gate records
yet, use `plan_docs/reviews/`. The record carries
the commit, the manifest hash, which reviewer raised each finding, and the
`file:line` behind every ruling. Raw reviewer outputs stay in
`$REVIEW_SCRATCH`.

The report to the user contains **at most five findings**, ranked by harm. Write
one bullet per finding: what breaks, what it costs, and one recommendation
(fix, accept or ignore) with a half-sentence reason. Use no severity codes and
no finding IDs in the chat. If nothing real was found, say so in one sentence.
Then give the record path, and say which reviewers ran and which were skipped.

## Known weaknesses

- **The login-node protection for reviewers is a PATH stub.** It stops a
  careless `python3`, but an absolute path such as `/usr/bin/python3` would
  still run. The Claude reviewer is also covered by the guard hook; the GPT
  reviewer is not.
- **The repository is protected by detection, not prevention**, during
  exploration. The integrity check voids the gate after the fact.
- **A reviewer's diagnostic can be wrong** and still look convincing. Re-running
  it is mandatory.
- **Reviewer jobs compete with experiments** for the per-user job limit of the
  queue. Check `qstat` before a reviewer submits anything.

## Style

Follow `response-readability` for every response in this session.
