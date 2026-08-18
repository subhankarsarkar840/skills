---
name: pptx
description: "Use this skill any time a .pptx file is involved in any way — as input, output, or both. This includes: creating slide decks, pitch decks, or presentations; reading, parsing, or extracting text from any .pptx file (even if the extracted content will be used elsewhere, like in an email or summary); editing, modifying, or updating existing presentations; combining or splitting slide files; working with templates, layouts, speaker notes, or comments. Trigger whenever the user mentions \"deck,\" \"slides,\" \"presentation,\" or references a .pptx filename, regardless of what they plan to do with the content afterward. If a .pptx file needs to be opened, created, or touched, use this skill."
license: Proprietary. LICENSE.txt has complete terms
---

# PPTX Skill

## Quick Reference

| Task | Guide |
|------|-------|
| Read/analyze content | `python -m markitdown presentation.pptx` |
| Edit or create from template | Read [editing.md](editing.md) |
| Create from scratch | Read [pptxgenjs.md](pptxgenjs.md) |
| Editable equations (native PowerPoint math objects) | Read [pptxgenjs.md](pptxgenjs.md#editable-equations-office-math) |

---

## Reading Content

```bash
# Text extraction
python -m markitdown presentation.pptx

# Visual overview
python scripts/thumbnail.py presentation.pptx

# Raw XML
python scripts/office/unpack.py presentation.pptx unpacked/
```

---

## Editing Workflow

**Read [editing.md](editing.md) for full details.**

1. Analyze template with `thumbnail.py`
2. Unpack → manipulate slides → edit content → clean → pack

---

## Creating from Scratch

**Read [pptxgenjs.md](pptxgenjs.md) for full details.**

Use when no template or reference presentation is available.

---

## Design Ideas

**Don't create boring slides.** Plain bullets on a white background won't impress anyone. Consider ideas from this list for each slide.

### Before Starting

- **Pick a bold, content-informed color palette**: The palette should feel designed for THIS topic. If swapping your colors into a completely different presentation would still "work," you haven't made specific enough choices.
- **Dominance over equality**: One color should dominate (60-70% visual weight), with 1-2 supporting tones and one sharp accent. Never give all colors equal weight.
- **Dark/light contrast**: Dark backgrounds for title + conclusion slides, light for content ("sandwich" structure). Or commit to dark throughout for a premium feel.
- **Commit to a visual motif**: Pick ONE distinctive element and repeat it — rounded image frames, icons in colored circles, thick single-side borders. Carry it across every slide.

### Color Palettes

Choose colors that match your topic — don't default to generic blue. Use these palettes as inspiration:

| Theme | Primary | Secondary | Accent |
|-------|---------|-----------|--------|
| **Midnight Executive** | `1E2761` (navy) | `CADCFC` (ice blue) | `FFFFFF` (white) |
| **Forest & Moss** | `2C5F2D` (forest) | `97BC62` (moss) | `F5F5F5` (cream) |
| **Coral Energy** | `F96167` (coral) | `F9E795` (gold) | `2F3C7E` (navy) |
| **Warm Terracotta** | `B85042` (terracotta) | `E7E8D1` (sand) | `A7BEAE` (sage) |
| **Ocean Gradient** | `065A82` (deep blue) | `1C7293` (teal) | `21295C` (midnight) |
| **Charcoal Minimal** | `36454F` (charcoal) | `F2F2F2` (off-white) | `212121` (black) |
| **Teal Trust** | `028090` (teal) | `00A896` (seafoam) | `02C39A` (mint) |
| **Berry & Cream** | `6D2E46` (berry) | `A26769` (dusty rose) | `ECE2D0` (cream) |
| **Sage Calm** | `84B59F` (sage) | `69A297` (eucalyptus) | `50808E` (slate) |
| **Cherry Bold** | `990011` (cherry) | `FCF6F5` (off-white) | `2F3C7E` (navy) |

### For Each Slide

**Every slide needs a visual element** — image, chart, icon, or shape. Text-only slides are forgettable.

**Layout options:**
- Two-column (text left, illustration on right)
- Icon + text rows (icon in colored circle, bold header, description below)
- 2x2 or 2x3 grid (image on one side, grid of content blocks on other)
- Half-bleed image (full left or right side) with content overlay

**Data display:**
- Large stat callouts (big numbers 60-72pt with small labels below)
- Comparison columns (before/after, pros/cons, side-by-side options)
- Timeline or process flow (numbered steps, arrows)

**Visual polish:**
- Icons in small colored circles next to section headers
- Italic accent text for key stats or taglines

### Typography

**Choose an interesting font pairing** — don't default to Arial. Pick a header font with personality and pair it with a clean body font.

| Header Font | Body Font |
|-------------|-----------|
| Georgia | Calibri |
| Arial Black | Arial |
| Calibri | Calibri Light |
| Cambria | Calibri |
| Trebuchet MS | Calibri |
| Impact | Arial |
| Palatino | Garamond |
| Consolas | Calibri |

| Element | Size |
|---------|------|
| Slide title | 36-44pt bold |
| Section header | 20-24pt bold |
| Body text | 14-16pt |
| Captions | 10-12pt muted |

### Spacing

- 0.5" minimum margins
- 0.3-0.5" between content blocks
- Leave breathing room—don't fill every inch

### Avoid (Common Mistakes)

- **Don't repeat the same layout** — vary columns, cards, and callouts across slides
- **Don't center body text** — left-align paragraphs and lists; center only titles
- **Don't skimp on size contrast** — titles need 36pt+ to stand out from 14-16pt body
- **Don't default to blue** — pick colors that reflect the specific topic
- **Don't mix spacing randomly** — choose 0.3" or 0.5" gaps and use consistently
- **Don't style one slide and leave the rest plain** — commit fully or keep it simple throughout
- **Don't create text-only slides** — add images, icons, charts, or visual elements; avoid plain title + bullets
- **Don't forget text box padding** — when aligning lines or shapes with text edges, set `margin: 0` on the text box or offset the shape to account for padding
- **Don't use low-contrast elements** — icons AND text need strong contrast against the background; avoid light text on light backgrounds or dark text on dark backgrounds
- **NEVER use accent lines under titles** — these are a hallmark of AI-generated slides; use whitespace or background color instead

---

## QA (Required)

**Assume there are problems. Your job is to find them.**

Your first render is almost never correct. Approach QA as a bug hunt, not a confirmation step. If you found zero issues on first inspection, you weren't looking hard enough.

### Content QA

```bash
python -m markitdown output.pptx
```

Check for missing content, typos, wrong order.

**When using templates, check for leftover placeholder text:**

```bash
python -m markitdown output.pptx | grep -iE "xxxx|lorem|ipsum|this.*(page|slide).*layout"
```

If grep returns results, fix them before declaring success.

### Visual QA

**⚠️ USE SUBAGENTS** — even for 2-3 slides. You've been staring at the code and will see what you expect, not what's there. Subagents have fresh eyes.

Convert slides to images (see [Converting to Images](#converting-to-images)), then use this prompt:

```
Visually inspect these slides. Assume there are issues — find them.

Look for:
- Overlapping elements (text through shapes, lines through words, stacked elements)
- Text overflow or cut off at edges/box boundaries
- Decorative lines positioned for single-line text but title wrapped to two lines
- Source citations or footers colliding with content above
- Elements too close (< 0.3" gaps) or cards/sections nearly touching
- Uneven gaps (large empty area in one place, cramped in another)
- Insufficient margin from slide edges (< 0.5")
- Columns or similar elements not aligned consistently
- Low-contrast text (e.g., light gray text on cream-colored background)
- Low-contrast icons (e.g., dark icons on dark backgrounds without a contrasting circle)
- Text boxes too narrow causing excessive wrapping
- Leftover placeholder content

For each slide, list issues or areas of concern, even if minor.

Read and analyze these images:
1. /path/to/slide-01.jpg (Expected: [brief description])
2. /path/to/slide-02.jpg (Expected: [brief description])

Report ALL issues found, including minor ones.
```

### Verification Loop

1. Generate slides → Convert to images → Inspect
2. **List issues found** (if none found, look again more critically)
3. Fix issues
4. **Re-verify affected slides** — one fix often creates another problem
5. Repeat until a full pass reveals no new issues

**Do not declare success until you've completed at least one fix-and-verify cycle.**

---

## Converting to Images

Convert presentations to individual slide images for visual inspection:

On Param Pragya there is no `pdftoppm` (see Dependencies), so the rendering step
uses `pypdfium2`, which is installed and bundles its own PDF engine.

```bash
python scripts/office/soffice.py --headless --convert-to pdf output.pptx
pypdfium2 render output.pdf -o . --prefix slide- --scale 2
```

This creates `slide-1.jpg`, `slide-2.jpg`, etc. Note the numbering has no
zero-padding, unlike `pdftoppm`. `--scale` multiplies the 72 dpi baseline, so
`--scale 2` is 144 dpi and `--scale 4` is 288 dpi.

To re-render specific slides after fixes, pass a page range (1-based, inclusive):

```bash
pypdfium2 render output.pdf -o . --prefix slide-fixed- --scale 2 --pages N-M
```

---

## Dependencies

### Where the dependencies live on Param Pragya (verified 2026-08-06)

Nothing below needs installing. Everything lives in three places:

| What | Where | How to use it |
| --- | --- | --- |
| Python packages | `~/GraphWNO` conda env (py3.11) | run `~/GraphWNO/bin/python` — **do not** `conda activate`, conda is a module and is absent from batch shells |
| Binaries | `~/GraphWNO/bin`, symlinked into `~/bin` | already on PATH; nothing to export |
| npm packages | `~/.local/opt/node-v22.23.1-linux-x64/lib/node_modules` | must `export NODE_PATH=` that path, or `require()` fails |

To check whether something is present, without running anything:

```bash
ls ~/GraphWNO/lib/python3.11/site-packages | grep -i <package>   # Python
which <tool>                                                      # binaries
npm ls -g --depth=0                                               # npm
```

Any command that actually *runs* one of these is compute and belongs in a PBS
job — see skill `pragya-compute`.

For this skill specifically, in `~/GraphWNO`:
`python-pptx` 1.0.2, `Pillow` 12.3.0, `markitdown` 0.0.2, `defusedxml`, plus
`pypdfium2` 5.12.1 and `pymupdf` 1.28.0 for rendering slides to images. On the
npm side: `pptxgenjs` 3.12.0, `jszip` 3.10.1, `docx` 9.7.1, `pdf-lib` 1.17.1.
LibreOffice 26.2 is available as `soffice`, symlinked into `~/bin` (already on
PATH) and backed by a wrapper at `~/GraphWNO/bin/soffice` that execs the
extracted AppImage — `scripts/office/soffice.py` calls bare `soffice`, so that
wrapper is what makes it resolve.

Two gaps to plan around:

- **Poppler is not installed and is not worth installing** — it is conda-only,
  and conda solves are banned on the login node while installs on compute nodes
  are banned by the global contract (they do reach the proxy; the ban is
  discipline). Replace the `pdftoppm` calls in this skill with the `pypdfium2`
  CLI or PyMuPDF's `page.get_pixmap()`.
- **`pptxgenjs` is installed, but pinned to 3.12.0 — do not upgrade it.**
  Version 4.0.1 is installed-broken on this Node 22: its `loadNodeDeps` helper
  does `await import('node:fs')` and throws `Error: Not supported`, so
  `writeFile()` never produces a file. Verified 2026-08-06 (PBS job 44325).
  3.12.0 is the last 3.x and is what this skill's examples were written for.

**Using pptxgenjs (or any global npm package):** `require()` does not search the
global `node_modules`, so export this first or every `require` fails with
MODULE_NOT_FOUND:

```bash
export NODE_PATH=/home/scai/phd/aiz228171/.local/opt/node-v22.23.1-linux-x64/lib/node_modules
node your_script.js
```

`python-pptx` remains the better default — it needs no `NODE_PATH` dance and is
what the rest of this repo's tooling uses. Reach for pptxgenjs when you
specifically want its layout API.

**The "Icons" section of `pptxgenjs.md` will not work as written.** It needs
`react`, `react-dom`, `react-icons` and `sharp`; none are installed, and `sharp`
is a native package that would need its binaries fetched at install time. Use a
pre-made PNG/SVG asset instead, or ask before adding that dependency set.

Re-confirm the whole toolchain with `qsub ~/scratch/doctools_setup/run_verify.sh`.
It must print `RESULT: ALL CHECKS PASSED`.

### Installing from scratch

This is the recovery procedure for a broken install, not a setup step.

Before installing PPTX tooling on IITD HPC, follow the global AGENTS rule: do not run conda solves, Python installs, npm installs, or heavyweight package operations on a login node. Submit a short CPU PBS job, activate the target environment on the compute node, and install there.

Always run `proxies` before any network install/download. In PBS scripts, define it explicitly because aliases may not expand:

```bash
proxies() {
  p="http://10.10.78.61:3128"
  export HTTP_PROXY="$p" http_proxy="$p"
  export HTTPS_PROXY="$p" https_proxy="$p"
  export FTP_PROXY="$p" ftp_proxy="$p"
  export ALL_PROXY="$p" all_proxy="$p"
  export NO_PROXY="localhost,127.0.0.1,::1"
  export no_proxy="$NO_PROXY"
}
proxies
```

Typical installs:

```bash
source ~/.bashrc   # conda init lives here on Param Pragya
conda activate /home/scai/phd/aiz228171/GraphWNO
proxies

pip install "markitdown[pptx]" Pillow
npm install -g pptxgenjs
```

Prefer already installed tools before installing:

- `python -m markitdown` - text extraction
- `pptxgenjs` - creating from scratch
- LibreOffice (`soffice`) - PDF conversion via `scripts/office/soffice.py` when available
- `pypdfium2` - PDF to images (Poppler's `pdftoppm` is not installed here)

If conda/pip/npm downloads fail with proxy errors, confirm `HTTP_PROXY` and `HTTPS_PROXY` are set after `proxies`. If a standalone binary or local module is enough for the current task, prefer that over repeated broad environment solves.

If a supporting PBS job stays queued in `standard` for more than 5 minutes, cancel it and resubmit the same short job with `#PBS -q high` when compatible with the requested resources.
