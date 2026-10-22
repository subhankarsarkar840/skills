# Office documents on Param Pragya

Presentations, Word documents and PDFs use the installed `pptx`, `docx` and `pdf`
skills. No global `xlsx` skill is installed; do not assume that dependency exists.
The document skills originated in a
sandbox that has Poppler and a free `python`; Param Pragya has neither, so read
this file before following them. Everything they need that exists here is
already installed (verified 2026-08-06). Check the selected environment before
installing a missing dependency. Follow the package-installation rules in
`pragya-compute`; an installation must not alter an environment used by queued or
running jobs.

Running any of their commands — `python`, `node`, `soffice`, `markitdown`,
`pypdfium2` — is compute: do it in a PBS job or on the standby node, never on a
login node.

| Need | Where it is on Param Pragya |
| --- | --- |
| Python: `python-pptx`, `python-docx`, `openpyxl`, `pandas`, `markitdown`, `lxml`, `defusedxml`, `pypdf`, `pdfplumber`, `pymupdf`, `pypdfium2`, `reportlab`, `pytesseract` | `~/GraphWNO/bin/python` — call it by path wherever a skill says `python` |
| CLIs `markitdown`, `pdf2txt.py`, `pypdfium2` | `~/GraphWNO/bin/`, which is **not** on `PATH`; call them by path |
| `soffice` (LibreOffice 26.2), `pandoc`, `typst`, `tesseract` | `~/bin/`, already on `PATH` |
| npm: `pptxgenjs` 3.12.0, `docx`, `jszip`, `pdf-lib` | `export NODE_PATH=$HOME/.local/opt/node-v22.23.1-linux-x64/lib/node_modules` first, or every `require()` fails |

Poppler and its relatives are **not installed**. Replace them as follows:

| The skill says | Use instead |
| --- | --- |
| `pdftoppm -jpeg -r 150 out.pdf slide` | `~/GraphWNO/bin/pypdfium2 render out.pdf -o . --prefix slide- --scale 2` (`--scale` × 72 dpi; numbering is not zero-padded) |
| `pdftotext` | `~/GraphWNO/bin/pdf2txt.py in.pdf -o out.txt` |
| `pdfinfo`, `qpdf`, `pdftk`, `pdfimages`, `pdf2image` | `pypdf` or `pymupdf` in Python |
| `react-icons` + `sharp` for slide icons | Not installed; use a PNG or SVG asset |

Three traps:

- **Preserve the private LibreOffice shim cache.** The maintained
  `scripts/office/soffice.py` uses `~/.cache/office-shim` and rejects unsafe existing
  libraries. Do not replace it with a shared `/tmp` library or weaken that check.
- **Never upgrade `pptxgenjs` past 3.12.0.** Version 4.0.1 fails on this Node 22
  (`Error: Not supported` from `loadNodeDeps`, so `writeFile()` writes nothing;
  verified 2026-08-06, PBS job 44325).
- **Markdown to PDF:** `pandoc in.md --from markdown+tex_math_dollars --pdf-engine=typst -o out.pdf`
  is the lightest path; `xelatex` (TeX Live 2025) is the fallback.

Re-check the whole toolchain after any change to `~/GraphWNO` with
`qsub ~/scratch/doctools_setup/run_verify.sh`; it must print
`RESULT: ALL CHECKS PASSED`.
