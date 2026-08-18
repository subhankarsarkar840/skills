#!/usr/bin/env python3
"""
One-shot Kindle EPUB builder for Markdown files.

Pipeline:
1. Markdown -> HTML via pandoc with webtex SVG equation URLs.
2. Download equations locally (parallel), rewrite img src to local files.
3. Mark inline/display equations for CSS alignment.
4. HTML -> EPUB via pandoc.
5. Patch wide tables in EPUB to stacked card layout for small screens.
6. Replace embedded stylesheet with kindle-balanced.css.
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from bs4 import BeautifulSoup


def run(cmd: list[str], cwd: Path | None = None) -> None:
    subprocess.run(cmd, cwd=cwd, check=True)


def ensure_pandoc() -> None:
    if shutil.which("pandoc") is None:
        raise RuntimeError("pandoc not found in PATH")


def build_intermediate_html(md_path: Path, html_path: Path, title: str) -> None:
    # webtex points math to SVG URLs (better quality than PNG on retina screens)
    run(
        [
            "pandoc",
            str(md_path),
            "-s",
            "--toc",
            "--no-highlight",
            "--webtex=https://latex.codecogs.com/svg.image?",
            f"--metadata=title:{title}",
            "-o",
            str(html_path),
        ]
    )


def _download_one(i: int, url: str, out_dir: Path) -> tuple[str, str, bool]:
    out_file = out_dir / f"eq_{i:04d}.svg"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            out_file.write_bytes(resp.read())
        return url, f"images/{out_file.name}", True
    except Exception:
        return url, url, False


def localize_equations(html_in: Path, html_out: Path, images_dir: Path) -> None:
    text = html_in.read_text(encoding="utf-8")

    src_pat = re.compile(r'src="(https://latex\.codecogs\.com/svg\.image\?[^"\'<>\s]+)"')
    urls = src_pat.findall(text)
    uniq_urls: list[str] = []
    seen = set()
    for u in urls:
        if u not in seen:
            seen.add(u)
            uniq_urls.append(u)

    url_to_local: dict[str, str] = {}
    failed_urls: list[str] = []
    with ThreadPoolExecutor(max_workers=16) as ex:
        futures = [ex.submit(_download_one, i, u, images_dir) for i, u in enumerate(uniq_urls, 1)]
        for fut in as_completed(futures):
            url, local, ok = fut.result()
            url_to_local[url] = local
            if not ok:
                failed_urls.append(url)

    # A failed download leaves the remote URL in place, and a remote URL inside
    # an EPUB will not render on an offline Kindle — so fail the build instead
    # of shipping a book with invisible equations.
    if failed_urls:
        shown = "\n  ".join(failed_urls[:5])
        raise RuntimeError(
            f"{len(failed_urls)} of {len(uniq_urls)} equation downloads failed; "
            f"first failures:\n  {shown}"
        )

    # Replace only src attributes, not alt/title text.
    text = src_pat.sub(lambda m: f'src="{url_to_local.get(m.group(1), m.group(1))}"', text)

    soup = BeautifulSoup(text, "html.parser")

    # Tag all local equation images first.
    eq_imgs = [
        img
        for img in soup.find_all("img")
        if isinstance(img.get("src"), str) and img["src"].startswith("images/eq_")
    ]
    for img in eq_imgs:
        classes = set(img.get("class", []))
        classes.add("eq-math")
        img["class"] = sorted(classes)

    # Display-equation pattern from pandoc webtex HTML: <p><br/><img .../><br/></p>
    for p in soup.find_all("p"):
        # Match a paragraph that effectively only contains one equation image (plus <br>).
        imgs = [c for c in p.find_all("img", recursive=False) if c.get("src", "").startswith("images/eq_")]
        if len(imgs) == 1:
            text_only = p.get_text("", strip=True)
            if text_only == "":
                p_classes = set(p.get("class", []))
                p_classes.add("eq-display")
                p["class"] = sorted(p_classes)
                classes = set(imgs[0].get("class", []))
                classes.add("eq-display")
                imgs[0]["class"] = sorted(classes)

    # Remaining equation images are inline.
    for img in eq_imgs:
        classes = set(img.get("class", []))
        if "eq-display" not in classes:
            classes.add("eq-inline")
        img["class"] = sorted(classes)

    html_out.write_text(str(soup), encoding="utf-8")


def html_to_epub(html_path: Path, epub_path: Path, css_path: Path, title: str) -> None:
    run(
        [
            "pandoc",
            str(html_path),
            "-o",
            str(epub_path),
            "--toc",
            "--epub-chapter-level=2",
            f"--css={css_path}",
            f"--metadata=title:{title}",
        ],
        cwd=html_path.parent,
    )


def patch_epub_tables(epub_path: Path, css_path: Path) -> None:
    with tempfile.TemporaryDirectory(prefix="epub_patch_") as tdir:
        troot = Path(tdir)
        unzip_root = troot / "unz"
        unzip_root.mkdir(parents=True, exist_ok=True)

        with zipfile.ZipFile(epub_path, "r") as zf:
            zf.extractall(unzip_root)

        text_dir = unzip_root / "EPUB" / "text"
        for xhtml in sorted(text_dir.glob("*.xhtml")):
            soup = BeautifulSoup(xhtml.read_text(encoding="utf-8"), "html.parser")
            touched = False

            for table in soup.find_all("table"):
                headers: list[str] = []
                thead = table.find("thead")
                if thead:
                    hrow = thead.find("tr")
                    if hrow:
                        headers = [h.get_text(" ", strip=True) for h in hrow.find_all("th")]
                if not headers:
                    first_row = table.find("tr")
                    if first_row:
                        headers = [c.get_text(" ", strip=True) for c in first_row.find_all(["th", "td"])]

                ncols = len(headers)
                if ncols <= 3:
                    continue

                cls = table.get("class", [])
                if "wide-table" not in cls:
                    cls.append("wide-table")
                    table["class"] = cls
                    touched = True

                for cg in table.find_all("colgroup"):
                    cg.decompose()
                    touched = True

                if table.has_attr("style"):
                    del table["style"]
                    touched = True

                body = table.find("tbody") or table
                for tr in body.find_all("tr"):
                    # Skip header-only rows.
                    if tr.find("th") and not tr.find("td"):
                        continue
                    for i, td in enumerate(tr.find_all("td")):
                        label = headers[i] if i < len(headers) and headers[i] else f"Column {i+1}"
                        if td.get("data-label") != label:
                            td["data-label"] = label
                            touched = True
                        if td.has_attr("style"):
                            del td["style"]
                            touched = True

            if touched:
                xhtml.write_text(str(soup), encoding="utf-8")

        # Replace CSS with the latest local style rules.
        shutil.copy2(css_path, unzip_root / "EPUB" / "styles" / "stylesheet1.css")

        # Repack EPUB (mimetype must be first and uncompressed).
        out_tmp = epub_path.with_suffix(".tmp.epub")
        if out_tmp.exists():
            out_tmp.unlink()
        with zipfile.ZipFile(out_tmp, "w") as zf:
            zf.write(unzip_root / "mimetype", "mimetype", compress_type=zipfile.ZIP_STORED)
            for p in sorted(unzip_root.rglob("*")):
                if p.is_dir():
                    continue
                rel = p.relative_to(unzip_root).as_posix()
                if rel == "mimetype":
                    continue
                zf.write(p, rel, compress_type=zipfile.ZIP_DEFLATED)
        out_tmp.replace(epub_path)


def default_title(md_path: Path) -> str:
    for line in md_path.read_text(encoding="utf-8").splitlines():
        if line.startswith("# "):
            return line[2:].strip()
    return md_path.stem


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Build a Kindle small-screen friendly EPUB from Markdown in one shot."
    )
    parser.add_argument("input_md", help="Input markdown file")
    parser.add_argument(
        "-o",
        "--output",
        help="Output EPUB path (default: <input>.kindle.epub)",
    )
    parser.add_argument(
        "--title",
        help="Book title metadata (default: first Markdown H1 or filename)",
    )
    parser.add_argument(
        "--css",
        help="CSS file path (default: ../assets/kindle-balanced.css relative to this script)",
    )
    args = parser.parse_args()

    md_path = Path(args.input_md).resolve()
    if not md_path.exists():
        raise FileNotFoundError(f"Input file not found: {md_path}")

    script_dir = Path(__file__).resolve().parent
    css_path = (
        Path(args.css).resolve()
        if args.css
        else script_dir.parent / "assets" / "kindle-balanced.css"
    )
    if not css_path.exists():
        raise FileNotFoundError(f"CSS file not found: {css_path}")

    out_path = Path(args.output).resolve() if args.output else md_path.with_suffix(".kindle.epub")
    title = args.title or default_title(md_path)

    ensure_pandoc()

    with tempfile.TemporaryDirectory(prefix="kindle_one_shot_") as tdir:
        troot = Path(tdir)
        html_raw = troot / "source.webtex.svg.html"
        html_local = troot / "source.webtex.svg.local.html"
        images_dir = troot / "images"
        images_dir.mkdir(parents=True, exist_ok=True)

        build_intermediate_html(md_path, html_raw, title)
        localize_equations(html_raw, html_local, images_dir)
        html_to_epub(html_local, out_path, css_path, title)
        patch_epub_tables(out_path, css_path)

    print(f"OK: {out_path}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as e:
        print(f"ERROR: {e}", file=sys.stderr)
        raise
