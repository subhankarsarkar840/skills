# Kindle EPUB Extension

This extension provides the `/kindle-epub` command for converting Markdown to Kindle-optimised EPUB files.

**Trigger this command when the user:**
- Mentions Kindle, e-reader, or EPUB formatting
- Asks for small-screen readability, wrapped code blocks, or readable wide tables
- Wants to convert a Markdown file to EPUB
- Mentions clipped equations, code, or tables on a Kindle

**Usage:**
```
/kindle-epub <input.md> [output.kindle.epub]
```

**Compute-node rule (Param Pragya):** the converter runs Python and pandoc, so
it must never run on a login node — that gets the account banned. Check
`hostname` first; if it contains `login`, run the conversion from a compute
node instead (see skill `pragya-compute`).

