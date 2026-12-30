import XCTest

@testable import OpenDocumentReader

/// A document renders its file in the background.
final class DocumentRenderingTests: XCTestCase {

    private var document: Document!

    override func setUpWithError() throws {
        let bundled = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "test", withExtension: "odt"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rendering-\(UUID().uuidString).odt")
        try FileManager.default.copyItem(at: bundled, to: url)
        document = Document(fileURL: url)

        let opened = expectation(description: "opened")
        document.open { success in
            XCTAssertTrue(success)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 60)
    }

    override func tearDown() {
        document.close()
        try? FileManager.default.removeItem(at: document.fileURL)
        document = nil
    }

    func testAnOpenDocumentHasItsPages() {
        XCTAssertNotNil(document.result)
    }

    /// The main thread goes on, and the pages come later.
    func testRenderingAgainDoesNotHoldTheMainThread() {
        document.reload()

        XCTAssertNil(document.result)
        waitForThePages()
    }

    /// The pages of the first rendering would be gone again.
    func testOnlyTheLastRenderingIsShown() {
        document.reload()
        document.reload()
        waitForThePages()
        let shown = document.result

        // the renderings run one after the other, so one more is behind both
        RunLoop.main.run(until: Date() + 1)
        XCTAssertEqual(document.result, shown)
    }

    func testAClosedDocumentIsNotRendered() {
        document.reload()
        document.close()

        RunLoop.main.run(until: Date() + 1)
        XCTAssertNil(document.result)
    }

    private func waitForThePages() {
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { [document] _, _ in document?.result != nil }, object: nil)
        wait(for: [shown], timeout: 60)
    }
}
