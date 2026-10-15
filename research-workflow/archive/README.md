# Archived parts of research-workflow

These files were retired on 15-10-2026 by the research-workflow revision
(`skill_revision_plan.md` of the pipe project, decisions D3 and D5). They are
kept for reference only. No route, script or test uses them, and they are not
pinned in `references/compatibility.json`.

| File | Why it was retired |
| --- | --- |
| `scripts/submit_run.sh`, `scripts/lib/submit_validation.sh`, `scripts/lib/submit_records.sh` | The submission helper never submitted a job in either repository, and it could not express GPU claiming, packing several arms into one job, or the `run_status.json` append. Direct `qsub` of a PBS script that writes the per-cell provenance files replaced it. |
| `scripts/run_with_terminal_marker.sh` | Its marker is replaced by `terminal_status.txt`, which the PBS script of each cell writes. |
| `scripts/update_consolidated_results.sh` | `RESULTS_CONSOLIDATED.md` was never created; the thread files and the best-arm ledger replace it. |
| `assets/checks/` | A check template for the ESDM P1.3 pilot, which was tied to the submission helper. |
| `tests/test_submit_run.sh`, `tests/test_terminal_marker.sh`, `tests/test_gpu_block.sh` | Tests of the archived scripts. |
