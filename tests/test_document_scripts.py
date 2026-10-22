"""Regression checks for the docx, pptx, and kindle-epub scripts.

Run from a compute node (never a login node):

    $HOME/GraphWNO/bin/python ~/skills/tests/test_document_scripts.py

Covers the 2026-08-18/19 maintenance waves. Checks, each independent:
1.  every maintained file byte-compiles;
2.  unpack refuses a non-empty output directory and round-trips into a fresh one;
3.  pack leaves the caller's input directory byte-identical, with and without
    validation;
4.  accept_changes reports an error when LibreOffice times out with tracked
    changes still present, and success when the timed-out output is clean;
5.  the soffice shim refuses a pre-existing world-writable .so;
6.  the kindle equation localizer raises on a failed download and rewrites
    sources on a successful one;
7.  comment.py refuses a reply whose parent does not exist BEFORE writing
    anything, escapes author metadata, and rejects malformed comment text;
8.  add_slide.py registers the new slide in presentation.xml itself;
9.  clean.py --dry-run reports without removing.
"""

import hashlib
import py_compile
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

SKILLS = Path(__file__).resolve().parent.parent
DOCX_SCRIPTS = SKILLS / "docx" / "scripts"
PPTX_SCRIPTS = SKILLS / "pptx" / "scripts"
OFFICE_DIR = DOCX_SCRIPTS / "office"

sys.path.insert(0, str(PPTX_SCRIPTS))
sys.path.insert(0, str(DOCX_SCRIPTS))
sys.path.insert(0, str(OFFICE_DIR))

CHECKED_FILES = [
    SKILLS / "docx/scripts/office/soffice.py",
    SKILLS / "pptx/scripts/office/soffice.py",
    SKILLS / "docx/scripts/office/pack.py",
    SKILLS / "pptx/scripts/office/pack.py",
    SKILLS / "docx/scripts/office/unpack.py",
    SKILLS / "pptx/scripts/office/unpack.py",
    SKILLS / "docx/scripts/accept_changes.py",
    SKILLS / "docx/scripts/comment.py",
    SKILLS / "pptx/scripts/add_slide.py",
    SKILLS / "pptx/scripts/clean.py",
    SKILLS / "kindle-epub/scripts/make_kindle_epub.py",
]

CONTENT_TYPES_XML = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
    "</Types>"
)
RELS_XML = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
    "</Relationships>"
)
DOCUMENT_WITH_TRACKED_CHANGE = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:body><w:p><w:ins w:id="1" w:author="A" w:date="2026-08-18T00:00:00Z">'
    "<w:r><w:t>added</w:t></w:r></w:ins></w:p>"
    "<w:p><w:r><w:t>hello</w:t></w:r></w:p></w:body></w:document>"
)
DOCUMENT_CLEAN = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    "<w:body><w:p><w:r><w:t>hello</w:t></w:r></w:p></w:body></w:document>"
)

passed = []
failed = []


def check(name, fn):
    try:
        fn()
        passed.append(name)
        print(f"PASS {name}")
    except Exception as e:
        failed.append((name, e))
        print(f"FAIL {name}: {e!r}")


def build_docx(path: Path, document_xml: str) -> None:
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("[Content_Types].xml", CONTENT_TYPES_XML)
        zf.writestr("_rels/.rels", RELS_XML)
        zf.writestr("word/document.xml", document_xml)


def build_pptx_tree(root: Path, orphan_slide: bool = False) -> None:
    """A minimal unpacked PPTX: one registered slide, optionally one orphan."""
    (root / "ppt" / "slides" / "_rels").mkdir(parents=True)
    (root / "ppt" / "_rels").mkdir(parents=True)
    slide_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"'
        ' xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
        ' xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
        "<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/>"
        "</p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sld>"
    )
    (root / "ppt" / "slides" / "slide1.xml").write_text(slide_xml, encoding="utf-8")
    slide_override = (
        '<Override PartName="/ppt/slides/slide1.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>'
    )
    if orphan_slide:
        (root / "ppt" / "slides" / "slide2.xml").write_text(slide_xml, encoding="utf-8")
        slide_override += (
            '<Override PartName="/ppt/slides/slide2.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>'
        )
    (root / "[Content_Types].xml").write_text(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        f"{slide_override}</Types>",
        encoding="utf-8",
    )
    (root / "ppt" / "presentation.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"'
        ' xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>',
        encoding="utf-8",
    )
    (root / "ppt" / "_rels" / "presentation.xml.rels").write_text(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide"'
        ' Target="slides/slide1.xml"/></Relationships>',
        encoding="utf-8",
    )


def tree_hashes(directory: Path) -> dict:
    result = {}
    for f in sorted(directory.rglob("*")):
        if f.is_file():
            result[str(f.relative_to(directory))] = hashlib.sha256(
                f.read_bytes()
            ).hexdigest()
    return result


def check_compiles():
    for f in CHECKED_FILES:
        py_compile.compile(str(f), doraise=True)


def check_unpack():
    from unpack import unpack

    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        docx = td / "sample.docx"
        build_docx(docx, DOCUMENT_CLEAN)

        fresh = td / "fresh"
        _, message = unpack(str(docx), str(fresh), merge_runs=False, simplify_redlines=False)
        assert not message.startswith("Error"), f"fresh unpack refused: {message}"
        assert (fresh / "word" / "document.xml").exists(), "round-trip missing document.xml"

        _, message = unpack(str(docx), str(fresh), merge_runs=False, simplify_redlines=False)
        assert message.startswith("Error") and "not empty" in message, (
            f"non-empty dir accepted: {message}"
        )

        file_target = td / "afile"
        file_target.write_text("x")
        _, message = unpack(str(docx), str(file_target), merge_runs=False, simplify_redlines=False)
        assert message.startswith("Error") and "not a directory" in message, (
            f"file target accepted: {message}"
        )


def check_pack():
    from pack import pack
    from unpack import unpack

    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        original = td / "orig.docx"
        build_docx(original, DOCUMENT_CLEAN)
        unpacked = td / "unpacked"
        unpack(str(original), str(unpacked), merge_runs=False, simplify_redlines=False)

        before = tree_hashes(unpacked)
        _, message_novalidate = pack(str(unpacked), str(td / "out1.docx"), validate=False)
        assert before == tree_hashes(unpacked), "pack(validate=False) mutated the input"
        assert not message_novalidate.startswith("Error"), message_novalidate
        with zipfile.ZipFile(td / "out1.docx") as zf:
            assert "word/document.xml" in zf.namelist()

        pack(str(unpacked), str(td / "out2.docx"), original_file=str(original), validate=True)
        assert before == tree_hashes(unpacked), "pack(validate=True) mutated the input"


def check_accept_changes_timeout():
    import accept_changes as ac

    original_run = ac.subprocess.run
    original_setup = ac._setup_libreoffice_macro

    def fake_run(cmd, **kwargs):
        raise subprocess.TimeoutExpired(cmd, kwargs.get("timeout", 30))

    try:
        ac._setup_libreoffice_macro = lambda: True
        ac.subprocess.run = fake_run

        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            tracked = td / "tracked.docx"
            build_docx(tracked, DOCUMENT_WITH_TRACKED_CHANGE)
            out = td / "out.docx"
            _, message = ac.accept_changes(str(tracked), str(out))
            assert message.startswith("Error"), (
                f"timeout with remaining changes reported as: {message}"
            )
            assert not out.exists(), "unconverted output survived the timeout error"

            clean_docx = td / "clean.docx"
            build_docx(clean_docx, DOCUMENT_CLEAN)
            out2 = td / "out2.docx"
            _, message = ac.accept_changes(str(clean_docx), str(out2))
            assert message.startswith("Successfully"), (
                f"clean timed-out output reported as: {message}"
            )
            assert out2.exists()
    finally:
        ac.subprocess.run = original_run
        ac._setup_libreoffice_macro = original_setup


def check_shim_library_permissions(shim_module):
    """Verify rejection of an unsafe disposable library and acceptance after repair."""
    shim_module._SHIM_SO.write_bytes(b"not a real shared object")
    shim_module._SHIM_SO.chmod(0o666)
    try:
        shim_module._ensure_shim()
        raise AssertionError("world-writable shim was accepted")
    except RuntimeError:
        pass
    shim_module._SHIM_SO.chmod(0o600)
    assert shim_module._ensure_shim() == shim_module._SHIM_SO


def check_shim_refusal():
    import soffice as so

    assert str(so._SHIM_DIR).startswith(str(Path.home())), (
        f"shim dir not private: {so._SHIM_DIR}"
    )
    original_shim_directory = so._SHIM_DIR
    original_shim_library = so._SHIM_SO
    # Test unsafe permissions only on a disposable library, never the user's cache.
    try:
        with tempfile.TemporaryDirectory() as temporary_directory:
            so._SHIM_DIR = Path(temporary_directory)
            so._SHIM_SO = so._SHIM_DIR / "lo_socket_shim.so"
            check_shim_library_permissions(so)
    finally:
        so._SHIM_DIR = original_shim_directory
        so._SHIM_SO = original_shim_library


def check_kindle_failure_path():
    sys.path.insert(0, str(SKILLS / "kindle-epub" / "scripts"))
    import make_kindle_epub as mk

    html = (
        "<html><body>"
        '<p><img src="https://latex.codecogs.com/svg.image?a%2Bb"/></p>'
        '<p><img src="https://latex.codecogs.com/svg.image?c%2Bd"/></p>'
        "</body></html>"
    )
    original_download = mk._download_one
    try:
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            html_in = td / "in.html"
            html_in.write_text(html, encoding="utf-8")
            images = td / "images"
            images.mkdir()

            mk._download_one = lambda i, url, out_dir: (url, url, False)
            try:
                mk.localize_equations(html_in, td / "out.html", images)
                raise AssertionError("failed downloads did not raise")
            except RuntimeError as e:
                assert "downloads failed" in str(e)

            def fake_success(i, url, out_dir):
                out_file = out_dir / f"eq_{i:04d}.svg"
                out_file.write_text("<svg/>")
                return url, f"images/{out_file.name}", True

            mk._download_one = fake_success
            out_html = td / "out2.html"
            mk.localize_equations(html_in, out_html, images)
            text = out_html.read_text(encoding="utf-8")
            assert "codecogs" not in text, "remote URL survived a successful localize"
            assert "images/eq_0001.svg" in text
    finally:
        mk._download_one = original_download


def check_comment_safety():
    import comment as cm

    assert (DOCX_SCRIPTS / "templates" / "comments.xml").exists(), (
        "the comment templates directory is missing"
    )
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        (td / "word").mkdir()
        (td / "word" / "document.xml").write_text(DOCUMENT_CLEAN, encoding="utf-8")
        (td / "_rels").mkdir()
        (td / "_rels" / ".rels").write_text(RELS_XML, encoding="utf-8")
        (td / "[Content_Types].xml").write_text(CONTENT_TYPES_XML, encoding="utf-8")

        # A reply to a parent that does not exist must fail before any write.
        _, message = cm.add_comment(str(td), 1, "reply text", parent_id=99)
        assert message.startswith("Error"), f"missing parent accepted: {message}"
        assert not (td / "word" / "comments.xml").exists(), (
            "the failed reply still created comments.xml"
        )

        # Malformed pre-escaped text must fail cleanly, again before any write.
        _, message = cm.add_comment(str(td), 1, "<w:t>unclosed")
        assert message.startswith("Error"), f"malformed text accepted: {message}"
        assert not (td / "word" / "comments.xml").exists(), (
            "the failed comment still created comments.xml"
        )

        # Author metadata is escaped; the raw value survives the round trip.
        author = 'A "B" & C'
        _, message = cm.add_comment(str(td), 0, "hello", author=author)
        assert not message.startswith("Error"), message
        import defusedxml.minidom

        dom = defusedxml.minidom.parse(str(td / "word" / "comments.xml"))
        comment_nodes = dom.getElementsByTagName("w:comment")
        assert comment_nodes, "no comment element written"
        assert comment_nodes[-1].getAttribute("w:author") == author, (
            "author metadata did not survive escaping"
        )


def check_add_slide_registers():
    import add_slide

    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        build_pptx_tree(td)
        add_slide.duplicate_slide(td, "slide1.xml")
        pres = (td / "ppt" / "presentation.xml").read_text(encoding="utf-8")
        assert '<p:sldId id="257" r:id="rId2"/>' in pres, (
            "the new slide was not registered in presentation.xml"
        )
        rels = (td / "ppt" / "_rels" / "presentation.xml.rels").read_text(encoding="utf-8")
        assert 'Target="slides/slide2.xml"' in rels


def check_clean_dry_run():
    clean_py = PPTX_SCRIPTS / "clean.py"
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        build_pptx_tree(td, orphan_slide=True)

        result = subprocess.run(
            [sys.executable, str(clean_py), str(td), "--dry-run"],
            capture_output=True,
            text=True,
            check=True,
        )
        assert "Dry run" in result.stdout, result.stdout
        assert "slide2.xml" in result.stdout, f"dry run missed the orphan: {result.stdout}"
        assert (td / "ppt" / "slides" / "slide2.xml").exists(), (
            "the dry run actually removed the orphan"
        )

        result = subprocess.run(
            [sys.executable, str(clean_py), str(td)],
            capture_output=True,
            text=True,
            check=True,
        )
        assert not (td / "ppt" / "slides" / "slide2.xml").exists(), (
            f"the real run kept the orphan: {result.stdout}"
        )


check("maintained files byte-compile", check_compiles)
check("unpack refuses non-empty target, round-trips fresh", check_unpack)
check("pack never mutates the input directory", check_pack)
check("accept_changes verifies on timeout", check_accept_changes_timeout)
check("soffice shim refuses unsafe pre-existing .so", check_shim_refusal)
check("kindle localizer fails loudly, rewrites on success", check_kindle_failure_path)
check("comment.py checks parent and text before writing, escapes author", check_comment_safety)
check("add_slide.py registers the slide in presentation.xml", check_add_slide_registers)
check("clean.py --dry-run reports without removing", check_clean_dry_run)

print(f"\n{len(passed)} passed, {len(failed)} failed")
sys.exit(1 if failed else 0)
