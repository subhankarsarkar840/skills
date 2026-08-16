# State, transactions, and recovery

## The ledger is the campaign; the snapshot is disposable

`ledger.jsonl` is append-only, one JSON object per line, `event_id` equal to the
line number so it is monotonic by construction and cannot drift from a counter.

`state.json` is a fold over the ledger, written through a temporary file and
renamed. If it is missing, torn, or disagrees with the ledger, it is rebuilt.
Nothing is ever edited in place, and no agent may write either file.

Verified in testing: deleting the snapshot and corrupting it mid-JSON both
rebuild to a byte-identical state.

```bash
bash campaign.sh verify      # rebuild and report event count
```

## The submission transaction

The failure this prevents: the controller dies between `qsub` returning and the
job id reaching the ledger. A naive retry submits the same wave twice and spends
the GPU-hours twice, silently.

```
SUBMIT_INTENT → qsub → reconcile against the queue → SUBMIT_COMMITTED
```

**PBS holds the record, not our bookkeeping.** Every submission carries a job
name derived from `sha256(campaign:run_id:attempt)`, so "did this already
happen" is answered by reading the queue. Reconciliation runs after every
`qsub` regardless of its exit status, because that status is a hint and the
queue is the truth.

Three outcomes:

| Queue says | Action |
| --- | --- |
| a job with our name exists | `SUBMIT_COMMITTED` — never resubmit |
| no job, intent younger than 5 min | leave the intent open; the next tick reconciles |
| no job, intent older than 5 min | `SUBMIT_FAILED` |
| **queue unreadable** | **PARK** — never guess |

That last row is the whole point. `qstat` failing must never be read as "no job
exists", exactly as `status.sh` refuses to read a failed `qstat` as an empty
queue.

## Completion

A run is terminal when its job has left the queue **and** it wrote
`runs/<run_id>/attempt_<n>/.terminal.json` containing an exit status. Job absent
plus marker absent is a **failure**, not a success — a job that died without
reporting looks identical to one that finished, and the campaign must not
advance on that.

This is why campaign runs need their own submit scripts. `.done` sentinels do
not carry an exit status, and `status.sh` says so at its own line 92.

## Retry taxonomy

| Failure | Autonomous action |
| --- | --- |
| API / network / `qstat` briefly unavailable | back off, retry, fail closed |
| PBS queue full | wait; never alter the experiment to fit |
| Confirmed node or infrastructure failure | one identical retry |
| Ambiguous `qsub` result | reconcile by job name; otherwise **park** |
| Python exception, argument mismatch | fix code, re-enter G2 |
| OOM, NaN, missing cells | diagnose; retry only via a pre-registered branch |
| Negative scientific result | record it and follow the decision tree |
| Snapshot corrupt | rebuild from ledger; park if ambiguous |
| New scientific explanation | draft a revival plan, re-enter G1 |
| Budget or deadline reached | stop new submissions, park |

**A fresh session is a new worker, not a recovery strategy.** If state cannot be
reconstructed, park — do not start over.

## The watchdog

`campaign_watchdog.sh` runs from its own cron entry, independent of the
controller, because a watchdog sharing a process with what it watches is
decoration. It raises `ALERT.md` when:

- the ledger is missing entirely;
- the campaign is `RUNNING` but has written no event in `STALE_HOURS` (default 6);
- the snapshot's `rev` disagrees with the ledger's event count.

`PARKED`, `HALTED` and `COMPLETE` are *supposed* to be still, so they never
alert. Recovery clears the alert file. All four paths verified in testing.

**Do not rely on Claude push notifications as the deadman.** They are
model-decided and best-effort. `ALERT.md` is the deterministic channel; wire a
second one (mail, or a file your phone syncs) before trusting a long campaign.
