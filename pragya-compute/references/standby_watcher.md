# The `diag_standby` watcher

The researcher spends most of the time planning and reviewing, when no GPU is
needed, and implements in short bursts of a few hours. During those bursts a
verification run must not wait in the queue. So one interactive job,
`diag_standby` (32 CPUs, 2 GPUs, one node), is held only while some
research-workflow unit is in state `IN_PROGRESS`, and is released as soon as
none is.

`~/skills/pragya-compute/scripts/diag_standby_watch.sh` reads every unit root
named in `research-workflow/references/profiles/*.json` and, on each run, does
at most one of these actions:

| Situation | Action |
| --- | --- |
| Two `diag_standby` jobs are running | `qdel` the one with less time left |
| No unit is `IN_PROGRESS` and a job exists | `qdel` it, which releases the GPUs |
| A unit is `IN_PROGRESS` and no job exists | Submit one (`qsub -I` inside a login-node tmux session) |
| A unit is `IN_PROGRESS` and the running job has 2 h or less of its 24 h left | Submit the next one; the first row then removes the old one |

The script runs every hour from the crontab on `login01`. It logs every action,
a daily status, and a warning for any unit that has been `IN_PROGRESS` without
an update for over 24 hours, to `~/logs/diag_standby_watch.log`. It uses only
`jq`, `qstat`, `qsub`, `qdel` and `tmux`, so it is allowed on the login node.
