"""test_office.py: text must come out of real zip-based documents, with no dependencies."""
import json
import subprocess
import sys
import zipfile
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "scripts"))

import detect

SLOP = ("In today's fast-paced digital landscape, it is crucial to delve into the "
        "multifaceted tapestry of pivotal solutions. This comprehensive guide will "
        "showcase a robust, seamless framework that empowers teams to unlock their "
        "full potential. It is not just a tool, it is a game-changer.")

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
A = "http://schemas.openxmlformats.org/drawingml/2006/main"
P = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
ODF_T = "urn:oasis:names:tc:opendocument:xmlns:text:1.0"
ODF_O = "urn:oasis:names:tc:opendocument:xmlns:office:1.0"


def _paras(text):
    return [s.strip() + "." for s in text.split(". ") if s.strip()]


def make_docx(path, text=SLOP):
    body = "".join('<w:p><w:r><w:t>%s</w:t></w:r></w:p>' % p for p in _paras(text))
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types/>')
        z.writestr("word/document.xml",
                   '<?xml version="1.0"?><w:document xmlns:w="%s"><w:body>%s</w:body></w:document>'
                   % (W, body))
    return path


def make_pptx(path, text=SLOP):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types/>')
        for i, p in enumerate(_paras(text), 1):
            z.writestr("ppt/slides/slide%d.xml" % i,
                       '<?xml version="1.0"?><sld xmlns:a="%s"><a:p><a:r><a:t>%s</a:t></a:r></a:p></sld>'
                       % (A, p))
    return path


def make_xlsx(path, text=SLOP):
    items = "".join("<si><t>%s</t></si>" % p for p in _paras(text))
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types/>')
        z.writestr("xl/sharedStrings.xml",
                   '<?xml version="1.0"?><sst xmlns="%s">%s</sst>' % (P, items))
        rows = ''.join('<row><c t="s"><v>%d</v></c></row>' % i
                       for i, _ in enumerate(_paras(text)))
        z.writestr("xl/worksheets/sheet1.xml",
                   '<worksheet xmlns="%s"><sheetData>%s</sheetData></worksheet>' % (P, rows))
    return path


def make_inline_xlsx(path, text=SLOP):
    items = "".join(
        '<row r="%d"><c r="A%d" t="inlineStr"><is><t>%s</t></is></c></row>'
        % (i, i, p)
        for i, p in enumerate(_paras(text), 1)
    )
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types/>')
        z.writestr(
            "xl/worksheets/sheet1.xml",
            '<?xml version="1.0"?><worksheet xmlns="%s"><sheetData>%s'
            '</sheetData></worksheet>' % (P, items),
        )
    return path


def make_odf(path, text=SLOP):
    body = "".join('<text:p>%s</text:p>' % p for p in _paras(text))
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("mimetype", "application/vnd.oasis.opendocument.text")
        z.writestr("content.xml",
                   '<?xml version="1.0"?><office:document-content xmlns:office="%s" '
                   'xmlns:text="%s"><office:body><office:text>%s</office:text>'
                   '</office:body></office:document-content>' % (ODF_O, ODF_T, body))
    return path


def make_epub(path, body):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(
            "chapter.xhtml",
            '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml">'
            "<body>%s</body></html>" % body,
        )
    return path


BUILDERS = [("docx", make_docx), ("pptx", make_pptx),
            ("xlsx", make_xlsx), ("odt", make_odf),
            ("odp", make_odf), ("ods", make_odf)]


@pytest.mark.parametrize("ext,build", BUILDERS)
def test_text_comes_out(tmp_path, ext, build):
    p = build(tmp_path / ("sample." + ext))
    text = detect.read_input([str(p)])
    assert "delve" in text, "%s: extraction lost the body text" % ext
    assert "game-changer" in text, "%s: extraction truncated the document" % ext
    assert "<" not in text, "%s: xml markup leaked into the text" % ext


@pytest.mark.parametrize("ext,build", BUILDERS)
def test_slop_is_scored(tmp_path, ext, build):
    p = build(tmp_path / ("sample." + ext))
    score = detect.scan(detect.read_input([str(p)]))["_metrics"]["ai_tell_score"]
    assert score >= 40, "%s: dense slop scored only %d" % (ext, score)


def test_xlsx_shared_and_inline_strings_are_read(tmp_path):
    shared = detect.read_input([str(make_xlsx(tmp_path / "shared.xlsx"))])
    inline = detect.read_input([str(make_inline_xlsx(tmp_path / "inline.xlsx"))])
    assert "delve" in shared and "game-changer" in shared
    assert "delve" in inline and "game-changer" in inline


def test_epub_plain_and_formatted_text_stay_in_reading_order(tmp_path):
    plain = detect.read_input([
        str(make_epub(tmp_path / "plain.epub", "<p>Plain paragraph text.</p>"))
    ])
    formatted = detect.read_input([
        str(make_epub(
            tmp_path / "formatted.epub",
            '<p>Keep <em>this emphasized text</em> and '
            '<a href="#">this link</a>.</p><ul><li>List item prose</li></ul>',
        ))
    ])
    assert plain == "Plain paragraph text."
    assert "Keep this emphasized text and this link." in formatted
    assert "List item prose" in formatted


def test_human_prose_in_a_docx_is_not_flagged(tmp_path):
    human = ("The bridge carried coal until 1958. Its six arches were built from "
             "stone quarried two miles upstream, and the mortar has been repointed "
             "twice, once in 1904 and again after the flood. Nobody has found the "
             "original drawings. What survives is a contractor's invoice and a "
             "photograph of the opening, taken from the far bank.")
    p = make_docx(tmp_path / "human.docx", human)
    score = detect.scan(detect.read_input([str(p)]))["_metrics"]["ai_tell_score"]
    assert score < 40, "human prose in a docx scored %d" % score


def test_a_broken_archive_reports_an_error_and_no_traceback(tmp_path):
    """The invocation the README documents, on a file that is not a zip: a
    renamed .doc, a truncated download, a Word lock file."""
    p = tmp_path / "broken.docx"
    p.write_bytes(b"this is not a zip file")
    r = subprocess.run([sys.executable, str(REPO / "scripts" / "detect.py"), str(p)],
                       capture_output=True, text=True, encoding="utf-8")
    assert r.returncode == 1, "expected a clean failure, got %d" % r.returncode
    assert "Traceback" not in r.stderr, r.stderr
    assert "error" in json.loads(r.stderr), r.stderr


def test_an_empty_archive_returns_empty(tmp_path):
    p = tmp_path / "empty.docx"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types/>')
    assert detect.read_input([str(p)]) == ""


def test_pdf_is_not_claimed(tmp_path):
    assert ".pdf" not in detect._ZIP_DOC, (
        "PDF is not a zip archive and has no stdlib parser; it must not be listed "
        "as supported")


MC = "http://schemas.openxmlformats.org/markup-compatibility/2006"


def _read_docx(tmp_path, body):
    p = tmp_path / "inline.docx"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("word/document.xml",
                   '<w:document xmlns:w="%s" xmlns:mc="%s"><w:body>%s</w:body></w:document>'
                   % (W, MC, body))
    return detect.read_input([str(p)])


def _read_odt(tmp_path, body):
    p = tmp_path / "inline.odt"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("content.xml",
                   '<office:document-content xmlns:office="%s" xmlns:text="%s">'
                   '<office:body><office:text>%s</office:text></office:body>'
                   '</office:document-content>' % (ODF_O, ODF_T, body))
    return detect.read_input([str(p)])


@pytest.mark.parametrize("markup,expected", [
    ("<w:br/>", "approval\nby Friday"),
    ("<w:cr/>", "approval\nby Friday"),
    ("<w:tab/>", "approval\nby Friday"),
    ("<w:ptab/>", "approval\nby Friday"),
    ("<w:noBreakHyphen/>", "approval-by Friday"),
    ("<w:softHyphen/>", "approvalby Friday"),
    ("</w:r><w:r>", "approvalby Friday"),
])
def test_word_run_markup_keeps_its_meaning(tmp_path, markup, expected):
    body = "<w:p><w:r><w:t>approval</w:t>%s<w:t>by Friday</w:t></w:r></w:p>" % markup
    assert _read_docx(tmp_path, body) == expected


def test_word_text_box_is_read_once_and_apart_from_its_paragraph(tmp_path):
    box = "<w:p><w:r><w:t>Box text.</w:t></w:r></w:p>"
    text = _read_docx(tmp_path, (
        "<w:p><w:r><w:t>The host </w:t></w:r><w:r><mc:AlternateContent>"
        "<mc:Choice>%s</mc:Choice><mc:Fallback>%s</mc:Fallback>"
        "</mc:AlternateContent></w:r><w:r><w:t>goes on.</w:t></w:r></w:p>") % (box, box))
    assert text.splitlines() == ["Box text.", "The host goes on."]


def test_word_moved_text_is_read_once(tmp_path):
    text = _read_docx(tmp_path, (
        "<w:p><w:moveFrom><w:r><w:t>Moved.</w:t></w:r></w:moveFrom></w:p>"
        "<w:p><w:r><w:t>Middle.</w:t></w:r></w:p>"
        "<w:p><w:moveTo><w:r><w:t>Moved.</w:t></w:r></w:moveTo></w:p>"))
    assert text.splitlines() == ["Middle.", "Moved."]


def test_odt_footnote_is_read_once_and_apart_from_its_paragraph(tmp_path):
    text = _read_odt(tmp_path, (
        "<text:p>The host<text:note><text:note-citation>1</text:note-citation>"
        "<text:note-body><text:p>Note text.</text:p></text:note-body></text:note>"
        " goes on.</text:p>"))
    assert text.splitlines() == ["Note text.", "The host goes on."]


def test_odt_comments_and_deleted_text_are_not_prose(tmp_path):
    text = _read_odt(tmp_path, (
        "<text:tracked-changes><text:p>Deleted.</text:p></text:tracked-changes>"
        "<text:p>Kept<office:annotation><text:p>Comment.</text:p></office:annotation>"
        " text.</text:p>"))
    assert text == "Kept text."


@pytest.mark.parametrize("body,expected", [
    ("<dl><dt>Term</dt><dd>Meaning</dd></dl>", "Term\nMeaning"),
    ("<figure><img/><figcaption>Caption</figcaption></figure><p>Next</p>", "Caption\nNext"),
    ("<div>One<p>Two</p>three</div>", "One\nTwo\nthree"),
    ("<div>One<hr/>two</div>", "One\ntwo"),
])
def test_epub_blocks_do_not_join_words(tmp_path, body, expected):
    assert detect.read_input([str(make_epub(tmp_path / "b.epub", body))]) == expected
