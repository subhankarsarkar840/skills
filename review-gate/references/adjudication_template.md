# <Gate> review — <topic> — <YYYY-MM-DD>

**Gate:** G1 plan / G2 code / G3 results
**Who ruled:** user / main agent (autonomous) · **Re-gate after a fix:** yes / no
**Under review:** <plan path, diff range, or results being gated>
**Commit:** `<git rev-parse --short HEAD>` · working tree clean / dirty

## Outcome

```
gate_status:   PASS | PASS_WITH_FINDINGS | BLOCKED | INSUFFICIENT_CONTEXT
failure_class: NONE | PLAN | IMPLEMENTATION | EXECUTION | COMPLETENESS | HARVEST | INTERPRETATION | PROVENANCE
remedy:        NONE | REVISE_PLAN | FIX_CODE | CORRECT_RECORD | REHARVEST | PARTIAL_RERUN | FULL_RERUN | HUMAN_DECISION
```

<One sentence.>

| Severity | Raised | Confirmed | Refuted | Unresolved |
| --- | --- | --- | --- | --- |
| BLOCKER | | | | |
| MAJOR | | | | |
| MINOR | | | | |

| Disposition | Count |
| --- | --- |
| fix | |
| accept-risk | |
| defer | |
| user-decision | |

## Provenance of this gate

| Field | Value |
| --- | --- |
| Mode (who ruled) | unattended / attended |
| GPU-hours at risk | <n — the compute this gate protects> |
| Roster the ladder required | <self-review / one external / two families / full roster> |
| Scratch | `$REVIEW_SCRATCH` = |
| Blind manifest (G1) | `<path>` + sha256 |
| Exploration manifest | `<path>` + sha256 |
| Host | `<hostname>` |
| Main agent (model family) | <e.g. Claude Opus / gpt-6-astra / kimi> |
| Blind-pass containment | G: bubblewrap / R: no tools / UNAVAILABLE — <why> |
| Queue depth at launch | <n running / n queued> |
| Blind findings frozen at | `<timestamp>` |
| Reviewers run | R / G, each with its effort |
| Reviewers failed | <name — FAILED or UNAVAILABLE and reason, or "none"> |
| Max achievable `agreement_count` | <equals the number of reviewers run — a 1 here means a one-reviewer roster, not a weak finding> |
| Repository integrity bracket | unchanged / **VIOLATED — gate void** |
| Advisor consulted | yes (required, unattended) / no / n-a |

### Limitations of this gate

<Every reviewer that did not run, every area nobody inspected, every check left
outstanding. A gate that hides its shortfall is worse than one that did not run.>

## Adjudication

Sorted by severity, then `agreement_count`. IDs are `<reviewer><phase><n>` —
reviewer `R` Claude Opus, `G` gpt-6-astra; phase `B` blind, `E` exploration. **Never renumber.** Rows raised by more than one reviewer are kept
separately and clustered by `issue`, never merged.

| ID | issue | origin | raised_by | agreement_count | verification | evidence | severity | disposition | reason | action |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| | | blind / exploration | | | confirmed / refuted / unresolved | `file:line` or job id | | fix / accept-risk / defer / user-decision | | |

**Verification and disposition are different measurements.** Verification is
what the evidence says. Disposition is what we do about it — a confirmed `MAJOR`
may be knowingly accepted as a stated limitation, which is `accept-risk`, not a
rejection. Never record a confirmed finding as refuted because it will not be
fixed.

`agreement_count` counts unique reviewers that raised the issue independently
from the frozen manifest. It is **descriptive metadata only**: it orders which
checks to run first, and never sets severity or settles a ruling. Acceptance is
by evidence.

## Checks actually run

What separates a ruling from an opinion. Reviewer-written diagnostics were
re-run by the main agent before being relied on.

| ID | check | run by | where (job id / `file:line`) | result | settles it? |
| --- | --- | --- | --- | --- | --- |

## Checks still required

| ID | check | why it could not run yet |
| --- | --- | --- |

## Refuted and dropped

| ID | finding as raised | evidence that refuted it |
| --- | --- | --- |

## Traversal coverage

| area | inspected? | by | why not |
| --- | --- | --- | --- |

An area nobody opened is not a clean area. This table exists so that omission is
visible rather than silent.

## Gate-specific tables

**G1** — objective traceability; add/omit recommendations.
**G2** — conformance matrix: `plan step | required behaviour | code location | implemented? | deviation`.
**G3** — provenance (approved vs executed), completeness (expected vs present vs failed vs missing), raw-to-document reconciliation, gate recomputation.

## Consultation — autonomous session

The advisor comes from a model family other than the main agent, so it is the
same family as one of the reviewers. **Its agreement with that reviewer's row
is one family speaking twice and never adds to `agreement_count`.**

| Question asked | Advisor position | Ruling before | Ruling after | Argument that changed it |
| --- | --- | --- | --- | --- |

Full exchange: `<path under $REVIEW_SCRATCH>`

## Interpretation disputes — user decision required

Only when `failure_class: INTERPRETATION`, or when a scientific blocker parked in
an unattended session. Neither reading is marked preferred.

| | Interpretation A | Interpretation B |
| --- | --- | --- |
| Claim | | |
| Supporting evidence | | |
| Weaknesses | | |

**What new evidence would separate them:**

## Changes made as a result

A disposition of `fix` with no corresponding change is a protocol violation.

| ID | change | where |
| --- | --- | --- |

## Artefacts

| Artefact | Path |
| --- | --- |
| Manifests | |
| Frozen findings | |
| Reviewer diagnostics | |
| Raw reviewer transcripts | |
