import PDFKit
import XCTest

@testable import OpenDocumentReader

class PrintPaperTests: XCTestCase {

    private func fixture(_ name: String, _ pathExtension: String) throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let url = documentsURL.appendingPathComponent(name + "." + pathExtension)
        try? FileManager.default.removeItem(at: url)
        let bundlePath = try XCTUnwrap(
            Bundle(for: Self.self).path(forResource: name, ofType: pathExtension))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: bundlePath), to: url)
        return url
    }

    private func translated(_ url: URL, password: String? = nil) throws -> Translation {
        try CoreWrapper(opening: url.path, password: password, editable: false, scope: .document).translation
    }

    func testATextDocumentPrintsOnItsPage() throws {
        let translation = try translated(try fixture("test", "odt"))
        let size = try XCTUnwrap(translation.pageSize)
        XCTAssertGreaterThan(size.height, size.width)
        XCTAssertFalse(translation.isPrintablePdf)
    }

    func testASlidePrintsLandscape() throws {
        let translation = try translated(try fixture("test", "odp"))
        let size = try XCTUnwrap(translation.pageSize)
        XCTAssertGreaterThan(size.width, size.height)
        XCTAssertEqual(PaperChooser(pageSize: size).orientation, .landscape)
    }

    func testAPdfPrintsItself() throws {
        let url = try fixture("test", "pdf")
        let translation = try translated(url)
        let size = try XCTUnwrap(translation.pageSize)
        XCTAssertTrue(translation.isPrintablePdf)
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)).bounds(for: .cropBox)
        XCTAssertEqual(size.width, page.width, accuracy: 1)
        XCTAssertEqual(size.height, page.height, accuracy: 1)
    }

    func testAnEncryptedPdfPrintsThePage() throws {
        let translation = try translated(try fixture("test-encrypted", "pdf"), password: "secret")
        let size = try XCTUnwrap(translation.pageSize)
        XCTAssertFalse(translation.isPrintablePdf)
        XCTAssertGreaterThan(size.width, 0)
    }

    func testASpreadsheetStatesNoPage() throws {
        XCTAssertNil(try translated(try fixture("test", "ods")).pageSize)
    }
}
