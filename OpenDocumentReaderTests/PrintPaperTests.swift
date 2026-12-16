import PDFKit
import XCTest

@testable import OpenDocumentReader

class PrintPaperTests: XCTestCase {
    private let temporaryDirectory = NSTemporaryDirectory()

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

    private func translated(_ url: URL, password: String? = nil) throws -> CoreWrapper {
        let wrapper = CoreWrapper()
        try wrapper.translate(
            url.path, into: temporaryDirectory, with: password, editable: false, scope: .document)
        return wrapper
    }

    func testATextDocumentPrintsOnItsPage() throws {
        let wrapper = try translated(try fixture("test", "odt"))
        XCTAssertGreaterThan(wrapper.pageSize.height, wrapper.pageSize.width)
        XCTAssertFalse(wrapper.isPrintablePdf)
    }

    func testASlidePrintsLandscape() throws {
        let wrapper = try translated(try fixture("test", "odp"))
        XCTAssertGreaterThan(wrapper.pageSize.width, wrapper.pageSize.height)
        XCTAssertEqual(PaperChooser(pageSize: wrapper.pageSize).orientation, .landscape)
    }

    func testAPdfPrintsItself() throws {
        let url = try fixture("test", "pdf")
        let wrapper = try translated(url)
        XCTAssertTrue(wrapper.isPrintablePdf)
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)).bounds(for: .cropBox)
        XCTAssertEqual(wrapper.pageSize.width, page.width, accuracy: 1)
        XCTAssertEqual(wrapper.pageSize.height, page.height, accuracy: 1)
    }

    func testAnEncryptedPdfPrintsThePage() throws {
        let wrapper = try translated(try fixture("test-encrypted", "pdf"), password: "secret")
        XCTAssertFalse(wrapper.isPrintablePdf)
        XCTAssertGreaterThan(wrapper.pageSize.width, 0)
    }

    func testASpreadsheetStatesNoPage() throws {
        XCTAssertEqual(try translated(try fixture("test", "ods")).pageSize, .zero)
    }
}
