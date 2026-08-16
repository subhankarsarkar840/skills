---
name: krr-cmmd-math
description: Write KRR, CMMD, NTK/SNTK, and feature-map equations with every symbol defined and every shape stated. Use this whenever the answer or plan contains kernel graph-distillation math — Gram matrices, ridge predictors, mean embeddings, kernel ridge regression, KIP, FRePo, NTK or SNTK kernels, or a learned feature map — and whenever the user asks to explain, derive, review, or plan anything in the sp2cdm spectral or spatial tracks. Trigger on the math, not on the word "explain".
allowed-tools: [Read, Grep, Glob]
---

# KRR / CMMD math with shapes

The user follows derivations symbol by symbol. An equation without shapes is an
incomplete answer here, not a stylistic preference.

## The rule

For **every** equation you write, define every matrix and vector appearing in it
and state its shape. Not just the headline predictor — the same applies to CMMD
mean embeddings, NTK and SNTK kernels, feature maps $\phi_\theta$, pooling
operators, and anything else with an index.

## Worked example

For the KRR predictor $\hat{y}_T = K_{TS}(K_{SS} + \lambda I)^{-1} y_S$:

- $K_{SS}$ — kernel Gram matrix between synthetic (source) points, shape $M \times M$.
- $(K_{SS} + \lambda I)^{-1}$ — regularized inverse of that Gram matrix, where
  $\lambda$ is the ridge coefficient and $I$ is the $M \times M$ identity;
  shape $M \times M$.
- $K_{TS}$ — cross-kernel between target/test points and synthetic points,
  shape $N \times M$.
- $y_S$ — synthetic labels, shape $M \times d$ (or $M \times 1$).
- $\hat{y}_T$ — predicted target labels, shape $N \times d$.

Then state how the dimensions compose, so the reader can check the chain
without guessing: $(N \times M)(M \times M)(M \times d) \to N \times d$.

## Symbol conventions in this repo

Keep these consistent across an answer, and say which one you are using when
a source file disagrees:

- $M$ — number of synthetic / distilled points.
- $N$ — number of real target points.
- $d$ — label or output dimension.
- $X_s$, $Y_s$ — trainable synthetic inputs and labels.
- $\phi_\theta$ — learned feature map; always give its output dimension.
- $\theta$ — model or feature-map parameters.

## Notation

In chat: `\( ... \)` inline, `$$ ... $$` display. In `.md` files you write:
`$ ... $` inline, `$$ ... $$` display — `\( ... \)` does not render on GitHub or
in VS Code.

Keep surrounding explanation in plain Markdown prose. Do not convert the whole
answer to LaTeX unless asked.

## Grounding

Before explaining the current state of a track, read the consolidated research
report under `plan_docs/plan_cmmd_krr/`. Track status lives there, not in the
source files, and the source contains several superseded variants.
