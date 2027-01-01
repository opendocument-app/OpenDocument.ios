#!/usr/bin/env python3
"""Generate minimal ODF, PDF and archive test fixtures. Requires qpdf for encrypted PDFs."""

import shutil
import subprocess
import zipfile
from pathlib import Path

# what test-encrypted.pdf is locked with
USER_PASSWORD = "secret"
OWNER_PASSWORD = "owner"

NAMESPACES = " ".join(
    [
        'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"',
        'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0"',
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"',
        'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0"',
        'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"',
        'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"',
        'xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0"',
    ]
)

MANIFEST = """<?xml version="1.0" encoding="UTF-8"?>
<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">
 <manifest:file-entry manifest:full-path="/" manifest:media-type="{mimetype}"/>
 <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
 <manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>
</manifest:manifest>
"""

STYLES = f"""<?xml version="1.0" encoding="UTF-8"?>
<office:document-styles {NAMESPACES} office:version="1.2">
 <office:styles/>
 <office:automatic-styles>
  <style:page-layout style:name="PM1">
   <style:page-layout-properties fo:page-width="28cm" fo:page-height="21cm"/>
  </style:page-layout>
 </office:automatic-styles>
 <office:master-styles>
  <style:master-page style:name="Default" style:page-layout-name="PM1"/>
 </office:master-styles>
</office:document-styles>
"""


def content(body: str) -> str:
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<office:document-content {NAMESPACES} office:version="1.2">
 <office:body>
{body}
 </office:body>
</office:document-content>
"""


def spreadsheet(sheets: list[str]) -> str:
    tables = "\n".join(
        f"""   <table:table table:name="{sheet}">
    <table:table-column/>
    <table:table-row>
     <table:table-cell office:value-type="string"><text:p>{sheet} A1</text:p></table:table-cell>
    </table:table-row>
   </table:table>"""
        for sheet in sheets
    )
    return content(f"  <office:spreadsheet>\n{tables}\n  </office:spreadsheet>")


def formula_sheet() -> str:
    """Two numbers in A1 and A2, and their sum in A3."""
    rows = "\n".join(
        f"""    <table:table-row>
     <table:table-cell office:value-type="float" office:value="{value}"><text:p>{value}</text:p></table:table-cell>
    </table:table-row>"""
        for value in (2, 3)
    )
    total = """    <table:table-row>
     <table:table-cell table:formula="of:=SUM([.A1:.A2])" office:value-type="float" office:value="5"><text:p>5</text:p></table:table-cell>
    </table:table-row>"""
    return content(
        f"""  <office:spreadsheet>
   <table:table table:name="Sum">
    <table:table-column/>
{rows}
{total}
   </table:table>
  </office:spreadsheet>"""
    )


def formula_sheets() -> str:
    """Two numbers in A1 and A2 of a sheet, and their sum in A1 of another."""

    def table(name: str, cells: list[str]) -> str:
        rows = "\n".join(f"    <table:table-row>{cell}</table:table-row>" for cell in cells)
        return f"""   <table:table table:name="{name}">
    <table:table-column/>
{rows}
   </table:table>"""

    def number(value: int, formula: str = "") -> str:
        stated = f' table:formula="{formula}"' if formula else ""
        return (
            f'<table:table-cell{stated} office:value-type="float" office:value="{value}">'
            f"<text:p>{value}</text:p></table:table-cell>"
        )

    numbers = table("Numbers", [number(2), number(3)])
    total = table("Total", [number(5, "of:=[$Numbers.A1]+[$Numbers.A2]")])
    return content(f"  <office:spreadsheet>\n{numbers}\n{total}\n  </office:spreadsheet>")


def presentation(slides: list[str]) -> str:
    pages = "\n".join(
        f"""   <draw:page draw:name="{slide}" draw:master-page-name="Default">
    <draw:frame svg:width="10cm" svg:height="2cm" svg:x="1cm" svg:y="1cm">
     <draw:text-box><text:p>{slide}</text:p></draw:text-box>
    </draw:frame>
   </draw:page>"""
        for slide in slides
    )
    return content(f"  <office:presentation>\n{pages}\n  </office:presentation>")


def pdf(pages: list[str]) -> bytes:
    """Build a PDF with one Helvetica text line per page."""
    font = 3
    # 1 catalog, 2 pages, 3 font, then a page and its content stream each
    page_numbers = [4 + 2 * index for index in range(len(pages))]

    kids = " ".join(f"{number} 0 R" for number in page_numbers)
    bodies = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]

    for number, text in zip(page_numbers, pages):
        stream = f"BT /F1 24 Tf 72 700 Td ({text}) Tj ET"
        bodies.append(
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842]"
            f" /Resources << /Font << /F1 {font} 0 R >> >>"
            f" /Contents {number + 1} 0 R >>"
        )
        bodies.append(f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream")

    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(bodies, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n{body}\nendobj\n".encode("latin-1")

    startxref = len(out)
    out += f"xref\n0 {len(bodies) + 1}\n".encode("latin-1")
    out += b"0000000000 65535 f \n"
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode("latin-1")
    out += (
        f"trailer\n<< /Size {len(bodies) + 1} /Root 1 0 R >>\n"
        f"startxref\n{startxref}\n%%EOF\n"
    ).encode("latin-1")

    return bytes(out)


def encrypt_pdf(source: Path, target: Path) -> None:
    """Encrypt the fixture with qpdf using AES-256 (V 5, R 6)."""
    if shutil.which("qpdf") is None:
        raise SystemExit("qpdf not found; it writes the encrypted pdf fixture")

    subprocess.run(
        [
            "qpdf",
            "--encrypt",
            f"--user-password={USER_PASSWORD}",
            f"--owner-password={OWNER_PASSWORD}",
            "--bits=256",
            "--",
            str(source),
            str(target),
        ],
        check=True,
    )


def write(path: Path, mimetype: str, content_xml: str) -> None:
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as package:
        # first and uncompressed, or the package is only recognised by sniffing
        package.writestr(
            zipfile.ZipInfo("mimetype"), mimetype, compress_type=zipfile.ZIP_STORED
        )
        package.writestr("META-INF/manifest.xml", MANIFEST.format(mimetype=mimetype))
        package.writestr("styles.xml", STYLES)
        package.writestr("content.xml", content_xml)
    print(f"wrote {path}")


def archive(path: Path) -> None:
    """A zip that is only a zip: nothing inside it makes it a document."""
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as package:
        package.writestr("notes.txt", "Alpha\nBeta\n")
        package.writestr("holiday/photo.jpg", b"\xff\xd8\xff\xe0" + bytes(64))
        package.writestr("holiday/second.jpg", b"\xff\xd8\xff\xe0" + bytes(64))
    print(f"wrote {path}")


def main() -> None:
    tests = Path(__file__).resolve().parent.parent / "OpenDocumentReaderTests"

    write(
        tests / "test.ods",
        "application/vnd.oasis.opendocument.spreadsheet",
        spreadsheet(["Alpha", "Beta", "Gamma"]),
    )
    write(
        tests / "test-formula.ods",
        "application/vnd.oasis.opendocument.spreadsheet",
        formula_sheet(),
    )
    write(
        tests / "test-formula-sheets.ods",
        "application/vnd.oasis.opendocument.spreadsheet",
        formula_sheets(),
    )
    write(
        tests / "test.odp",
        "application/vnd.oasis.opendocument.presentation",
        presentation(["Intro", "Outro"]),
    )
    # "document" is also what odrcore calls the view of the whole file
    write(
        tests / "test-slide-names.odp",
        "application/vnd.oasis.opendocument.presentation",
        presentation(["document", "Outro"]),
    )

    path = tests / "test.pdf"
    path.write_bytes(pdf(["First", "Second"]))
    print(f"wrote {path}")

    # long enough that its later pages load as the reader comes near
    long = tests / "test-long.pdf"
    long.write_bytes(pdf([f"Page {number}" for number in range(1, 40)] + ["Last page"]))
    print(f"wrote {long}")

    encrypted = tests / "test-encrypted.pdf"
    encrypt_pdf(path, encrypted)
    print(f"wrote {encrypted}")

    archive(tests / "test.zip")
    # zips the system knows as documents: it draws a .pages, but not an .epub
    archive(tests / "test.pages")
    archive(tests / "test.epub")


if __name__ == "__main__":
    main()
