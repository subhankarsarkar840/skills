---
name: review-gate
description: Run the multi-reviewer gate at a plan, code, or results checkpoint, then adjudicate the findings into a durable record. Mode decides who adjudicates — unattended (main agent, after a required advisor consultation) or attended (the user). Roster size is separate and scales with the GPU-hours at risk, from self-review under 10 to the full three-family roster above 500. INVOKE ONLY WHEN THE USER EXPLICITLY ASKS FOR A GATE, A REVIEW, OR THIS SKILL BY NAME. Never load it on your own initiative — not before qsub, not before writing code, not after a wave of results — and never for a refactor, a parameter change, a re-run of an existing experiment, or any other incremental change. Cost alone is never the trigger.
allowed-tools: [Read, Glob, Grep, Bash, Agent]
---

# The review gate

Fable 5 / Opus 5 writes the plan, writes the code, launches it, reads its own
logs, and writes the revival plan. That is a closed loop with no independent
error signal. This skill is the error signal.

Operational mechanics — the sandbox, PBS diagnostics, pre-flight, integrity
checks, reviewer-failure handling — are in `references/safety.md`. Read it
before launching anything. This file is the workflow and the invariants.

## When this skill runs — user-invoked only

**The gate is optional, and only the user starts it.** An agent never loads this
skill on its own initiative. There is no automatic trigger: not a `qsub`, not a
GPU-hour threshold, not a finished implementation, not a wave of results. If the
user has not asked for a gate, a review, or this skill by name, the work proceeds
without one and the agent does not offer to run it either.

**What the gate is for: a large implementation built from scratch.** A new
trainer, a new physics-loss subsystem, a new campaign controller, a new
experiment protocol — work with enough novel surface that a second model family
can plausibly find something the author cannot see.

**What it is not for**, and where offering it is itself the mistake:

- a refactor, a rename, a readability pass;
- a parameter, weight, grid, or hyperparameter change;
- re-running an existing experiment with a corrected setting;
- a new submit script built from a proven template;
- a bug fix in code that already ran;
- anything the user framed as small, quick, or incremental.

Cost is not the trigger. A 200-GPU-hour re-run of a script that has already run
correctly does not earn a gate; a from-scratch implementation does, if the user
asks for one. The old ladder below sizes the *roster* once a gate has been
requested — it never decides *whether* one happens.

## Three gates, three contracts

| Gate | Contract | Central question |
| --- | --- | --- |
| **G1** | objective ↔ plan | If implemented exactly as written and run without bugs, would this plan produce evidence capable of answering the research question? |
| **G2** | approved plan ↔ code | Does this exact code implement the G1-approved plan faithfully, without bugs or choices that invalidate the intended measurement? |
| **G3** | plan + code ↔ run + record | Did the executed experiment correspond to the approved plan and code, and does the written record faithfully represent the complete raw evidence? |

A defect found late sends work backward. G2 may return `REVISE_PLAN` — an
implementation often exposes a plan defect rather than a coding one, and a plan
ambiguity ("normalize targets consistently", with no statement of whether
statistics come from train-only data) must not be resolved silently in code.

## Two modes — who rules

The mode decides **who adjudicates**, and nothing else. It maps onto the autonomy
rule already in the global contract: **unattended mode runs only in a session
the user explicitly made autonomous.** Everything else is attended. Task size,
user silence, and expected runtime are never permission to pick unattended.

| | **Unattended** | **Attended** |
| --- | --- | --- |
| When | explicit autonomous session | default — user present and guiding |
| Who rules | main agent, after a **required** `advisor` consultation | **the user** |
| Unresolved `BLOCKER` | see the blocking rules below | always stops for the user |

**How many reviewers run is a separate question** — see the ladder below. These
two used to be one dial, which meant an attended 500-GPU-hour wave got a single
reviewer while an unattended one-GPU-hour check got three. Both were wrong, in
opposite directions.

## Roster size — scales with the compute at risk

Three reviewers on a run costing a GPU-hour is theatre; one reviewer on a
500-GPU-hour wave is negligence. Size the roster by what is at stake, not by who
is in the room.

| GPU-hours at risk | G1 | G2 (pre-`qsub`) | G3 |
| --- | --- | --- | --- |
| < 10 | skip | mechanical validation + self-review | record, then park |
| 10–100 | skip if the plan was reviewed once | one external reviewer | record, then park |
| 100–500 | one external reviewer | two model families | record, then park |
| > 500 | full roster + advisor | full roster + advisor | record, then park |

**"GPU-hours at risk" is what the gate protects** — the compute that is wasted if
the defect this gate would have caught goes through. For G2 that is the wave
about to be submitted. For G1 it is every wave the plan authorises, which is why
a cheap first stage of an expensive plan still sits high on the ladder.

**Below the full roster, pick reviewers in this order:** the GPT external via
`external-explorer` — gpt-5.6-terra by default, sol only for a critical review,
per "Which GPT model, at which reasoning effort" below — then `repo-reviewer` as
the second family, kimi-k3 third. "Full roster" is all three, one per family.

**The G3 column is about the verdict, not the roster.** Whatever roster ran,
interpretation is the user's at every scale — see the blocking rules below for
what an unattended agent may still settle itself. An unattended campaign may
choose branches, retry runs and fix its own plumbing; it does not decide what the
numbers showed.

Two things the ladder is not. It is a **floor**, so the user may always ask for a
bigger roster, and an attended gate keeps attended adjudication when they do. And
a reduced roster is a **trade, not a saving**: one reviewer finds less than three,
so say so explicitly when reporting any gate that ran below the full roster.

**Tier 3 re-gate applies in both modes:** after any `BLOCKER` fix, including a
G1 plan revision, one reviewer receives only the accepted findings, the required
actions, and the fix diff. It escalates back to a full gate if the fix changes
the plan, touches a new load-bearing subsystem, alters the protocol, reveals a
new blocker, or turns the remedy into a new experiment.

## Reviewers

| Reviewer | Agent | Model | Enters at |
| --- | --- | --- | --- |
| G | `external-explorer` | gpt-5.6-terra or gpt-5.6-sol via `codex` — see below | the single external — always first in |
| R | `repo-reviewer` | Opus | second model family |
| K | `external-explorer` | kimi-k3 via `kimi` | full roster only |

One reviewer per model family. Three families at three reviewers is the most
independence per token available — a second Opus adds cost and latency without
adding a prior.

### Which GPT model, at which reasoning effort

**Default: gpt-5.6-terra at high.** Every ordinary review starts here — an
incremental change, a submit script, a config or plumbing check, anything the
user called easy. Terra at high is the cheap workhorse and handles most of what
this gate ever sees.

**Critical review: gpt-5.6-sol at medium, or high.** Reserve sol for a review
that genuinely matters — a from-scratch subsystem, a physics kernel, a result
whose correctness the project rests on. **Medium is the normal sol setting.**

**Use sol at high with caution on hard review tasks.** A hard task at high burns
a lot for an answer that is often no better than medium's — reach for it only
when medium has already run and visibly under-read the problem, and say in the
record why the step up was needed.

**Never run gpt-5.6-sol at extra-high, max, or ultra.** Those tiers are very
expensive and are not available to this gate at any severity. If a question
seems to need them, the honest move is to narrow the question, not to raise the
tier.

| Situation | Model | Effort |
| --- | --- | --- |
| ordinary / easy review — the default | gpt-5.6-terra | high |
| critical review | gpt-5.6-sol | medium |
| critical, and medium demonstrably under-read it | gpt-5.6-sol | high — with caution, justify it |
| anything | gpt-5.6-sol | **never** xhigh / max / ultra |

### When a reviewer is out of quota

`external-explorer` returns `EXHAUSTED — <message>` when a CLI reports *rate
limit exhausted*, *out of usage credits*, *usage limits exhausted*, or any near
variant. **The main agent skips that reviewer automatically and carries on with
whoever is left.** Do not retry it, do not wait for the window to reset, and do
not stop to ask — an exhausted account is a fact about billing, not a finding
about the code.

**If both the GPT external and kimi are exhausted, run the review with a fresh
Claude agent instead.** Dispatch `repo-reviewer` with cold context — it explores
the real repository and answers the same checklist — and treat its output as the
gate's findings. A single-family gate is weaker than a cross-family one, so say
so plainly in the report: one reviewer, same model family as the author, and
therefore correlated blind spots.

Report it the same way as any other review: **the top five findings only**, in
simple, plain, ADHD-friendly language — short bullets, point first, no jargon, no
severity codes, one half-sentence recommendation each. Name which reviewers were
skipped and why in one line, so the record shows the gate ran short.

All reviewers answer the same checklist. **No fixed model-to-role assignments** —
there is no measured evidence that any model is reliably better at a category,
and advertising a specialty makes a reviewer skip defects outside it. Each gets a
rotated *emphasis*, never an exclusive territory: history and baselines / data,
splits and training path / evaluation, checkpointing and provenance. Emphases
overlap on purpose, because defects live on boundaries — a parser default
interacting with checkpoint selection belongs to nobody's segment.

**Reviewers may write diagnostics, but nothing executes on a login node.**
Writing a script is a login-node activity; running it is a PBS job on a compute
node, and in the exploration pass every reviewer submits its own.
`references/safety.md` is the whole procedure.

## Sequence

```
manifest → blind pass (G1 only) → FREEZE → exploration
        → FREEZE → adjudication → consultation → act
```

### 1. Build the manifest

```bash
export REVIEW_SCRATCH=$(mktemp -d /tmp/review-gate.XXXXXX)
bash ~/skills/review-gate/scripts/review_manifest.sh <g1|g2|g3>:<blind|explore> "$REVIEW_SCRATCH/manifest.md" <inputs...>
```

`$REVIEW_SCRATCH` is the one scratch variable. Everything — manifests, frozen
findings, diagnostics, transcripts — lives under it.

The large curated packet is **retired**. The 2026-07-31 G1 pilot is why: its
packet held the plan and the source prompt only, while the G1 checklist asks
which recorded failure predicts a failure the plan does not guard against — a
question about history, with no history supplied. All three reviewers inferred a
KIP under-training confound that the record refutes. Push-based curation fails
when the curator is the author under review.

So the manifest carries pointers, the commit and dirty-tree state, the
checklist, and **an index of every record under `plan_docs/`** so a reviewer can
pull whatever bears on the gate. The author selects nothing. Only the blind pass
inlines material, because it has no repository to read.

Never put your own reasoning, preferred answer, or expected conclusion into it.
Reviewers must be unable to agree with you — only with the evidence.

### 2. Blind pass — G1 only

Every reviewer first reads the objective and plan **with no repository mounted**,
and answers the G1 checklist. The sandbox replaces the repo with an empty
directory, so this is a boundary rather than an instruction. Findings are frozen
before exploration begins.

The reason is anchoring: a reviewer immersed in code stops noticing what the
plan failed to say. In the pilot the blind pass surfaced a threshold concern —
that the health gate may sit inside the reference noise floor, excluding every
architecture — by arithmetic on the plan's own numbers. **That check has not
been executed**; it is a load-bearing concern awaiting verification, not a
confirmed defect. It is still the kind of finding only a blind reading produces.

**G2 has no blind pass.** Reviewing a diff without its surrounding code produces
speculation the exploration pass then deletes; the manifest builder refuses to
build `g2:blind`.

**G3 keeps the two-envelope structure**, which is not about agreement at all.
Envelope A is the frozen decision rule, expected matrix, actual arguments, raw
results and terminal status — **not** the write-up. The reviewer recomputes the
verdict independently. Only then does Envelope B reveal the harvested document,
and the review becomes a reconciliation of two independently derived answers
rather than a check of mine. Build them as two manifests, in that order.

### 3. Exploration

Every reviewer explores the real repository. Dispatch in parallel. No reviewer
sees another's findings.

Each completes the gate's **common end-to-end traversal** (routes are in
`repo-reviewer.md` and repeated in each gate prompt), then its emphasis, then a
small discretionary allowance. **Every reviewer returns an explicit *areas
inspected / not inspected* table.** An area nobody opened is not a clean area.

Every finding carries `file:line` evidence or a falsifiable check. A finding
with neither is a hypothesis for the adjudicator, not a defect.

### 4. Freeze, then adjudicate

Fill `references/adjudication_template.md`. Rules:

- Drop any finding with no falsifiable check.
- **Never renumber IDs** (`R-E-03`, `G-B-01`, `K-E-02`). Preserve every original
  row, including dropped ones — the author needs to know what was cleared.
- Cluster rows by underlying issue; never merge them into one row.
- **Verification and disposition are separate.** Verification is
  `confirmed` / `refuted` / `unresolved` — what the evidence says. Disposition is
  `fix` / `accept-risk` / `defer` / `user-decision` — what we do about it. A
  confirmed `MAJOR` may be consciously accepted as a stated limitation; that is
  a legitimate disposition, not a rejection, and pretending the finding is false
  is the thing to avoid.
- **Acceptance is by evidence, never by vote.** A verified finding from one
  reviewer outranks an unverified finding raised by all three. The pilot dropped
  a unanimous `BLOCKER` on verified evidence; that is the rule working.
- **Re-run every reviewer-written diagnostic before relying on it.** A script the
  reviewer wrote is an artifact to check, not a result to trust.
- `agreement_count` is **descriptive metadata only** — it orders which checks to
  run first and nothing else. It never sets severity and never settles a ruling.
  Record the mode, since attended caps it at 1.
- **Recursive subagents never count as independent reviewers.** Four children of
  one codex parent is one source, not four.
- Write an explicit verification and disposition **with a reason** for every row.
- Run the cheap read-only checks before ruling.

### 5. Consult the advisor

The `advisor` agent is gpt-5.6-sol; its full contract is in
`.claude/agents/advisor.md`. Pick its reasoning effort per question — `medium`
for a bounded factual question, `high` for everything else, including a gate
adjudication and a plan of record. **Never `xhigh`, `max`, or `ultra`:** the
same cost rule that governs reviewer G governs the advisor, and the agent
refuses to launch above `high`.

**Unattended: required, once, before acting.** The user is not there, so the
adjudication goes in front of another model family first. Send the frozen
findings, the proposed disposition for each with reasons, the checks already run,
and the question — written before it is sent.

- Max 3 exchanges, questions composed before the reply is read, so the dialogue
  cannot drift into hunting for agreement.
- The advisor may argue against any ruling. It **may not** overturn a reviewer's
  row on its own authority — only evidence does that, meaning a check the main
  agent then runs.
- Logged verbatim under *Consultation*. A ruling it changed must name the
  argument that changed it.
- **The advisor is not a reviewer and never enters `agreement_count`.** It is the
  same model as reviewer G, so its agreement with G is one source speaking twice.
  Where it endorses a G row, say so explicitly.
- If 3 exchanges do not settle it, **the disagreement is the finding** — record
  both positions and park it.

**Attended: optional, never a substitute for the user.** Present its answer as
input, never as the verdict.

Outside this gate the advisor is available on demand, unlimited and never
required. The bar is *unsure*, not *could ask* — every call stalls the work, and
if repository evidence already determines the answer, run the check instead.

### 6. Act — the loop only closes here

**Proceeding past an unresolved blocker, or ignoring a recorded disposition, is
a protocol violation.** A confirmed finding may be knowingly accepted as a
limitation; what may not happen is a disposition of `fix` with no fix.

- **G1** → revise the plan in place, note it in the plan's changelog, before code.
- **G2** → fix the code; Tier-3 re-gate after any blocker fix.
- **G3** → accepted rows become the record's "Not verified" section; contaminated
  or missing cells do not enter the record until re-driven.

**Attended:** report each row with a recommended adopt / do-not-adopt and the
reason, then wait. The user gives the verdict. Only then act.

## Verdict fields

Three independent fields, per `references/response_schema.md`:

```
gate_status   PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
```

## Research-workflow handoff

When `research-workflow` invokes a gate, accept one bounded handoff containing:

- `unit_id`, gate name, lifecycle state, and allowed transition;
- exact `repository_profile_path`, `repository_profile_sha256`,
  `compatibility_manifest_path`, and `compatibility_manifest_sha256`;
- canonical plan path and plan hash;
- canonical code paths plus commit, diff, or tree-state evidence;
- canonical run-manifest and provenance paths;
- canonical raw-result and harvested-record paths;
- the allowed actions and stop condition.

A path that does not apply to the requested gate must be explicitly marked as not
applicable. A required missing or ambiguous path yields `INSUFFICIENT_CONTEXT`; do not
search for a replacement authority or silently select a duplicate record.

Apply the existing gate contract, mode, roster, blocking rules, and evidence thresholds
without modification. Return this handoff to `research-workflow`:

```
unit_id       <unchanged input value>
gate_status   PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
record_path   <canonical durable gate record path>
```

Do not change workflow task state, interpret another skill's record, or copy gate policy
into the handoff.

### Blocking rules

**Attended.** An unresolved `BLOCKER` stops the next step until the user rules.
`MAJOR` and `MINOR` are advisory — record and proceed.

**Unattended.** The user is not there to rule, so it splits by what kind of
question the blocker is:

- **Factual** — a file that does not exist, an argument mismatch, a missing cell,
  an arithmetic error, a conformance failure. The main agent adjudicates, fixes,
  and proceeds.
- **Scientific** — `failure_class: INTERPRETATION`, a change to the estimand, a
  decision about which comparison is the headline, whether a limitation defeats
  the intended claim. **The agent does not settle these.** Both readings go in
  the record with neither marked preferred, that branch parks, and every other
  piece of work that does not depend on it continues. The parked question is the
  first thing reported when the user returns.

I may adjudicate file existence, argument mismatches, missing cells, arithmetic,
and whether a check supports a finding. I must not unilaterally settle a genuine
scientific disagreement about what a result means while my own interpretation is
what is under review — in either mode.

## Minimum vs target evidence

Missing **target** evidence does not stop today's gate; it becomes a documented
limitation, or `INSUFFICIENT_CONTEXT` if it could change the verdict.

**Hard minimum.** G1: objective, complete plan, decision rule, primary control,
compute constraints, the record index. G2: G1-approved plan and adjudication,
complete implementation *including untracked files*, actual launch path,
configuration and defaults. G3: frozen plan and decision rule, code identity,
actual arguments, expected cells, raw results, harvested document, explicit
declaration of what is missing.

**Target.** Campaign manifest, commit and artifact hashes, `.success`/`.failed`
markers, saved resolved configuration, shard manifests, per-run provenance,
environment snapshot, automatic completeness matrix. Once provenance capture
exists, its absence becomes a blocker for **new** runs.

## Where the record goes

```
plan_docs/<track_plan_dir>/reviews/<gate>_<topic>_YYYY_MM_DD.md
```

There is no frozen packet to archive, so the record carries the evidence itself:
the commit, the manifest hash, and the `file:line` cited in every ruling.
Reproducing a reviewer's search order does not matter; reproducing the repository
state and the evidence behind each ruling does.

### Reporting to the user — five findings, plainly written

**The GPT reviewer's output is raw material, not a report.** The main agent reads
every finding it returns, checks them, and then writes something a tired human
can act on. A dump of the reviewer's tables is a failure of this step, however
well formatted the tables are.

Report **at most the top five findings**, ranked by what would actually hurt.
Everything else goes in the record file, not in the chat.

Write them for a reader who is tired, distracted, and deciding whether to act:

- one finding per bullet, the point first, in ordinary words;
- say what breaks and what it costs — not the reviewer's category taxonomy;
- no severity codes, no finding IDs, no reviewer jargon in the chat text;
- one line of recommendation per finding: fix it, accept it, or ignore it, and
  why in half a sentence;
- if nothing real was found, say exactly that in one sentence and stop.

Then give the path to the full record, the mode, and — when the roster ran below
full — the fact that fewer reviewers found less. Raw transcripts stay in
`$REVIEW_SCRATCH`, never in progressive context.

**Record per-reviewer attribution every time** — which reviewer produced which
finding, and which produced dropped rows. This is how the roster gets evaluated
over time, and there is not yet enough data to draw any conclusion from it.

## Known weaknesses

- **The reviewers run on a login node.** That is allowed: a reviewer is an
  agent, and agents on a login node are fine — what is banned is executing a
  job there, which the interpreter shim and the PBS route exist to prevent.
  The old justification "compute nodes are air-gapped" was wrong and was
  corrected on 2026-08-06; compute nodes do reach the proxy. The reviewers
  still run on the login node because a review session is long-lived
  interactive work, and holding a PBS allocation for its whole duration would
  spend a queue slot that a live experiment needs.
- **`repo-reviewer` is not sandboxed.** A Claude subagent cannot be wrapped in
  bubblewrap, so its no-mutation guarantee is instruction plus the integrity
  bracket — detection, not prevention. The externals are better contained than
  the internal reviewer.
- **The exploration pass is not contained.** Bubblewrap and PBS cannot coexist —
  setuid auth helpers are ignored in an unprivileged user namespace — so
  exploration runs unwrapped to keep `qsub`. During it the repository is
  protected only by the integrity bracket, and kimi, which has no sandbox flag
  of its own, is held by instructions alone. The blind pass is the phase that
  gets real isolation, because it is the phase that needs it and pays nothing.
- **Interpreter shadowing is a PATH shim, not a mount.** An absolute path to the
  real interpreter still works, because a bind of the host `/usr/bin` keeps its
  permissions and cannot be written over unprivileged. It stops the careless
  call, not a determined one — the guard hook is what properly covers Claude
  agents.
- **The sandbox breaks codex's own hooks.** They run inside it, so the
  MathRender `Stop` hook cannot launch `python3` and LaTeX does not render
  during a review. Harmless, but it looks like a fault the first time.
- **A reviewer's diagnostic can be subtly wrong** and now carries the authority
  of a number. Re-running it is mandatory precisely because a plausible wrong
  number is more persuasive than a plausible wrong sentence.
- **Reviewer jobs compete with experiments** for the 10-running / 20-queued
  account cap. The queue check before submitting is a real constraint.
- **One data point.** The pilot was a single gate that did not run as designed —
  its own record notes the blind reviewers were instruction-blind rather than
  tool-blind, and none of its proposed checks were executed. Nothing about
  reviewer-class performance is established yet.
- **The G3 two-envelope now has a builder but no test.** It is two sequential
  manifests by convention; nothing enforces that Envelope B is withheld until A
  is answered.
- **Log truncation can hide a mid-run failure.** A G3 review must request a
  health scan explicitly rather than trusting an excerpt.

## Style

Follow `response-readability` for every response in this session.
