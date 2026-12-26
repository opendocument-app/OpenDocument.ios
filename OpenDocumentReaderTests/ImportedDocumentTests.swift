import XCTest

@testable import OpenDocumentReader

/// What the browser opens once iOS says that a file was imported.
class ImportedDocumentTests: XCTestCase {
    private class Browser: DocumentBrowserViewController {
        var opened: [(url: URL, editing: Bool)] = []
        var presented: UIViewController?

        override var presentedViewController: UIViewController? { presented }

        override func presentDocument(
            at documentURL: URL, editing: Bool = false, fromAnotherApp: Bool? = nil, receivedAsCopy: Bool = false,
            restoring kept: Checkpoint? = nil
        ) {
            opened.append((documentURL, editing))
        }
    }

    private let browser = Browser(forOpening: nil)
    private var file: URL!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("imported.odt")
        try Data().write(to: file)
    }

    override func tearDown() {
        DocumentBrowserViewController.documentRequested = false
        try? FileManager.default.removeItem(at: file)
    }

    private func reportImport() {
        browser.documentBrowser(browser, didImportDocumentAt: file, toDestinationURL: file)
    }

    func testANewDocumentOpensToBeEdited() throws {
        browser.pendingCreation = try XCTUnwrap(NewDocumentMove(file))

        reportImport()

        XCTAssertEqual(browser.opened.map(\.editing), [true])
        XCTAssertNil(browser.pendingCreation)
    }

    func testAnyOtherFileOpensForReading() {
        reportImport()

        XCTAssertEqual(browser.opened.map(\.editing), [false])
    }

    func testAFileFromAnotherAppIsNotOpenedTwice() {
        // iOS reports the import before the handover
        DocumentBrowserViewController.documentRequested = true
        reportImport()
        XCTAssertTrue(browser.opened.isEmpty)

        // and after it, with the reader up
        DocumentBrowserViewController.documentRequested = false
        browser.presented = UIViewController()
        reportImport()
        XCTAssertTrue(browser.opened.isEmpty)
    }
}
