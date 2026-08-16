# Operating a campaign

## Lifecycle

```
IDLE → RUNNING ⇄ PARKED → COMPLETE
                    ↓
                 HALTED
```

Per stage:

```
STAGE_READY → G1 (if the plan is new or revised) → IMPLEMENT → G2 → CODE_FROZEN
  → SUBMIT_INTENT → QUEUED → RUNNING → TERMINAL
  → HARVEST → G3 envelope A → G3 envelope B → FINALIZE_RECORD
  → apply the pre-registered decision → NEXT_STAGE | PARKED
```

Invariants:

- G1 precedes implementation for every new or revival plan.
- After G2, freeze the commit, resolved configuration, and data manifest. **Any
  code change invalidates G2. Any plan change returns to G1.**
- G3 envelope A gets raw results and the frozen decision rule, never the draft
  interpretation. Envelope B reconciles.
- A dependent stage cannot pass an unresolved scientific question. Independent
  branches may continue while another is parked.
- `review-gate` adjudicates in unattended mode — the main agent rules, after a
  **required** advisor consultation. Its roster size comes from the GPU-hour
  ladder in that skill, and `campaign_compile.sh` has already written the
  required roster into each stage.

## Commands

```bash
export CAMPAIGN_ROOT=/path/to/campaign

bash campaign.sh status                 # phase, stage, runs, budget, open questions
bash campaign.sh tick                   # one step; safe to run repeatedly
bash campaign.sh verify                 # rebuild the snapshot from the ledger
bash campaign.sh answer Q-017 B         # resolve a parked question
bash campaign.sh answer G-S3 wider S4   # ...one that also picks the next stage
bash campaign.sh pause | resume
bash campaign.sh halt "reason"
```

`pause` stops new transitions immediately. Running PBS jobs are never cancelled
by any of these — killing jobs is yours alone.

## Cron

**Do not write these by hand.** `campaign_compile.sh` prints both lines with the
tick interval already derived from the shortest job in the campaign — 3 minutes
for short jobs, 30 for long ones. A hand-picked `*/17` wastes a quarter of a
six-hour campaign waiting, and nobody notices because idle ticks look healthy.

Cron inherits **none** of the interactive environment. Two variable blocks must
sit at the top of the crontab or every tick fails silently:

```cron
PATH=...:/opt/pbs/<version>/bin:/usr/bin:/bin     # no PATH, no qsub, and PBS
                                                  # reads as unreachable
HTTPS_PROXY=http://10.10.78.61:3128               # no proxy, and `claude -p`
HTTP_PROXY=http://10.10.78.61:3128                # hangs until timeout on
https_proxy=http://10.10.78.61:3128               # every single tick
http_proxy=http://10.10.78.61:3128
```

System cron is the only durable trigger: Claude Code's in-session scheduled tasks
die with the session and expire after seven days, and claude.ai cloud routines
cannot reach this cluster at all. A `tmux` session does survive logout and is a
reasonable alternative for a single overnight run — but it cannot survive a login
node reboot, and its context degrades across days of polling, which is the whole
reason state lives on disk here.

Most ticks cost nothing. The controller decides deterministically whether
reasoning is needed and only then spends a model call.

## From a phone

The ntfy topic is a two-way conversation in ordinary English. Text it what you
want; you do not need to remember any syntax.

| Text this | You get |
| --- | --- |
| `status`, `progress`, `how's it going`, `any news` | phase, stage, runs, budget, open questions — instantly, no model involved |
| "why is S3 taking so long?" | an agent reads the campaign and texts back in plain sentences |
| "pause for now" · "retry the seed-2 run" | done on that tick, and it says what it did |
| "go with the wider one" (on a parked question) | it works out which branch you meant, tells you, and asks you to confirm |
| "stop everything" | same — proposed, then committed when you say yes |
| `yes` / `no` | commits or drops whatever it just proposed |

The literal words `pause`, `resume`, `halt <reason>`, `retry <run_id>` and
`answer <question_id> <choice>` still work and skip the model entirely. They are
faster, and worth knowing for when you want something applied with no
interpretation in between.

`campaign_ntfy_poll.sh` runs at the top of every tick, so a `pause` sent from a
train takes effect within one tick interval.

### Why some things are confirmed and some are not

Resolving a park and halting are **proposed, not done**. The agent writes the
exact command it intends to run, texts you what that means in words, and waits
for a plain `yes`. Everything else — pause, resume, retry — just happens.

The line is how expensive the mistake is. A wrongly-read "pause" costs one tick.
A wrongly-read park answer sends the campaign down a branch and starts spending
GPU-hours on it, and a wrongly-read "halt" throws away a run in flight. Those two
get a second look. The risk being managed is **the agent misreading your
sentence**, not you changing your mind.

A `yes` has to be the whole message. "Yes, but use seed 3 instead" is not
agreement to what was proposed, so the offer lapses and it reads your sentence
fresh. An offer also expires after an hour, so a `yes` the next morning can never
commit something proposed against last night's state. Asking `status` while an
offer is open does **not** cancel it — you are allowed to check before deciding.

### What it will not do, whatever you ask

It cannot edit `campaign.json`, the ledger, a threshold, a metric or a split, and
it will not `qsub` or `qdel` by hand. Those are frozen at G2, and a campaign that
rewrites its own plan mid-flight has no frozen anything — the results stop
meaning what the plan said they would. Ask for one and it will say so, and offer
to halt instead so you can revise and re-arm.

### The topic is now a credential

An ntfy topic has no authentication; the name is the only secret. Before, holding
it let someone **read** your alerts. Now it lets them **steer the campaign** —
pause it, retry runs, and, with a follow-up `yes`, resolve a park or halt it.

That trade was made deliberately, on the basis that only you have the topic.
Treat the name like a password: never paste it into a shared document, a
screenshot, a commit, or a bug report. It lives in `~/.config/campaign-ntfy-topic`
at mode 600, and `campaign_compile.sh` generates a random one per campaign for
exactly this reason. If it ever leaks, change that file and re-arm.

The campaign is also readable as plain files, which is the point — anything that
syncs or serves the directory works:

| File | What it is |
| --- | --- |
| `JOURNAL.md` | append-only human narrative, newest last |
| `state.json` | current phase, stage, runs, budget, open questions |
| `DECISIONS_TAKEN.md` | every judgment the agent made, and why |
| `ALERT.md` | present only when the watchdog is unhappy |

### Why free text cannot become a command

An ntfy topic is unauthenticated: the topic name is the only secret, and the
campaign cannot tell the user from anyone who guessed it. So the lanes are kept
apart.

**Commands are the four allowlisted verbs and nothing else.** The poller parses
them deterministically, writes them to `INBOX.jsonl` as one JSON object per line
with an `id`, and the controller acknowledges by id so a command cannot be
replayed. No model ever sees them.

**Everything else is a question, handed to the agent as data.** That session is
briefed that the text is untrusted, and is permitted to read the campaign and
reply — not to submit, cancel, halt, resolve a park, or edit anything. A message
asking for one of those gets an answer explaining the four verbs, not the action.

Budget increases and job cancellation require two-phase confirmation, from any
channel.

## Bounded self-improvement

The campaign may improve **how it operates**. It may never change **what it is
measuring**.

Autonomously improvable: poll intervals and backoff, log and error
classification, walltime estimates, job packing within approved limits, alert
deduplication, operational checklists.

Requires you: the research question or claim, metrics or thresholds, splits and
controls, seed / checkpoint / outlier policy, any new experimental arm, budget
increases, reduced review coverage, any weakening of a safety rule.

Promotion path for an operational lesson:

```
incident → lesson → replay against past ledger events → review
        → report-only canary → versioned promotion at a stage boundary
```

Judge improvement by duplicate submissions, budget overruns, protocol
violations, false alarms, recovery time, missing records, and human
interventions — **never by whether the scientific numbers got better**. A system
that learns to produce nicer results has learned the wrong thing.

## Rollout

1. Plan of record: spec, authority matrix, budgets, retry table. Run G1.
2. **Report-only, 72 hours** — the controller ticks and predicts, submits nothing.
3. **Fault injection** — kill the controller at every transition boundary and
   confirm zero duplicate submissions and exact state reconstruction.
4. **One canary stage**, tightly capped, full G1/G2/G3.
5. Seven-day campaign with a fixed expiry.
6. Month-long only after two complete stage cycles with zero protocol
   violations, duplicate jobs, missing records, or budget overruns.

Do not skip step 3. It is the only step that tests the property the whole design
exists for.
