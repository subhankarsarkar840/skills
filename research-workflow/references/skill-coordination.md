# Skill coordination

The user's instructions and the applicable global and repository contracts govern every
skill. A supporting skill supplies a method within the authorized task; it does not grant
permission to change the research question, start another experiment, or alter a record
owned by another skill.

| Concern | Owner | Boundary |
| --- | --- | --- |
| Research-unit selection, approval, state and handoff | `research-workflow` owns these records. | The researcher owns scientific choices and conclusions. |
| Prose and presentation | `response-readability` owns the language. | Teaching, questions and structured machine output retain their required formats. |
| New or modified code | `code-readability` owns code clarity. | The workflow's required reviewer's guide is a lifecycle record, not an unsolicited walkthrough. |
| PBS resources, environments and execution | `pragya-compute` owns compute mechanics. | Research cells use `freeze_and_submit.sh`; diagnostics and document jobs use their own bounded PBS jobs. |
| Experimental measurements and final ruling | `experiment-record` owns `RESULTS.md`. | The harvester updates task state; only the researcher supplies the scientific ruling. |
| Requested review gates | `review-gate` owns findings and the gate record. | The workflow indexes the returned verdict. G3 always stops for the researcher. |
| Requested deliberation | `discuss` owns the discussion record and implementation brief. | A discussion ruling is not implementation authorization or a plan amendment by itself. |
| Diagnosis | `scout` owns diagnostic scripts and the scout report. | A scout cannot change production code, task state or an existing experiment's results. |
| Explanation and active recall | `teach`, `grill`, `code-comprehension` and `plan-comprehension` own their bounded response. | They do not change research records or become submission gates. |
| Document formats | `pdf`, `docx`, `pptx` and `kindle-epub` own document construction. | Use canonical research records when reporting research; document conversion does not create another results authority. |
| Skill installation and edits | `skill-add-edit` owns the canonical skill tree and discovery links. | Maintenance does not require a research unit or mutate experiment state. |
| Sessions, billing and machine repair | The corresponding utility skill owns its requested operation. | Utility work does not approve or advance a research unit. |

For research work, reconstruct the relevant unit, select a route, pass the exact record
paths to its supporting skill, and return to the workflow to update lifecycle state.
Supporting skills do not recursively start the workflow. A read-only teaching request
may inspect the named unit without running automatic correction or harvest actions.

For standalone utility work, use the relevant skill directly. The prose and code
contracts still apply, and all compute on Param Pragya still requires the hostname and
PBS job checks. A global installation audit needs neither a research profile nor a unit.

A selected route ends at its documented boundary unless the user has already authorized
the following stages. Reconstruct between authorized stages. Approval, plan amendments,
unresolved scientific choices, and the G3 researcher ruling remain real stopping points.
Never treat silence, a passed test, a review recommendation or elapsed time as approval.

The disabled `deep-debug` and `autonomous-campaign` skills are not dependencies. A request
for an unavailable skill must report its absence instead of silently substituting or
recreating it. The legacy installer is not the current discovery mechanism;
`sync_skill_links.sh` owns discovery links.
