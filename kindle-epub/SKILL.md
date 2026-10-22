---
name: kindle-epub
description: Convert Markdown (.md) documents into Kindle-friendly EPUB files optimized for small screens with sharp equations, wrapped code blocks, and readable wide tables. Use when the user mentions Kindle, e-reader, EPUB formatting, small-screen readability, clipped equations/code/tables, or asks for one-shot Markdown-to-EPUB conversion.
---

# Kindle EPUB Conversion (Small-Screen Optimized)

## Overview

Use this skill to generate EPUB files from Markdown for small Kindle screens.

Output properties:
- Equations rendered as local SVG images (sharp and scalable)
- Inline/display equation alignment optimized for reading flow
- Long code lines wrapped for narrow screens
- Wide tables transformed into stacked card rows with column labels

## Before running anything on Param Pragya

The converter is a Python script, so it is compute. Load `pragya-compute` and verify
both that `hostname` contains no `login` and that `PBS_JOBID` is non-empty before
running it. Use `~/GraphWNO/bin/python` in a batch job. A small conversion has no
exemption. Use `response-readability` for authored prose and canonical research records
for reported results; standalone conversion does not require a research unit.

## One-Shot Command

```bash
python ~/skills/kindle-epub/scripts/make_kindle_epub.py input.md
```

This writes:

```text
input.kindle.epub
```

## Common Usage

```bash
# Explicit output path
python ~/skills/kindle-epub/scripts/make_kindle_epub.py input.md -o output.kindle.epub

# Custom title metadata
python ~/skills/kindle-epub/scripts/make_kindle_epub.py input.md --title "My Book Title"

# Custom stylesheet (optional)
python ~/skills/kindle-epub/scripts/make_kindle_epub.py input.md --css /path/to/custom.css
```

## Batch Conversion

```bash
for f in *.md; do
  python ~/skills/kindle-epub/scripts/make_kindle_epub.py "$f"
done
```

## Assets and Script

- Script: `scripts/make_kindle_epub.py`
- Default CSS: `assets/kindle-balanced.css`
