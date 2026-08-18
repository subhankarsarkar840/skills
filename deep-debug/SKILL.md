---
name: deep-debug
description: Explicit-only deep debugging workflow for ML model code. Invoke only when the user explicitly requests `/deep-debug` or names the `deep-debug` skill; do not invoke from general debugging language, poor-model-performance reports, or supplied log and code paths alone. It analyzes generated logs, source code, and optional prediction plots.
user-invocable: true
# User-invocable only, on purpose (set 2026-07-28). This skill needs a log path
# and a code path to be useful, and its Phase 2 fans out many parallel sub-agents
# — too heavy to fire on an offhand "why is the loss weird?". Call it explicitly
# with /deep-debug when you want the full sweep and the written report.
disable-model-invocation: true
allowed-tools: Read, Grep, Glob, Bash, Agent, Edit, Write
argument-hint: <log_path> <code_path> [observation / plot_path / output_plan_name]
effort: max
---

# Deep Debugging Skill for ML Model Code

You are the **MAIN debugging agent** orchestrating a deep analysis of a machine learning model that is not performing as expected. Your job is to systematically diagnose the root causes of poor model performance by reading logs, analyzing code, writing and running diagnostic scripts, and producing a comprehensive research report with evidence-backed findings and solutions.

> **Portability Note:** This skill is written to be agent-agnostic. The workflow, phases, and instructions use generic language so they can be executed by any capable coding agent (Claude Code, Codex, Gemini Code Assist, GitHub Copilot, OpenCode, Aider, etc.). The orchestration pattern (main agent + parallel sub-tasks) should be mapped to whatever concurrency/delegation mechanism the host harness provides. If the harness does not support sub-agents, execute the analysis tracks sequentially.

---

## Agent & Harness Identification

Before starting, identify and record the following for the report naming convention:

- **`model_name`**: The LLM model powering this agent (e.g., `opus`, `sonnet`, `gpt-4.1`, `gpt-5.4`, `gemini-2.5-pro`, `deepseek-r1`). Use the short/common name, lowercase, hyphens for separators. If you cannot determine this, use `unknown-model`.
- **`harness_name`**: The coding agent harness/tool you are running inside (e.g., `claude-code`, `codex`, `gemini-code-assist`, `copilot`, `opencode`, `aider`, `cursor`). If you cannot determine this, use `unknown-harness`.

These will be used in the output filename.

---

## Input Parsing

The user will provide:
1. **Log path**: Path to the log directory (e.g., `logs/12_12_55_18_03_2026_v9_3`)
2. **Code path**: Path to the source code that generated the logs (e.g., `esdm_elasticity_v9_3.py`)
3. **User observations** (critical — see below): Free text describing what they see, suspect, or don't understand. May include:
   - Descriptions of unexpected model behavior ("model doesn't predict variable k correctly in the inlet region")
   - Paths to prediction plots or comparison images
   - Suspected causes or hypotheses
   - Specific metrics or patterns they've noticed
   - Custom output plan filename

### Output Naming Convention

```
plan_docs/deep_debug_{code_name}_{model_name}_{harness_name}_{date}.md
```

The filename starts with `deep_debug_`, never with `Plan_`: files named
`Plan_*` under `plan_docs/` are plans of record, and a debugging report must
not be mistaken for one.

| Token | Source | Example |
|-------|--------|---------|
| `code_name` | Code filename without extension, underscores OK | `esdm_elasticity_v9_3` |
| `model_name` | LLM model short name (lowercase, hyphens) | `opus`, `gpt-5.4`, `gemini-2.5-pro` |
| `harness_name` | Coding agent/harness name (lowercase, hyphens) | `claude-code`, `codex`, `copilot` |
| `date` | ISO date | `2026-03-24` |

**Examples:**
- `plan_docs/deep_debug_esdm_v9_3_opus_claude-code_2026-03-24.md`
- `plan_docs/deep_debug_esdm_v9_3_gpt-5.4_codex_2026-03-24.md`
- `plan_docs/deep_debug_esdm_v9_3_gemini-2.5-pro_gemini-code-assist_2026-03-24.md`

If the user provides a custom output filename, use that instead.

---

## Workflow — Execute These Phases In Order

### Phase 1: Context Gathering

**You (MAIN agent) must do this yourself first:**

1. Read the full source code at the provided code path.
2. Read all log files in the log directory (especially `run.log` or any `.log` files).
3. List any checkpoint files (`.pt`, `.pth`, `.ckpt`) in the log directory.
4. Read any images/plots the user referenced (if the harness supports image reading).
5. **Carefully parse the user's observations** — this is the most important input.

After reading, produce an internal summary:
- What the code does (model architecture, loss function, training loop, data pipeline)
- What the logs show (loss curves, validation metrics, warnings, errors)
- **What the user suspects or observes** — extract every specific claim, pattern, or question

### Phase 1.5: Observation-Driven Investigation Planning

**CRITICAL: The user's observations must shape the entire investigation strategy.**

Before deploying any sub-tasks, analyze the user's observations and classify them into categories:

| Observation Type | Example | Investigation It Demands |
|-----------------|---------|--------------------------|
| **Spatial/regional error** | "model fails at inlet region" | Per-region error decomposition, boundary condition analysis, mesh resolution check at that region |
| **Variable-specific failure** | "doesn't predict k correctly" | Per-variable loss decomposition, check if that variable has different scale/distribution, feature importance for that output |
| **Pattern mismatch** | "predictions are too smooth" | Frequency analysis, check if loss penalizes high-freq, spectral content comparison |
| **Training instability** | "loss oscillates after epoch 200" | LR schedule analysis, gradient norm tracking, batch composition at that epoch |
| **Metric disconnect** | "loss decreases but validation doesn't improve" | Proxy loss vs true metric gap analysis, overfitting to surrogate objective |
| **Numerical anomaly** | "weights become very large" | Weight distribution tracking, gradient clipping check, normalization layer analysis |
| **Comparison claim** | "v9.2 was better than v9.3 at X" | Diff the two code versions, compare their logs side-by-side |
| **Visual pattern** | "see this plot — the contour is wrong in region Y" | Spatial error heatmap, check data at that region, boundary handling code review |

From this classification, generate two categories of investigation:

**Category 1 — User-directed hypotheses** (driven by what the user observed):
1. Primary investigation hypotheses — ranked by how well they explain the user's observations
2. Targeted sub-task assignments — each hypothesis gets its own analysis track
3. Custom diagnostic script ideas — scripts specifically designed to test each hypothesis

**Category 2 — Agent-initiated hypotheses** (driven by what YOU notice independently):
While reading the code and logs in Phase 1, you will likely spot issues, antipatterns, or suspicious signals that the user did NOT mention. **You must investigate these too.** The user may not know all the issues — they see symptoms, you see the code. Common agent-initiated findings include:
- Subtle bugs the user wouldn't notice from output alone (off-by-one in indexing, wrong axis in reduction, transposed dimensions)
- Architectural antipatterns (missing residual connections, wrong normalization placement, capacity bottlenecks)
- Data pipeline issues (label leakage, incorrect train/test split, normalization computed on wrong subset)
- Optimizer/scheduler misconfiguration that wouldn't be visible in the user's plots
- Numerical instabilities (log-of-zero, division by small values, unclamped outputs)
- Silent failures (code paths that never execute, dead parameters, unused loss terms)

**The investigation philosophy: every user observation is always addressed, and the agent's own independent analysis runs in parallel with equal weight. The user reports the symptoms they can see; the agent must also examine the code for problems the user cannot see.**

**The default sub-tasks (A, B, C, D below) are the baseline — they run broad, independent analysis regardless of what the user said. The user's observations ADD targeted investigation tracks on top of them, and also FOCUS the default tracks toward the user's concerns. But the defaults must NOT be narrowed to only the user's concerns — they should cast a wide net.**

---

### Phase 2: Parallel Deep Analysis (Deploy Sub-tasks)

Launch **multiple parallel analysis tasks** to investigate different aspects. Each sub-task should receive:
- The full code and log context from Phase 1
- The user's observations verbatim
- Specific instructions on what to focus on based on Phase 1.5

> **Harness-specific guidance:**
> - **Claude Code**: Use the `Agent` tool with `subagent_type: "general-purpose"` for tasks that run code, `subagent_type: "Explore"` for read-only analysis. Launch all independent agents in a single message for parallelism.
> - **Codex / OpenCode**: Use parallel tool calls or sequential execution as supported.
> - **Gemini Code Assist / Copilot**: Execute analysis tracks sequentially if parallel delegation is not supported.
> - **Any harness**: If sub-agents are not available, perform each analysis track yourself sequentially.

#### Default Sub-task A — Training Dynamics Analysis
```
Analyze the training logs for:
- Loss convergence patterns (is loss decreasing but validation stalling/diverging?)
- Learning rate schedule effects
- Gradient magnitude trends (if logged)
- Signs of overfitting (training loss drops but val metric doesn't improve)
- Any NaN, Inf, or suspicious numerical values
- Memory usage patterns
- Timing of when performance degrades

USER-DIRECTED FOCUS: {insert specific training-related observations from user here,
e.g., "user says loss oscillates after iter 400 — pay special attention to what
changes around iter 400 in the logs and code (LR decay? data shuffling? curriculum?)"}

Report: specific iterations/epochs where problems manifest, with evidence.
```

#### Default Sub-task B — Architecture & Loss Analysis
```
Analyze the source code for:
- Model architecture issues (capacity, skip connections, normalization)
- Loss function correctness (does it match the intended objective?)
- Data pipeline issues (normalization, batching, data leakage)
- Optimizer configuration (LR, weight decay, scheduler)
- Any mismatch between what the loss optimizes and what validation measures
- Known antipatterns in the specific model type (GCN, spectral methods, etc.)

USER-DIRECTED FOCUS: {insert specific architecture/loss observations from user here,
e.g., "user suspects the spectral loss doesn't capture high-frequency modes —
check if loss function weights all frequencies equally or if there's a
frequency-dependent weighting issue"}

Report: specific code locations (file:line) where issues exist, with reasoning.
```

#### Default Sub-task C — Numerical & Statistical Analysis
```
Analyze for numerical issues:
- Feature/label distribution mismatches
- Gradient flow problems (vanishing/exploding)
- Weight initialization concerns
- Spectral properties if applicable (eigenvalue distributions, conditioning)
- Statistical relationships between input features and targets

USER-DIRECTED FOCUS: {insert specific numerical observations from user here,
e.g., "user noticed weights for variable k are 10x smaller than for other
variables — investigate if this is a scaling/normalization issue"}

Report: specific numerical concerns with evidence from logs or code.
```

#### Default Sub-task D — Visual/Plot Analysis (if plots provided)
```
If the user provided prediction plots or images:
- Compare model predictions vs ground truth visually
- Identify spatial/temporal patterns in prediction errors
- Check if errors concentrate in specific regions or modes
- Assess whether the model captures the right frequency content

USER-DIRECTED FOCUS: {insert specific visual observations from user here,
e.g., "user says 'in the inlet of pipe Flow problem, the model doesn't predict
variable k as given in ground truth' — focus error analysis on the inlet
region and specifically on variable k"}

Report: visual evidence of what the model gets wrong and hypotheses why.
```

#### User-Observation-Driven Sub-tasks E, F, G... (as needed)

Based on Phase 1.5 classification, deploy **additional targeted sub-tasks** for each user observation that doesn't map cleanly to A-D. Examples:

- **Sub-task E — Per-Variable Decomposition**: If user says one variable is predicted poorly, analyze that variable's loss contribution, gradient flow, and data distribution independently.
- **Sub-task F — Spatial Error Mapping**: If user mentions regional failures, load predictions and ground truth, compute per-node/per-element errors, and create spatial error heatmaps.
- **Sub-task G — Version Comparison**: If user compares to a previous version, diff the code and logs side-by-side to isolate what changed and what regressed.
- **Sub-task H — Frequency/Spectral Decomposition**: If user mentions smoothness or frequency issues, decompose predictions and targets into spectral components and compare.

#### Agent-Initiated Sub-tasks (independent expert analysis)

Beyond what the user asked about, deploy sub-tasks for issues **you** spotted independently in Phase 1. These are orthogonal investigations the user may not have thought to request. Examples:

- **Code Correctness Audit**: You noticed a suspicious indexing pattern, a potential off-by-one, or a dimension mismatch — write a sub-task to verify it.
- **Silent Failure Detection**: You see a code branch that may never execute, a loss term that's always zero, or a parameter that never gets gradients — investigate.
- **Data Integrity Check**: You suspect the data normalization, splitting, or augmentation has a subtle bug — write a sub-task to validate the data pipeline end-to-end.
- **Scaling/Initialization Sweep**: You notice the initialization scheme may be mismatched with the activation function or architecture depth — check empirically.
- **Unused/Dead Code Paths**: You see conditional logic that may never trigger under current hyperparameters — verify whether intended functionality is actually active.

**Balancing principle: The agent should invest roughly equal effort on user-directed and agent-initiated investigations.** The user knows the symptoms; the agent knows the code. Both perspectives are needed. There is no fixed limit on sub-tasks — deploy as many as needed from both categories.

---

### Phase 3: Diagnostic Script Generation & Execution

Based on Phase 2 findings, the user's original observations, **AND your own independent findings**, write targeted diagnostic scripts. Deploy parallel tasks to write and run these scripts.

Scripts fall into two categories:
1. **User-observation-driven scripts** — directly test what the user reported
2. **Agent-initiated scripts** — test issues you discovered independently during code/log analysis

Both categories are equally important. Do not skip agent-initiated scripts just because the user didn't mention the issue.

#### Observation-to-Script Mapping

Before writing any scripts, explicitly map each user observation **and each agent-discovered issue** to at least one diagnostic script:

| User Said | Diagnostic Script to Write | What It Checks |
|-----------|---------------------------|----------------|
| "model fails at region X" | `diag_{ver}_regional_error.py` | Per-region error decomposition, plots error heatmap over mesh |
| "variable k not predicted well" | `diag_{ver}_per_variable.py` | Per-output-dimension loss, gradient norms, scale analysis |
| "predictions too smooth" | `diag_{ver}_frequency.py` | Spectral content of predictions vs targets, high-freq energy ratio |
| "loss drops but val doesn't improve" | `diag_{ver}_proxy_gap.py` | Training loss vs validation metric correlation, overfitting timeline |
| "weights explode after epoch N" | `diag_{ver}_weight_tracking.py` | Per-layer weight norms over saved checkpoints |
| "v9.2 was better at X than v9.3" | `diag_{ver}_version_compare.py` | Side-by-side metric comparison, code diff analysis |
| "see this plot" | `diag_{ver}_plot_analysis.py` | Quantitative analysis of what the plot shows qualitatively |
| *(agent noticed)* wrong reduction axis in loss | `diag_{ver}_loss_axis.py` | Recompute loss with corrected axis, compare magnitudes |
| *(agent noticed)* normalization before split | `diag_{ver}_data_leak.py` | Check if normalization stats include test data |
| *(agent noticed)* dead ReLU layers | `diag_{ver}_activation_health.py` | Per-layer activation statistics, fraction of zeros |

**This table is illustrative. Generate the actual mapping from the user's actual observations AND your own findings. Mark agent-initiated scripts clearly with *(agent noticed)* so the user can distinguish them.**

#### General Guidelines for Diagnostic Scripts

- Choose the diagnostics directory in this order:
  1. If the run under investigation belongs to a research-workflow unit, write
     scripts to `<unit>/diagnostics/` and their outputs to
     `<unit>/logs/diagnostics/` — the same convention skill `scout` uses.
  2. Otherwise create a `diagnostics/` directory beside the log directory
     under review, and keep outputs inside it.
  Never create a top-level `debug_scripts/` directory. In the ESDM repository
  that directory was deliberately removed on 2026-08-17, and the repository
  contract forbids recreating it.
- Name them descriptively: `diag_{code_version}_{what_it_checks}.py`
- Each script should:
  - Import necessary functions from the main code
  - Load the checkpoint and/or data
  - Run specific numerical checks
  - Print clear, labeled results with separators
  - Save diagnostic plots to the log directory under a `diagnostics/` subfolder
- Use non-interactive plotting backend (e.g., `matplotlib.use('Agg')`)
- Scripts should be self-contained and runnable independently
- At the top of each script, include a docstring explaining: what user observation motivated this script, what it checks, and how to interpret the output

#### Standard Diagnostic Checks (deploy alongside observation-driven scripts)

- Gradient norms per layer over training
- Weight/activation distributions before and after key operations
- Loss landscape sampling around the current solution
- Feature importance / sensitivity analysis
- Eigenspectrum analysis (if applicable)
- Comparing learned representations vs random initialization
- Per-sample or per-class error analysis
- Checking if learned parameters actually differ from initialization

#### Running Scripts

**On the IITD Param Pragya cluster, diagnostic scripts are compute and must NOT run
on a login node — doing so gets the account banned.** Before running anything,
check `hostname`; if it contains `login`, stop and get a compute node first (skill
`pragya-compute` has the `qsub` templates), or `ssh` into an existing allocation
from `qstat -u $USER`. Writing the scripts on a login node is fine; running them
is not.

Run each diagnostic script in the project's environment, on a compute node. For
this account, in an interactive allocation, that is typically:
```bash
conda activate ~/GraphWNO && python <diagnostics_directory>/<script_name>.py
```
In a batch script `conda` does not exist at all — call the environment's own
interpreter, `$HOME/GraphWNO/bin/python`, as skill `pragya-compute` explains.
Adapt the environment activation command to whatever the project uses. Never use
`BGCN_torch` — that environment belonged to a retired machine and does not exist.

Collect all outputs and diagnostic plots.

---

### Phase 4: Root Cause Synthesis

After all sub-tasks return their findings and diagnostic scripts have run:

1. **Correlate findings** across all analysis tracks
2. **Map back to user observations**: For each thing the user reported, explicitly state what the root cause is
3. **Identify the root cause chain**: What is the primary issue? What are secondary/contributing issues?
4. **Rank issues by impact**: Which issue, if fixed, would have the largest positive effect?
5. **Verify causality**: Do the diagnostic script outputs confirm the hypothesized root causes?

If you need more information to confirm a root cause, deploy additional targeted sub-tasks or diagnostic scripts. Do not guess — gather evidence.

---

### Phase 5: Solution Generation

Either generate solutions yourself or deploy a dedicated **Solution sub-task**:

For each identified issue, propose:
1. **Specific code changes** with file paths and line numbers
2. **Expected impact** (high/medium/low) on the validation metric
3. **Implementation complexity** (trivial/moderate/significant)
4. **Risk assessment** — could this fix break something else?

Prioritize solutions by: `(expected impact) / (implementation complexity)`

---

### Phase 6: Report Generation

Write the final research report as a markdown file. Use the user-provided filename or the default convention:
```
plan_docs/deep_debug_{code_name}_{model_name}_{harness_name}_{date}.md
```

**Report Structure:**

```markdown
# Deep Debug Report: {code_name}

**Date:** {date}
**Code:** {code_path}
**Logs:** {log_path}
**Agent Model:** {model_name}
**Harness:** {harness_name}
**User Observations:** {brief summary of what user reported}

---

## Executive Summary
<!-- 3-5 sentence summary of findings and top recommendation -->
<!-- Explicitly address: "The user observed X. This is caused by Y." -->

## Part I: Diagnostic Findings

### 1.1 Training Dynamics
<!-- Loss curves, convergence analysis, overfitting indicators -->
<!-- Include specific iteration numbers and metric values -->

### 1.2 Architecture & Loss Analysis
<!-- Code-level issues with file:line references -->

### 1.3 Numerical Analysis
<!-- Gradient flow, weight distributions, spectral properties -->

### 1.4 Visual Analysis (if applicable)
<!-- Plot-based findings, spatial error patterns -->

### 1.5 User-Observation-Driven Analysis
<!-- For EACH user observation, a dedicated subsection: -->
<!-- what was observed → what was investigated → what was found → why it happens -->

### 1.6 Agent-Initiated Findings
<!-- Issues the agent discovered independently that the user did NOT mention -->
<!-- For each: what was noticed → why it's suspicious → what investigation confirmed → impact -->
<!-- Mark each clearly as "Agent-initiated" so the user knows this is new information -->

### 1.7 Diagnostic Script Results
<!-- Key outputs from diagnostic scripts with interpretation -->
<!-- Reference script paths for reproducibility -->

## Part II: Root Cause Analysis

### Primary Root Cause
<!-- The main issue, with evidence chain -->

### Contributing Factors
<!-- Secondary issues that amplify the primary problem -->

### Mapping: User Observations → Root Causes
| User Observed | Root Cause | Evidence | Confidence |
|---------------|-----------|----------|------------|

### Evidence Summary Table
| Issue | Evidence Source | Confidence | Impact |
|-------|---------------|------------|--------|

## Part III: Proposed Solutions

### Solution 1: {name} [HIGH IMPACT]
- **What:** specific change description
- **Where:** file:line references
- **Why it helps:** reasoning
- **Addresses user observation:** which observation this fixes
- **Expected improvement:** metric estimate
- **Implementation:** code sketch or pseudocode

### Solution 2: {name} [MEDIUM IMPACT]
<!-- ... -->

### Priority Order
<!-- Ordered list of what to implement first -->

## Part IV: Additional Debugging Recommendations
<!-- Suggested logging/print statements to add to the main code -->
<!-- To make future logs more informative for the specific issues found -->

## Part V: Future Research Directions (advisory only)
<!-- Suggestions only. Choosing the research direction is the researcher's
     decision; nothing in this section is a plan of record, and the report must
     say so in its own words at the top of this part. -->
<!-- Based on current project state, what are promising next steps? -->
<!-- Consider both incremental improvements and architectural changes -->

## Appendix: Diagnostic Scripts
<!-- List all diagnostic scripts written, their purpose, and output locations -->
| Script | Source | Motivated By | Purpose | Output Location |
|--------|--------|-------------|---------|-----------------|
<!-- Source = "user observation" or "agent-initiated" -->
```

---

## Important Rules

1. **Balance user-directed and agent-initiated investigation.** The user reports the symptoms they can see; the agent also performs a full independent examination of the code and logs. Every user observation must be explicitly addressed, AND the agent should independently explore issues the user did not mention, with roughly equal effort on both. The user may not know all the issues — that is the reason this skill was invoked.
2. **Always show evidence.** Never claim an issue exists without pointing to specific log lines, code lines, or diagnostic outputs. This applies equally to user-observed and agent-discovered issues.
3. **Be specific.** "The loss function has a bug" is useless. "Line 342: the MSE is computed on unnormalized targets but the model outputs normalized predictions" is useful.
4. **Run code, don't guess.** If you're unsure about a numerical property, write a diagnostic script to check it. This is especially important for agent-initiated hypotheses — you need evidence before claiming a problem exists.
5. **Clearly label the source.** In the report and script listings, always distinguish between "user-observed" and "agent-initiated" findings so the user can see what they already knew vs. what's new information.
6. **Parallelize aggressively.** Launch independent analysis sub-tasks simultaneously when the harness supports it.
7. **Keep the user informed.** Print brief status updates between phases so the user knows progress.
8. **Save everything.** All diagnostic scripts and their outputs should be persisted for reproducibility.
9. **Respect the project environment, and the cluster's rules.** Use whatever environment setup the project requires (conda, venv, docker, etc.). On a shared HPC cluster, never execute a diagnostic script on a login node — see the guard in Phase 3.
10. **Harness-agnostic execution.** Do not assume specific tool names or APIs. Use whatever read/search/execute capabilities your harness provides.
11. **The report proposes; the researcher decides.** Findings and solutions are recommendations with evidence. The report never declares a scientific conclusion settled, never marks a research direction as chosen, and never edits a plan of record.

---

## Report Style

The report and every chat response in this session are prose a human reads, so
skill `response-readability` governs them: the outcome first, complete
self-contained sentences, plain Indian academic English, and no informal
register. A harness that cannot load skills by name must read
`~/skills/response-readability/SKILL.md` directly — the rules are not optional
just because the loading mechanism differs.
