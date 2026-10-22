---
name: pdf
description: Use this skill whenever the user wants to do anything with PDF files. This includes reading or extracting text/tables from PDFs, combining or merging multiple PDFs into one, splitting PDFs apart, rotating pages, adding watermarks, creating new PDFs, filling PDF forms, encrypting/decrypting PDFs, extracting images, and OCR on scanned PDFs to make them searchable. If the user mentions a .pdf file or asks to produce one, use this skill.
license: Proprietary. LICENSE.txt has complete terms
---

# PDF Processing Guide

Before executing commands on Param Pragya, load `pragya-compute` and its
`references/office_docs.md`. Document processing requires a PBS compute node and both
hostname and job-ID checks. Use `response-readability` for authored prose and canonical
research records for reported results. Standalone PDF work does not require a unit.

## Overview

This guide covers essential PDF processing operations using Python libraries and command-line tools.

**`REFERENCE.md` and `FORMS.md` do not exist in this copy of the skill**, and
`scripts/` is empty — verified 2026-08-06. Ignore any instruction below to read
them. For form filling, work directly from `pypdf`'s form API
(`reader.get_fields()`, `writer.update_page_form_field_values()`); do not go
looking for FORMS.md or report it as missing mid-task.

## Quick Start

```python
from pypdf import PdfReader, PdfWriter

# Read a PDF
reader = PdfReader("document.pdf")
print(f"Pages: {len(reader.pages)}")

# Extract text
text = ""
for page in reader.pages:
    text += page.extract_text()
```

## Where the dependencies live on Param Pragya (verified 2026-08-06)

Nothing in this skill needs installing. Everything lives in three places:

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
job — see skill `pragya-compute`. That includes a one-line `python -c` import
check.

- Python: `pypdf` 6.14.2, `pymupdf` 1.28.0, `pdfplumber` 0.11.10, `reportlab`
  5.0.0, `pypdfium2` 5.12.1, `pytesseract` 0.3.13, `pdfminer.six`, `Pillow` 12.3.0
- Binaries: `pandoc` 3.10, `typst` 0.14.2, `soffice` (LibreOffice 26.2),
  `tesseract` 5.5.2, `xelatex` (TeX Live 2025), `gs` (ghostscript)

`pandoc`, `typst`, `soffice` and `tesseract` are symlinked into `~/bin`, which is
on PATH already, so they work from any shell without activating the env.

**Use the installed alternatives to Poppler.** The supported toolchain already
provides the following operations, so a Poppler installation is unnecessary:

| Instead of | Use |
| --- | --- |
| `pdftoppm` | `pypdfium2 render in.pdf -o . --prefix page- --scale 2` (`--scale` × 72 dpi), or `page.get_pixmap()` in PyMuPDF |
| `pdftotext` | `pymupdf` CLI, or `pdf2txt.py` from pdfminer.six |
| `pdfinfo` | `len(pypdf.PdfReader(path).pages)` |

Re-confirm the whole toolchain — imports, binaries, conversions and an OCR
round-trip — with `qsub ~/scratch/doctools_setup/run_verify.sh`. It must print
`RESULT: ALL CHECKS PASSED`.

### Markdown to PDF Conversion (pandoc + typst preferred)

Use this for `.md` to `.pdf` generation. On IITD HPC, prefer the lightweight Pandoc + Typst path over a full TeX install when possible.

```bash
pandoc input.md --from markdown+tex_math_dollars --pdf-engine=typst -V fontsize=10pt -o output.pdf

# Validate — pdfinfo does not exist here, so count pages with pypdf
python -c "import pypdf, sys; print(len(pypdf.PdfReader(sys.argv[1]).pages), 'pages')" output.pdf
```

If Typst rejects a template variable such as `margin`, rerun without that variable first; Pandoc's Typst template support differs from LaTeX's `geometry` variables.

### Efficient Tool Installation on IITD HPC

Read "What is already installed" above first — as of 2026-08-06 nothing below
needs doing. This section is the recovery procedure for a broken or missing
install, not a setup step.

Package installation is allowed on login and compute nodes through the proxy, as
specified by `pragya-compute`. Never alter an environment used by queued or running
jobs. Conversion and import checks are compute and have no login-node exemption.

Always run `proxies` before network installs/downloads. In PBS scripts, aliases may not expand, so define and call the function explicitly:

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

If conda/micromamba fails with `HTTP 000 CONNECTION FAILED`, certificate errors, or malformed repodata through the IITD proxy, avoid spending time on repeated solves. Prefer verified standalone binaries:

```bash
install_root="/home/scai/phd/aiz228171/GraphWNO"
mkdir -p "${install_root}/bin"

# Use current upstream versions and SHA256 values.
curl -fLk --retry 5 --retry-delay 2 "http://github.com/jgm/pandoc/releases/download/<VERSION>/pandoc-<VERSION>-linux-amd64.tar.gz" -o /tmp/pandoc.tar.gz
curl -fLk --retry 5 --retry-delay 2 "http://github.com/typst/typst/releases/download/v<VERSION>/typst-x86_64-unknown-linux-musl.tar.xz" -o /tmp/typst.tar.xz
sha256sum -c checksums.txt
tar -xzf /tmp/pandoc.tar.gz -C /tmp
tar -xJf /tmp/typst.tar.xz -C /tmp
cp /tmp/pandoc-*/bin/pandoc "${install_root}/bin/pandoc"
cp /tmp/typst-*/typst "${install_root}/bin/typst"
chmod +x "${install_root}/bin/pandoc" "${install_root}/bin/typst"
```

Through the IITD proxy, `http://github.com/...` release URLs can work better than direct `https://github.com/...` URLs because the proxy handles the initial HTTP request and follows redirects.

Choose resources and any queue fallback through `pragya-compute`; do not assume that
the charged `high` queue is the next choice.

### Markdown to PDF Conversion (pandoc + xelatex fallback)

Use this only when Typst cannot handle the document and a TeX engine is already available.

```bash
pandoc input.md -o output.pdf --pdf-engine=xelatex
pandoc input.md -o output.pdf --pdf-engine=xelatex -V geometry:margin=0.45in
```

---

## Python Libraries

### pypdf - Basic Operations

#### Merge PDFs
```python
from pypdf import PdfWriter, PdfReader

writer = PdfWriter()
for pdf_file in ["doc1.pdf", "doc2.pdf", "doc3.pdf"]:
    reader = PdfReader(pdf_file)
    for page in reader.pages:
        writer.add_page(page)

with open("merged.pdf", "wb") as output:
    writer.write(output)
```

#### Split PDF
```python
reader = PdfReader("input.pdf")
for i, page in enumerate(reader.pages):
    writer = PdfWriter()
    writer.add_page(page)
    with open(f"page_{i+1}.pdf", "wb") as output:
        writer.write(output)
```

#### Extract Metadata
```python
reader = PdfReader("document.pdf")
meta = reader.metadata
print(f"Title: {meta.title}")
print(f"Author: {meta.author}")
print(f"Subject: {meta.subject}")
print(f"Creator: {meta.creator}")
```

#### Rotate Pages
```python
reader = PdfReader("input.pdf")
writer = PdfWriter()

page = reader.pages[0]
page.rotate(90)  # Rotate 90 degrees clockwise
writer.add_page(page)

with open("rotated.pdf", "wb") as output:
    writer.write(output)
```

---

### pdfplumber - Text and Table Extraction

#### Extract Text with Layout
```python
import pdfplumber

with pdfplumber.open("document.pdf") as pdf:
    for page in pdf.pages:
        text = page.extract_text()
        print(text)
```

#### Extract Tables
```python
with pdfplumber.open("document.pdf") as pdf:
    for i, page in enumerate(pdf.pages):
        tables = page.extract_tables()
        for j, table in enumerate(tables):
            print(f"Table {j+1} on page {i+1}:")
            for row in table:
                print(row)
```

#### Advanced Table Extraction
```python
import pandas as pd

with pdfplumber.open("document.pdf") as pdf:
    all_tables = []
    for page in pdf.pages:
        tables = page.extract_tables()
        for table in tables:
            if table:  # Check if table is not empty
                df = pd.DataFrame(table[1:], columns=table[0])
                all_tables.append(df)

# Combine all tables
if all_tables:
    combined_df = pd.concat(all_tables, ignore_index=True)
    combined_df.to_excel("extracted_tables.xlsx", index=False)
```

---

### reportlab - Create PDFs

#### Basic PDF Creation
```python
from reportlab.lib.pagesizes import letter
from reportlab.pdfgen import canvas

c = canvas.Canvas("hello.pdf", pagesize=letter)
width, height = letter

# Add text
c.drawString(100, height - 100, "Hello World!")
c.drawString(100, height - 120, "This is a PDF created with reportlab")

# Add a line
c.line(100, height - 140, 400, height - 140)

# Save
c.save()
```

#### Create PDF with Multiple Pages
```python
from reportlab.lib.pagesizes import letter
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, PageBreak
from reportlab.lib.styles import getSampleStyleSheet

doc = SimpleDocTemplate("report.pdf", pagesize=letter)
styles = getSampleStyleSheet()
story = []

# Add content
title = Paragraph("Report Title", styles['Title'])
story.append(title)
story.append(Spacer(1, 12))

body = Paragraph("This is the body of the report. " * 20, styles['Normal'])
story.append(body)
story.append(PageBreak())

# Page 2
story.append(Paragraph("Page 2", styles['Heading1']))
story.append(Paragraph("Content for page 2", styles['Normal']))

# Build PDF
doc.build(story)
```

#### Subscripts and Superscripts

**IMPORTANT**: Never use Unicode subscript/superscript characters (₀₁₂₃₄₅₆₇₈₉, ⁰¹²³⁴⁵⁶⁷⁸⁹) in ReportLab PDFs. The built-in fonts do not include these glyphs, causing them to render as solid black boxes.

Instead, use ReportLab's XML markup tags in Paragraph objects:
```python
from reportlab.platypus import Paragraph
from reportlab.lib.styles import getSampleStyleSheet

styles = getSampleStyleSheet()

# Subscripts: use <sub> tag
chemical = Paragraph("H<sub>2</sub>O", styles['Normal'])

# Superscripts: use <super> tag
squared = Paragraph("x<super>2</super> + y<super>2</super>", styles['Normal'])
```

For canvas-drawn text (not Paragraph objects), manually adjust font size and position rather than using Unicode subscripts/superscripts.

---

## Command-Line Tools

### Text extraction — pdf2txt.py, not pdftotext

poppler-utils is not installed on Param Pragya, so `pdftotext` is unavailable.
`pdf2txt.py` ships with pdfminer.six in `~/GraphWNO/bin` and covers the same
cases.

```bash
# Extract text
pdf2txt.py input.pdf -o output.txt

# Extract text preserving layout
pdf2txt.py -L 0.5 input.pdf -o output.txt

# Extract specific pages (0-based page numbers)
pdf2txt.py -p 0,1,2,3,4 input.pdf -o output.txt
```

### qpdf — NOT installed on Param Pragya

`qpdf` is not available here. Every operation below has a `pypdf` equivalent in
the Python Libraries section above; use those instead. Kept for reference in case
the skill is used on another machine.

```bash
# Merge PDFs
qpdf --empty --pages file1.pdf file2.pdf -- merged.pdf

# Split pages
qpdf input.pdf --pages . 1-5 -- pages1-5.pdf
qpdf input.pdf --pages . 6-10 -- pages6-10.pdf

# Rotate pages
qpdf input.pdf output.pdf --rotate=+90:1  # Rotate page 1 by 90 degrees

# Remove password
qpdf --password=mypassword --decrypt encrypted.pdf decrypted.pdf
```

### pdftk — NOT installed on Param Pragya

Like qpdf, use the `pypdf` equivalents above instead.
```bash
# Merge
pdftk file1.pdf file2.pdf cat output merged.pdf

# Split
pdftk input.pdf burst

# Rotate
pdftk input.pdf rotate 1east output rotated.pdf
```

---

## Common Tasks

### Extract Text from Scanned PDFs (OCR)

Works on Param Pragya — verified end to end 2026-08-06. `tesseract` 5.5.2 is
installed with **deu, eng, fin, fra, osd, por, rus, spa**, and `pytesseract`
0.3.13 is in `~/GraphWNO`.

Do **not** use `pdf2image` as the upstream recipe does — it needs poppler, which
is not installed. Rasterize with `pypdfium2` instead:

```python
import pypdfium2
import pytesseract

document = pypdfium2.PdfDocument("scanned.pdf")

text = ""
for page_number, page in enumerate(document, start=1):
    # scale is a multiple of 72 dpi; 4 (288 dpi) reads reliably, 2 is marginal
    image = page.render(scale=4).to_pil()
    text += f"Page {page_number}:\n"
    text += pytesseract.image_to_string(image)
    text += "\n\n"

print(text)
```

For a non-English document pass the language code, e.g.
`pytesseract.image_to_string(image, lang="deu")`. `pytesseract.get_languages()`
lists what is installed; anything outside the eight above needs a new tessdata
file and is a separate install task.

The `tesseract` on PATH is a wrapper at `~/GraphWNO/bin/tesseract` (symlinked
into `~/bin`) that execs an extracted AppImage under `~/opt/tesseract/`. If OCR
suddenly fails with "tesseract not found", check that wrapper first.

### Add Watermark
```python
from pypdf import PdfReader, PdfWriter

# Create watermark (or load existing)
watermark = PdfReader("watermark.pdf").pages[0]

# Apply to all pages
reader = PdfReader("document.pdf")
writer = PdfWriter()

for page in reader.pages:
    page.merge_page(watermark)
    writer.add_page(page)

with open("watermarked.pdf", "wb") as output:
    writer.write(output)
```

### Extract Images

`pdfimages` is poppler-utils and is not installed here. Use PyMuPDF, which is.

```python
import pymupdf  # PyMuPDF

document = pymupdf.open("input.pdf")
for page_index in range(document.page_count):
    for image_index, image in enumerate(document[page_index].get_images(full=True)):
        xref = image[0]
        pixmap = pymupdf.Pixmap(document, xref)
        pixmap.save(f"output_prefix-{page_index}-{image_index}.png")
```

### Password Protection
```python
from pypdf import PdfReader, PdfWriter

reader = PdfReader("input.pdf")
writer = PdfWriter()

for page in reader.pages:
    writer.add_page(page)

# Add password
writer.encrypt("userpassword", "ownerpassword")

with open("encrypted.pdf", "wb") as output:
    writer.write(output)
```

---

## Quick Reference

| Task | Best Tool | Command/Code |
|------|-----------|--------------|
| Merge PDFs | pypdf | `writer.add_page(page)` |
| Split PDFs | pypdf | One page per file |
| Extract text | pdfplumber | `page.extract_text()` |
| Extract tables | pdfplumber | `page.extract_tables()` |
| Create PDFs | reportlab | Canvas or Platypus |
| Convert Markdown to PDF | pandoc + xelatex | `pandoc input.md -o output.pdf --pdf-engine=xelatex` |
| Command line merge | pypdf | qpdf is not installed on Param Pragya |
| PDF to images | pypdfium2 | `pypdfium2 render in.pdf -o . --scale 2` |
| OCR scanned PDFs | pytesseract | Rasterize with pypdfium2 first, not pdf2image |
| Fill PDF forms | pypdf | `get_fields()` / `update_page_form_field_values()` |

## Next Steps

`REFERENCE.md` and `FORMS.md` are not present in this copy of the skill, so the
upstream pointers to them have been removed. Use instead:

- pypdfium2: `pypdfium2 --help`, and the `PdfDocument` / `page.render()` API
- Form filling: `pypdf`'s form API, shown in the Common Tasks table above
- `pdf-lib` 1.17.1 **is** installed globally, but `require()` cannot find it
  unless `NODE_PATH` is set — see below. Prefer `pypdf`; reach for pdf-lib only
  for things it cannot do.

### Using the JavaScript libraries

Globally installed npm packages are not on `require()`'s search path. Export
this first or every `require` fails with MODULE_NOT_FOUND:

```bash
export NODE_PATH=/home/scai/phd/aiz228171/.local/opt/node-v22.23.1-linux-x64/lib/node_modules
node your_script.js
```
