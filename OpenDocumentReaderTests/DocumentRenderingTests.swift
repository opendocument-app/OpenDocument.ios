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

    /// There is no page yet that the change could go to.
    func testASettingChangedMeanwhileIsInThePages() throws {
        let key = "page_borders"
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        waitForThePages()
        let first = try XCTUnwrap(document.result)

        document.reload()
        UserDefaults.standard.set(!ReadingSettings.pageBorders, forKey: key)
        waitForThePages()

        // each rendering has an address of its own, so the one with the old setting is skipped
        XCTAssertEqual(number(of: try XCTUnwrap(document.result)), number(of: first) + 2)
    }

    /// As the system does when another app changed the file.
    func testAReloadWhileTheFileIsReadKeepsItsPages() throws {
        for _ in 0..<5 {
            let read = expectation(description: "read")
            let document = try XCTUnwrap(document)
            DispatchQueue.global().async {
                try? document.read(from: document.fileURL)
                DispatchQueue.main.async {
                    XCTAssertNotNil(document.result, "the file counts as read before its pages are there")
                    read.fulfill()
                }
            }
            DispatchQueue.main.async { document.reload() }
            wait(for: [read], timeout: 60)

            let served = expectation(description: "served")
            URLSession.shared.dataTask(with: try XCTUnwrap(document.result)) { _, response, _ in
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                served.fulfill()
            }.resume()
            wait(for: [served], timeout: 60)
        }
    }

    /// The reader is presented once the document is open, and what went wrong is said there.
    func testUnsavedChangesWithoutTheirFileOpenOnceTheyAreRendered() throws {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString).odt")
        let kept = Document(fileURL: gone)
        kept.restored = try checkpoint(of: gone)
        defer {
            if let id = kept.restored?.id { Checkpoints.shared.remove(id) }
            kept.close()
        }

        let opened = expectation(description: "opened")
        kept.open { success in
            XCTAssertTrue(success)
            XCTAssertNotNil(kept.result)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 60)
    }

    private func checkpoint(of file: URL) throws -> Checkpoint {
        let checkpoint = Checkpoint(name: file.lastPathComponent, path: file.path, kind: .text, time: Date())

        return try Checkpoints.shared.keep(checkpoint) {
            try FileManager.default.copyItem(at: document.fileURL, to: $0)
        }
    }

    /// The first part of the path is `odr` and a count.
    private func number(of page: URL) -> Int {
        page.pathComponents.lazy.compactMap { $0.hasPrefix("odr") ? Int($0.dropFirst(3)) : nil }.first ?? -10
    }

    private func waitForThePages() {
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { [document] _, _ in document?.result != nil }, object: nil)
        wait(for: [shown], timeout: 60)
    }
}
