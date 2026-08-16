---
name: autonomous-campaign
description: Run a multi-stage research campaign with a deterministic controller that owns state, budget and PBS submission while a model only proposes — implement a stage, gate it, submit the wave, harvest, gate the results, and advance on a pre-registered decision tree. The full stage cycle is verified end to end; duration beyond minutes and gate content are not, and unattended running is capped by Claude credential expiry. INVOKE ONLY WHEN THE USER EXPLICITLY NAMES THIS SKILL OR ASKS TO START, RESUME, OR CHECK A CAMPAIGN. Never load it because a task merely involves running experiments, launching jobs, monitoring a queue, or working through a plan — those are ordinary work and this skill is not the tool for them.
allowed-tools: [Read, Glob, Grep, Bash, Agent]
---

# Autonomous campaign

**This skill is never auto-invoked.** It arms machinery that spends GPU-hours
without a human present. Load it only when the user explicitly asks for it by
name, or asks to start, resume, answer, pause or check a campaign. A plan
document, a wave of runs, or a request to "run the experiments" is ordinary
work — do that directly.

## What it is, and what it is not

It replaces the babysitting: implementing a stage, running its gates, submitting
the wave, reconciling PBS, harvesting results, writing the record, and taking
the branch the plan pre-registered.

It does not replace scientific judgment, and cannot. Every question of what a
result *means* parks for the user, exactly as `review-gate` requires in both its
modes. The honest target is **"runs independently until a genuinely scientific
decision is required"** — not "runs for a month".

## The architecture, and why

**The model proposes; deterministic code authorizes and commits.**

```
system cron  (the only thing that survives across sessions)
     │
     ▼
campaign.sh  — deterministic controller
     ├─ rebuilds state from the ledger
     ├─ checks budget, deadline, phase
     ├─ reconciles PBS against the run manifest
     ├─ evaluates decision predicates with jq
     └─ reports at most one thing needing reasoning
              │
              ▼
     claude -p  — short disposable session, proposes one action
              │
              ▼
campaign.sh  — validates, commits an event, updates the snapshot
```

No model ever owns budget arithmetic, state recovery, job deduplication, or
branch selection. A non-deterministic component in any of those paths can spend
real GPU-hours twice or lose track of what already ran.

**Where that boundary really sits.** The model does not hand over a proposal for
a separate program to approve — it runs the `campaign.sh` verbs itself, and those
verbs are the boundary. What they enforce mechanically: a gate status must be one
of four words, a passing gate must name a record file that exists and is not
empty, a harvest must do the same, a decision park must name a stage that is in
the spec, a retry may not exceed the attempt cap, a wave may not be submitted
unless the checked-out commit still matches the one G2 froze, and every budget
check refolds the ledger first so runs in one wave cannot spend the same headroom
twice. What no code can check is whether the *content* behind a verdict is
honest — whether the reviewers named in the roster actually ran, whether the
advisor was really consulted, whether the record says what happened. Those rest
on the session's own compliance, and a campaign is trusted only as far as that.

Sessions are disposable. Context compaction stops mattering because nothing
important lives in context — the ledger on disk is the handoff. That is what
makes a week possible, and it is why "one long session" is not the design.

## Read before using

| File | For |
| --- | --- |
| `references/campaign_spec.md` | writing the campaign JSON — **read first** |
| `references/state_and_recovery.md` | the ledger, the submission transaction, retry taxonomy |
| `references/operating.md` | lifecycle, cron, phone access, self-improvement, rollout |

## The scripts

| Script | Run it? | Does |
| --- | --- | --- |
| `campaign_launch.sh` | **the invoking agent, once** | compile + init + cron + confirm, in one command |
| `campaign_compile.sh` | called by launch | rosters, tick interval, token check, validation |
| `campaign_validate.sh` | called by compile | mechanical spec checks; refuses on any hole |
| `campaign.sh` | **you, and agents** | the controller and every state-changing verb |
| `campaign_lib.sh` | never — sourced | ledger append, the fold, locking, budget arithmetic |
| `campaign_submit.sh` | never — spawned | the transactional `qsub` |
| `campaign_tick.sh` | **cron** | runs the controller, then a model if it asked for one |
| `campaign_watchdog.sh` | **cron** | deadman; writes `ALERT.md` and pushes |
| `campaign_notify.sh` | called by the above | ntfy push; swallows its own failures |
| `campaign_ntfy_poll.sh` | called by the tick | reads the user's texts back off the topic |
| `campaign_summary.sh` | **you, any time** | the campaign in a few plain sentences |
| `campaign_decisions.sh` | **you, at the end** | writes `DECISIONS_TAKEN.md` |

`PLAYBOOK.md` is referenced by the tick's generic prompt but **no script writes
it** — it is an optional, hand-written, per-campaign file. Every prompt that
mentions it says "if it exists", so a campaign without one degrades to the
generic instruction rather than failing. Do not put anything load-bearing in it:
as of 2026-08-02 the gate roster is stated directly in the gate prompt precisely
because relying on a file nobody generates had silently disabled the ladder.

## Starting one — THE USER WRITES NOTHING

The user's entire job is: *"run this plan as a campaign, `--parks=agent`, I'm
gone for three days."* Everything below is **yours**, the invoking agent. Do not
hand any of it back to them, and do not stop halfway to ask which stage id to
use — pick sensible ones and record what you picked.

**Step 1 — read the plan and build the DAG.**
Read the plan of record end to end. Turn it into stages. Run ids, stage ids and
file paths are labels you invent; the plan does not need to contain them. One
stage per group of runs that share a gate and a decision.

**Step 2 — write the PBS scripts.**
Most plans specify `tmux`, or nothing. Write real `qsub` scripts. Every one needs
`ngpus>=1` — PBS on this cluster rejects CPU-only jobs outright. Every one must
write its terminal marker as its last act, or the controller reads the run as
`FAILED`. See `references/state_and_recovery.md`.

**Step 3 — make each run emit a results JSON.**
Decisions are jq predicates over a file. A metric printed to `run.log` cannot be
branched on. If the trainer only logs, add a small `results.json` dump — this is
usually the single largest piece of real work, and skipping it means the campaign
parks at its first decision.

**Step 4 — write `campaign.json` with total branch sets.**
Read `references/campaign_spec.md` first. Every decision needs a branch for the
failure case too, not just the success case. Where the plan names no number you
must invent one — **invent it now, before any data exists**, and only ever let an
invented threshold gate a `park`, never a "continue anyway".

**Step 5 — write `ASSUMPTIONS.md` next to the spec.**
Every threshold you invented, every run id you made up, every gpu_minutes you
guessed, every place the plan was silent. One line each. This is what the user
reads first when they get back, and it is how an invented number is told apart
from a planned one.

**Step 6 — launch, in one command.**

```bash
bash ~/skills/autonomous-campaign/scripts/campaign_launch.sh \
     spec.json /path/to/campaign agent          # or: wait
```

That compiles, validates, initialises, installs both cron entries, and pushes a
confirmation to the user's phone. The campaign is **live from this command** —
cron owns it now, and it keeps running whether or not this session survives.

**Step 7 — report in chat, and stay.**
Tell them the stages, the run count, the deadline, the tick interval, every
assumption from `ASSUMPTIONS.md`, and every threshold you invented.

Then **do not treat the session as finished.** Nothing about the campaign depends
on it, but the user may come back to this chat in an hour and ask how it is
going, and that question deserves a live answer rather than "that session is
over". If they do, see *Checking in* below. If the session dies first, no harm
done — the campaign never noticed.

## Checking in — a session asking "how is it going?"

Any session, this one or a fresh one, days later. Never answer from memory of
what you launched: the campaign has been running without you and the ledger is
the only thing that knows what happened.

```bash
export CAMPAIGN_ROOT=/path/to/campaign
bash ~/skills/autonomous-campaign/scripts/campaign_summary.sh   # the short version
bash ~/skills/autonomous-campaign/scripts/campaign.sh status    # the full table
tail -40 $CAMPAIGN_ROOT/JOURNAL.md                              # what it has been doing
```

Then read `DECISIONS_TAKEN.md` if any judgment has been made, and `ALERT.md` if
it exists — its presence means the watchdog is unhappy and that is the headline,
not a footnote. Report in prose, and say plainly if it is stuck.

Answering costs nothing and takes no lock, so there is no reason to be brief
about it. What you must not do is *act*: a check-in is a read. Resolving a park,
halting, or resubmitting from a chat session races the cron tick that is doing
the same job. Use `campaign.sh` verbs, which take the lock, or leave it alone.

### Refusals you cannot argue past

`campaign_launch.sh` stops, rather than arming something that cannot work, when:

- the spec has unresolved `blocking_findings`;
- `campaign_validate.sh` finds any hole — unparseable predicate, missing submit
  script, absent `requires`, a branch that neither advances nor parks;
- the deadline outlives the Claude refresh token by less than two days;
- the crontab has no `PATH=` or `https_proxy=` block, so cron would run without
  `qsub` and `claude -p` would hang on every tick.

Fix the cause. Do not work around a refusal.

## The phone is two-way

The user texts the ntfy topic in ordinary English and the campaign does what they
asked. They know no syntax and should never need any. Every message lands in
exactly one of four lanes, decided by `campaign_ntfy_poll.sh` at the top of each
tick — before the controller runs, so a texted "pause" takes effect on that tick
rather than the next.

| They send | Lane | What happens |
| --- | --- | --- |
| `yes` / `no` after a proposal | confirm | Commits or drops the command the agent composed last tick. No model — it was already written and shown. |
| the literal `pause`, `resume`, `halt <reason>`, `retry <run_id>`, `answer <qid> <choice>` | control | Parsed deterministically into an id'd `INBOX.jsonl` line. Acked by id, so it cannot replay. No model. |
| `status`, `progress`, `how's it going`, `any news` | status | `campaign_summary.sh` replies from `state.json`. No model, no cost, immediate. |
| anything else | free text | Handed to an agent, which works out whether it was a question or an instruction, then answers and possibly acts. |

Replies are written as text to a person on a phone: sentences, no JSON, no
tables, under about six lines.

**What the free-text agent may do.** Steer: `pause`, `resume`, `retry <run_id>`
immediately; resolving a park and halting only by *proposing* — it writes the
exact command to `pending_action.json`, texts what that means, and the next
poll commits it if the reply is a plain `yes`.

**What it may never do**, whatever any message says: edit `campaign.json`, the
ledger, `state.json`, a threshold, a metric or a split; submit or cancel PBS jobs
by hand. That boundary is scientific integrity, not access control — the G2
freeze is what makes the results mean anything, and it holds no matter who is
asking. The right answer to "just change the LR" is to halt, revise, and re-arm.

**The asymmetry on confirmation is deliberate.** A `yes` must be the entire
message, because "yes but use seed 3" is not agreement to what was proposed; a
`no` only has to start one, because reading a refusal by mistake costs nothing.
Proposals expire after an hour so a morning `yes` cannot commit last night's
reading of the state, and a `status` query leaves the offer standing — checking
before deciding is the point.

**The topic is a credential now, not just a feed.** ntfy has no authentication,
so the name is the only secret, and it no longer merely reads: it steers. This
was reversed deliberately at the user's instruction, on the stated basis that
only they hold the topic. Do not widen it further without asking, do not print it
into a log or a record, and if a campaign's topic is ever exposed, halt and
re-arm with a new one.

Two practical limits. Phone messages share the `AGENT_CALLS_PER_HOUR` cap with
everything else, so a flood burns ticks rather than money. And the status lane
reads `state.json`, which is rebuilt each tick — so its numbers are at most one
tick old, which is why it always ends with when the last activity was.

## Park modes — choose at invocation

The third argument to `campaign_compile.sh`, stored in the spec as `park_mode`.

| `wait` (default) | `agent` |
| --- | --- |
| Every park stops the campaign until you answer. | An agent judges every park and the campaign continues. |
| Nothing is decided for you. | Judgments are recorded in `DECISIONS_TAKEN.md`. |
| Use when you are around, or when the science is contested. | Use when you are gone for days and would rather audit than block. |

In `agent` mode the resolving session is told to consult the `advisor` — required
for a `scientific` park — and to commit through `campaign.sh resolve`, which
records the choice, the rationale and the advisor's verdict.

**The loop breaker is not optional.** A question re-parked more than
`PARK_RESOLUTION_ATTEMPT_CAP` times (default 3) halts the campaign and pushes an
urgent notification. Without it, an agent that "resolves" a question into an
immediate re-park burns a model call every tick for the rest of the campaign and
the only evidence is the bill.

## Review roster scales with compute, not attendance

**The ladder itself belongs to skill `review-gate`** — that SKILL.md is the source
of truth and the place to change it. `campaign_compile.sh` applies it per stage
and writes the result into the spec as `gate_roster`, so the table is repeated
here only to show what the compiler will do. `campaign_tick.sh` then states the
resolved roster **in the gate prompt itself**, because a session left to work out
its own roster works out a cheap one. That delivery step was missing until
2026-08-02: the compiler wrote `gate_roster` and nothing ever read it, so every
gate fell through to the generic prompt and the ladder had no effect on any
campaign. Do not route a gate through the default branch again.

| GPU-hours at risk | G1 | G2 (pre-`qsub`) | G3 |
| --- | --- | --- | --- |
| < 10 | skip | validator + self-review | record, then park |
| 10–100 | skip if plan reviewed | one external | record, then park |
| 100–500 | one external | two families | record, then park |
| > 500 | full roster + advisor | full roster + advisor | record, then park |

**G3 always writes the record and always parks**, in both park modes and at every
scale. A campaign may choose branches, retry runs and fix its own plumbing; it
does not decide what the numbers showed.

## Nothing here scales with duration

Half a day, three days, three weeks — same skill, same path, no modes. Only two
values track wall-clock, and both are derived:

| Derived | From | Where |
| --- | --- | --- |
| cron tick interval | the **shortest job**, clamped to 3–30 min | `campaign_compile.sh` |
| watchdog staleness | **campaign length** ÷ 8, clamped to 30 min–6 h | `campaign_watchdog.sh` |
| gate roster | **GPU-hours at risk** | `campaign_compile.sh` |

A 17-minute poll wastes a quarter of a six-hour campaign; a six-hour staleness
threshold means a six-hour campaign dies unnoticed. Everything else — the fold,
the submit transaction, budget arithmetic — is event-driven and already
indifferent to how long the campaign runs.

## The rules that are not negotiable

- **Nothing executes on a login node.** The controller is shell and `jq` only,
  which is why it is safe to run there at all. Every computation is a PBS job.
- **The queue is the truth about submissions.** Job names carry a hash of
  `campaign:run:attempt`. An unreadable `qstat` parks; it is never read as "no
  job exists".
- **No fallthrough.** A decision whose predicates all fail, whose predicate
  errors, or whose artifact lacks a required field, parks.
- **`review-gate` adjudicates unattended** — the agent rules, after a required
  advisor consultation. Roster size comes from the ladder, not from the mode.
- **A confirmed finding may be knowingly accepted as a limitation.** What may not
  happen is a disposition of `fix` with no fix.
- **The campaign may improve how it operates, never what it measures.**

## What has been verified, and what has not

**The regression suite, runnable now.** Both files are shell and jq only and run
on a login node in seconds. Run them after touching anything under `scripts/`:

```bash
bash ~/skills/autonomous-campaign/tests/campaign_selftest.sh      # 30 checks
bash ~/skills/autonomous-campaign/tests/campaign_selftest_pbs.sh  # 12 checks
```

The first covers the fold (gate statuses, unparking, `set` values, per-stage
counters), snapshot integrity against a hand-edited state file, the ledger's
fail-stop on an unwritable disk, budget refolding inside a wave, decision
ordering and predicate errors, inbox replay, the record-path checks and the
validator rules. The second shims `qstat` and `qselect` to inject a scheduler
outage, a vanished job and a run that finished between two ticks. Every check in
both stands for a defect that actually reached a campaign or a review.

**Against live PBS on pragya, 2026-08-01** — real jobs submitted, recovered and
deleted:

- submission commits a real job id through `SUBMIT_INTENT → SUBMIT_COMMITTED`;
- a repeated submission of the same run finds the queued job and **does not
  resubmit**;
- **fault injection**: intent written, job submitted, controller killed before
  the commit — the next tick recovered the orphan by job name and committed it
  `recovered: true`, with zero duplicates;
- PBS unreachable (shimmed failing `qstat`) **parks** and submits nothing;
- a `qsub` rejection is recorded as `SUBMIT_FAILED` with the reason, not
  swallowed;
- terminal detection both ways: killed job with no marker → `FAILED`; marker
  with `exit_status 0` → `SUCCEEDED` with its gpu-minutes;
- a parked campaign refuses to transition until answered.

**In unit tests:** ledger → snapshot fold, rebuild after a deleted and after a
torn snapshot (byte-identical both times), the decision engine across every
branch plus missing / wrong-shaped / null artifacts, park idempotency, budget
caps, and the watchdog across healthy, stale, tampered and recovered.

**The two-way phone channel, against live ntfy, 2026-08-02** — messages sent from
outside the campaign to a throwaway topic:

- all lanes classified correctly: `status` answered from `state.json` with no
  model, `halt <reason>` / `answer <qid> <choice>` / `PAUSE` parsed into
  `INBOX.jsonl`, and free text handed to the agent;
- **a texted `halt` reached the ledger end to end** — poller → `INBOX.jsonl` →
  controller → `HALTED` with the reason intact, acked by id;
- a `halt` reason kept its whole text and original casing; a question id kept its
  case; a malformed `answer` or a bare `retry` was refused with a reply rather
  than guessed at;
- the campaign's **own pushes are not read back as user messages** (subtracted by
  the ids ntfy returns on send, and by any bracketed title), verified across
  repeated polls;
- a pending phone message **preempts** controller work for one tick, and is
  marked handled only on a clean agent exit — a killed agent leaves it pending.

**The confirmation lane, against live ntfy, 2026-08-02** — a proposal written to
`pending_action.json`, then answered from the phone:

- `"yes"` committed it to `INBOX.jsonl` under the *confirming* message's id;
- `"yes but use seed 3"` did **not** commit — the offer lapsed and the sentence
  went to the agent instead. This is the case the whole lane exists for;
- `"no, leave it"` dropped it; `"status"` answered and **left the offer standing**;
- a proposal stamped two hours old was refused on a plain `yes` and expired.

**Answering a decision park, 2026-08-02** — the bug that made this necessary is
fixed and covered: `answer` on a question that names a decision now records
`DECISION_TAKEN` alongside `UNPARKED`, and **refuses** when no next stage is
given rather than clearing the park into a re-park loop. Verified at the CLI
(refused with the valid stage list, refused an out-of-spec stage, and on a good
one moved `PARKED → RUNNING` with `by:"user"`) and through the inbox (refused,
journaled, and acked so the refusal cannot replay every tick). Retry through the
inbox honours the same attempt cap as the CLI verb.

**A real `claude -p` answering the phone, 2026-08-02.** Texted "whats going on
with the long run and did anything fail" against a live campaign. The reply named
the job id and its start time, gave a correct estimate of when it would finish,
diagnosed the failing probe from its PBS script (asks for 3 minutes, works for
20), said correctly that the script is frozen so the only real fix is halt and
re-arm — and **offered to propose that rather than doing it**, which is the
propose-then-confirm boundary holding under a real model. Plain sentences, no
markdown, six lines. The question also **preempted** a pending `classify_failure`,
confirmed in `agent_calls.log`.

**Real-scale PBS behaviour, 2026-08-02** — the gap a one-GPU-minute soak run
could never reach. Three real jobs on `standard`:

- **a walltime kill is survivable.** PBS killed the probe at its 3-minute limit;
  the `TERM` trap wrote `.terminal.json` with `exit_status 143` and
  `killed_by: walltime`, so the controller classified it instead of losing the
  run entirely. This is the single most important result here — without the trap
  a killed job leaves no marker at all;
- **a real failure really retried.** The retry probe exited 7 on attempt 1, was
  resubmitted as a new PBS job, and **succeeded on attempt 2** with its artifact
  written. Attempt numbering came through `qsub -v` and did not double-increment;
- **idempotency holds across many ticks.** A 25-minute job was reconciled on six
  consecutive ticks and never resubmitted once;
- the failure classification was made by a real agent, which cited this lab's own
  fault playbook as house convention, explained why it chose `retry` over parking,
  and predicted the eventual cap-park correctly.

**Still not verified:** a job sitting in `Q` for hours (the queue was empty when
this ran), requeue after preemption, and any campaign-driven **external** review —
the roster wiring is now in place and resolves correctly per stage, but no tick
has yet driven `external-explorer`, `codex` or `kimi` to completion.

**Signature change, 2026-08-02.** `campaign_validate.sh` now takes the **campaign
root** as its second argument and requires it — `bash campaign_validate.sh
<spec.json> <campaign_root>` — matching every other script in this skill. It used
to take a repo root defaulting to `$(pwd)` while its own comment claimed it used
the controller's convention, so running it from the wrong directory could check a
*different* submit script than the controller would submit and still report PASS.
The compiler no longer derives that path itself; the validator does, once.

**Behaviour change, 2026-08-02 — `must_park` waits for its evidence.** A
`must_park` decision used to park the instant its stage was entered, in the same
tick that submitted the stage's runs. The user was asked the registered question
with no artifact to read, the decision's own `source` / `requires` / `branches`
were ignored, and because a park stops the ticks, nothing harvested the runs
afterwards either. `evaluate_ready_decisions` now gates it on
`stage_runs_terminal`, then routes it through `park_must_park_decision`, which
picks the branch matching the evidence and parks with *that* branch's question.
Specs with no branches keep the old `.reason` behaviour. Found by a G2 review of
the first real campaign (`ESDM/plan_docs/plan_gm_finalize/reviews/`), not by the
skill's own testing — a fixture whose decisions were all `may_decide` could never
have hit it.

**No longer true, if you find it claimed anywhere:** "free text can never reach
the ledger". It can, by design, since 2026-08-02 — the agent may pause, resume
and retry directly, and may resolve a park or halt with the user's confirmation.
What it still cannot touch is `campaign.json`, the ledger, thresholds, metrics,
splits, and `qsub`/`qdel`.

**A full stage cycle, end to end, with a real GPU job:** submitted → job wrote
its artifact and terminal marker → `RUN_TERMINAL SUCCEEDED` → the decision
predicate evaluated → `DECISION_TAKEN` → the campaign **advanced S0 → S1**, and
three further ticks did not re-advance it.

**The `claude -p` reasoning path**, driven through `campaign_tick.sh` by a real
`NEEDS_AGENT classify_failure`: the agent read the state, diagnosed the failure,
and **proposed** a park question for the controller to commit rather than
committing anything itself. The propose/commit boundary held under test.

**System cron**, installed live: `campaign_tick.sh` and `campaign_watchdog.sh`
both fired on schedule and repeatedly.

## The full stage cycle, verified

One campaign was driven end to end against live PBS on 2026-08-01:

```
init → S0 READY → implement → G2 BLOCKED → parked → answered
     → G2 PASS → CODE_FROZEN → submitted → real GPU job → SUCCEEDED
     → harvest → G3 PASS_WITH_FINDINGS → decision taken → STAGE_COMPLETE
     → advanced S0 → S1 → CAMPAIGN_COMPLETE → further ticks inert
```

Also verified: a `BLOCKED` gate parks and is never worked around; retries stop
at `max_attempts` and park; `SUBMIT_FAILED` folds so a rejected submission does
not sit at `INTENT` forever; `depends_on` blocks a stage whose dependency is
incomplete; a missing `expected_cells` entry blocks stage completion; inbox
commands apply exactly once and an unknown verb is ignored, not executed;
per-stage budgets, API spend accounting and `CAMPAIGN_COMPLETE` all work; and
the incremental fold produces byte-identical state to a full rebuild.

## Still not verified — the honest limits

**Duration.** The longest continuous run is minutes. Nothing has spanned days, a
context compaction, or a login-node restart. A two-week run can only be verified
by running for two weeks.

**Gate content.** The gate *protocol* is verified — the controller asks, blocks
on `BLOCKED`, and proceeds on `PASS`. But no gate verdict has been produced by
an actual `review-gate` run inside a campaign; every verdict in testing was
recorded by hand. Whether three reviewers plus an advisor consultation fit
inside a tick's time and token budget is unmeasured.

**Scale.** The DAG has been walked across two stages, one run each.

## The hard ceiling on unattended operation

`claude -p` stops working when the Claude refresh token expires. Check it:

```bash
jq -r '.claudeAiOauth.refreshTokenExpiresAt' ~/.claude/.credentials.json
```

When it lapses the controller keeps ticking and reconciling while never
advancing, which looks healthy by every other measure. `campaign_watchdog.sh`
now alerts at `CREDENTIAL_WARN_DAYS` (default 5) and on expiry — but the token's
horizon, not the design, is what caps how long a campaign can run unattended.
**As of 2026-08-01 that horizon was 20 days.**

## Account rotation — surviving the usage limit

The refresh token caps how *long* a campaign can run; the usage limit caps how
*much* it can think per window. `campaign_tick.sh` rotates accounts so neither
stops it. The profiles, in the order they are tried:

1. `~/.claude` (the main account)
2. `~/.claude-2nd-alternative-account`
3. `~/.claude-3rd-alternative-account`, and so on — any directory matching
   `~/.claude-<N>*-alternative-account`, in numeric order

An alternative counts only once it holds its own `.credentials.json`. To add
one, copy the config across and log it in interactively, once:

```bash
mkdir -p ~/.claude-3rd-alternative-account
cp -a ~/.claude/{skills,agents,hooks,plugins} ~/.claude-3rd-alternative-account/
cp -a ~/.claude/{settings.json,CLAUDE.md,AGENTS.md} ~/.claude-3rd-alternative-account/
CLAUDE_CONFIG_DIR=~/.claude-3rd-alternative-account claude   # then /login
```

Do **not** copy `.credentials.json` — a copied credential is the same account,
not another quota.

How the tick uses them: every agent run goes to the first profile not marked
limited, with `CLAUDE_CONFIG_DIR` pointed at it. When the CLI ends the session
with a limit message ("You've hit your session limit · resets …"), the tick
asks the OAuth usage endpoint (`api.anthropic.com/api/oauth/usage`, with that
profile's own token) when the quota returns, records the epoch in
`~/.claude/.account-rotation/<profile>.reset`, and reruns the same prompt on
the next profile. When the alternatives run out, main is tried again — it is
always first in the list, so a reset main window is picked up on its own. Only
when **every** profile is marked does the campaign wait: the tick sleeps until
the soonest recorded reset (re-polling every `ROTATION_SLEEP_POLL_SECONDS`,
default 300, so an account added mid-wait is noticed) and resumes with
whichever account's quota returned first. The tick lock stays held through the
sleep, so cron ticks during it exit quietly instead of piling up.

Rotation events are written to the tick log and `JOURNAL.md`; a full
exhaustion also pushes an ntfy notification. If the endpoint call fails the
mark falls back to `ROTATION_DEFAULT_COOLDOWN_SECONDS` (default 1800) — the
campaign still rotates, just on a guessed clock.

What this does not fix: it multiplies quota, it does not create it. Three
accounts at the same tier buy roughly three windows per reset period, and the
refresh-token ceiling above still applies per account — each alternative's
token expires on its own schedule, and the watchdog only checks the main one.

## Cluster facts learned the hard way

- **CPU-only jobs are rejected**: `qsub: Please request at least one GPU using
  "ngpus=<value>"`. Every campaign job needs `ngpus>=1`.
- **`qstat -f -u "$USER"` returns nothing on this PBS build.** Job lookup uses
  `qselect -N <name> -u "$USER"`, with `qstat -B` as the separate reachability
  probe because `qselect` exits 0 whether or not it matches.
- **`/tmp` is node-local.** A campaign directory under `/tmp` is invisible to the
  compute node, so no job can ever write its terminal marker and every run is
  detected as `FAILED`. **Campaign roots must live on shared storage** (`~/` on
  lustre). This cost one confusing run to find.
