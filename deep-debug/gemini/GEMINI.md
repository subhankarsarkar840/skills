# Deep Debug Extension

This extension provides the `/deep-debug` command for systematically diagnosing why a machine learning model is not performing as expected.

**Explicit request only.** Run this command only when the user themselves types `/deep-debug` or names the deep-debug skill. Generic debugging language — "debug this", "why is the loss not decreasing", "the model performs poorly" — is not an invocation: answer such questions directly, or suggest `/deep-debug` and wait for the user to accept.

**Usage:**
```
/deep-debug <log_path> <code_path> [observations / plot_path / output_plan_name]
```

The command orchestrates a multi-phase debugging investigation: context gathering, parallel analysis, diagnostic script generation and execution on a compute node, root cause synthesis, and advisory solution proposals. Diagnostic scripts live in the active experiment unit's `diagnostics/` directory, or in a `diagnostics/` directory beside the log directory when no unit is live — never in a top-level `debug_scripts/`. The written report is saved under `plan_docs/` with a `deep_debug_` filename prefix so it cannot be mistaken for a plan of record. The report proposes; the researcher decides.
