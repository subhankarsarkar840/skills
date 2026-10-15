# Research-workflow handoff

When `research-workflow` requests submission, accept only an approved run
manifest. The handoff must contain:

- `unit_id`, lifecycle state, and allowed transition;
- exact `repository_profile_path`, `repository_profile_sha256`,
  `compatibility_manifest_path`, and `compatibility_manifest_sha256`;
- canonical manifest path and hash;
- approved PBS script path and hash;
- recorded commit, working directory, command, configuration, resources, and expected
  artefact paths;
- run-record registration target, durable-receipt directory, and terminal-marker path;
- the experiment directory and the unit's `task.json` path.

Do not require a review gate. Gates are the researcher's to invoke, and most units have
none; the helper reads `task.json` to see whether a gate that *was* invoked came back
blocked and is still unresolved.

Reject missing, unresolved, ambiguous, or unapproved inputs. Apply the hostname, PBS,
queue, environment, and submission rules of `SKILL.md`. The registration helper
generates the unique submission token, performs bookkeeping and `qsub`, and may not run
training on the login node.

Return exact submission facts:

```
unit_id             <unchanged input value>
submission_token    <helper-generated unique token>
submission_status   SUBMITTED | SUBMISSION_FAILED
qsub_exit_status    <integer>
qsub_stdout         <exact captured stdout>
qsub_stderr         <exact captured stderr>
job_id              <validated PBS job ID, absent on failure>
receipt_path        <canonical durable receipt path>
terminal_marker     <expected success/failure marker path>
resume_command      <exact read-only resume command, only after success>
```

Never synthesize a job ID. Preserve the durable receipt even when `qsub` fails. Return
facts only: do not change workflow task state, select the next experiment, or interpret
results. A missing terminal marker remains `UNKNOWN` to the caller.

## Packing under research-workflow — an open question

A research-workflow launch-manifest cell records exactly one command and becomes
exactly one PBS job. Packing several arms into one job under that workflow
therefore needs a reviewed adapter script as the cell's command, and no such
adapter exists yet. The question is recorded beside the run-record schema in
`research-workflow/references/schemas.md` and is to be decided at the first
submission pilot.
