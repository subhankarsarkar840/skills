# Deep Debug Extension

This extension provides the `/deep-debug` command for systematically diagnosing why a machine learning model is not performing as expected.

**Trigger this command when the user:**
- Mentions "debug", "diagnose", "deep debug", or "model not performing"
- Says things like "why is the model not learning", "why is loss not decreasing", "model performs poorly"
- Provides a log path and a code path for analysis
- Shares prediction plots and asks what went wrong

**Usage:**
```
/deep-debug <log_path> <code_path> [observations / plot_path / output_plan_name]
```

The command will orchestrate a full multi-phase debugging investigation: context gathering, parallel analysis, diagnostic script generation & execution, root cause synthesis, solution proposals, and a written report saved to `plan_docs/`.
