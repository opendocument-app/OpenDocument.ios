import WebKit
import XCTest

@testable import OpenDocumentReader

/// An archive that is only an archive: odrcore lists what is inside it, and the listing's
/// links have to lead somewhere.
class ArchiveDocumentTests: XCTestCase {
    private let temporaryDirectory = NSTemporaryDirectory()
    private var documentURL: URL!
    private var window: UIWindow!
    private var controller: DocumentViewController!
    private var document: Document!

    override func setUpWithError() throws {
        documentURL = try copyFixture()
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        controller = nil
        document = nil
    }

    /// Out of the read-only test bundle, and away from the cache directory.
    private func copyFixture(ofType pathExtension: String = "zip") throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)

        let url = documentsURL.appendingPathComponent("test." + pathExtension)
        try? FileManager.default.removeItem(at: url)

        let bundlePath = try XCTUnwrap(
            Bundle(for: Self.self).path(forResource: "test", ofType: pathExtension))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: bundlePath), to: url)

        return url
    }

    /// One page: the listing.
    func testAZipTranslatesIntoItsListing() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["files"])
    }

    /// A gzipped tar lists its files as a zip does.
    func testATarballTranslatesIntoItsListing() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            try copyFixture(ofType: "tgz").path, into: temporaryDirectory, with: nil, editable: false,
            scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["files"])

        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))

        for name in ["notes.txt", "holiday/photo.jpg", "holiday/second.jpg"] {
            XCTAssertTrue(html.contains(name), html)
        }
    }

    /// Nothing in a zip is editable, whatever the file inside it is.
    func testAZipIsNotEditable() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertFalse(wrapper.isEditable)
    }

    /// The listing names every file in the zip, and its links answer with them.
    func testTheListingOpensWhatIsInside() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let listingURL = try XCTUnwrap(wrapper.pageURLs.first)
        let (data, _) = try fetch(listingURL)
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))

        for name in ["notes.txt", "holiday/photo.jpg", "holiday/second.jpg"] {
            XCTAssertTrue(html.contains(name), html)
        }

        for href in hrefs(in: html) {
            let url = try XCTUnwrap(URL(string: href, relativeTo: listingURL)?.absoluteURL)
            let (entry, response) = try fetch(url)

            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, href)
            XCTAssertFalse(entry.isEmpty, href)
        }
    }

    /// End to end: the reader shows the listing, not an error.
    func testAZipReachesTheReader() throws {
        try present(documentURL)

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)

        waitForPage(where: "document.body.innerText.length > 0")

        let shown = try XCTUnwrap(evaluate("document.body.innerText") as? String)
        XCTAssertTrue(shown.contains("notes.txt"), shown)
        XCTAssertFalse(shown.contains(NSLocalizedString("toast_error_generic", comment: "")), shown)
    }

    /// odrcore reads a `.pages`, but only its text: the system gets the first go.
    func testADocumentTheSystemKnowsIsLeftToTheSystem() throws {
        try present(try copyFixture(ofType: "pages"))

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)

        let shown = try XCTUnwrap(waitForURL { $0.isFileURL })

        XCTAssertEqual(shown.lastPathComponent, "test.pages")
        XCTAssertNil(controller.presentedViewController, "it said the file would not open")
    }

    /// odrcore has no html type, so it reads the page's own source as text. The
    /// system draws the page, as it did before the reader asked the core.
    func testHtmlIsLeftToTheSystem() throws {
        for pathExtension in ["html", "htm", "xhtml"] {
            try present(try writeHtml(ofType: pathExtension))

            let opened = expectation(description: "opened " + pathExtension)
            document.open { _ in opened.fulfill() }
            wait(for: [opened], timeout: 60)

            let shown = try XCTUnwrap(waitForURL { $0.isFileURL }, pathExtension)

            XCTAssertEqual(shown.lastPathComponent, "test." + pathExtension, shown.absoluteString)
            XCTAssertNil(controller.presentedViewController, "it said the file would not open")
        }
    }

    private func writeHtml(ofType pathExtension: String) throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)

        let url = documentsURL.appendingPathComponent("test." + pathExtension)
        try? FileManager.default.removeItem(at: url)
        try "<html><body><h1>Heading</h1></body></html>".write(to: url, atomically: true, encoding: .utf8)

        return url
    }

    func testHtmlCannotEnableTheNativeEditorThroughPageMessages() throws {
        let url = try writeHtml(ofType: "html")
        try present(url)
        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)
        waitForPage(where: "document.querySelector('h1') !== null")

        evaluate(
            """
            window.webkit.messageHandlers.odr.postMessage(JSON.stringify({
                type: 'editChange', detail: { dirty: true, canUndo: true }
            }));
            """)
        _ = XCTWaiter.wait(for: [expectation(description: "message delivery")], timeout: 0.2)

        XCTAssertFalse(controller.canEdit)
        XCTAssertFalse(controller.saveButton.isEnabled)
        XCTAssertFalse(controller.undoButton.isEnabled)
    }

    /// And when the system cannot draw it after all, the listing takes over
    /// rather than a message.
    func testAnArchiveTheSystemCannotDrawFallsBackToTheListing() throws {
        try present(try copyFixture(ofType: "epub"))

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)

        let shown = try XCTUnwrap(waitForURL { CoreWrapper.isServedURL($0) })

        XCTAssertEqual(shown.lastPathComponent, "files.html")
        XCTAssertNil(controller.presentedViewController, "it said the file would not open")
    }

    private func waitForURL(_ matches: (URL) -> Bool) -> URL? {
        let deadline = Date().addingTimeInterval(30)

        while Date() < deadline {
            if let url = controller.webview.url, matches(url) { return url }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        return controller.webview.url
    }

    /// The listing's links carry `target="_blank"`, which a web view drops
    /// unless someone answers it.
    func testFollowingALinkOpensTheFileInTheSameWebView() throws {
        try present(documentURL)

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)

        waitForPage(where: "document.body.innerText.length > 0")

        let listingURL = controller.webview.url
        evaluate("document.querySelector('.odr-files-name a').click()")

        waitForPage(where: "true")
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, controller.webview.url == listingURL {
            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        let reached = try XCTUnwrap(controller.webview.url)
        XCTAssertNotEqual(reached, listingURL)
        XCTAssertTrue(CoreWrapper.isServedURL(reached), reached.absoluteString)

        let settled = Date().addingTimeInterval(30)
        while Date() < settled, !controller.webview.canGoBack {
            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        XCTAssertTrue(controller.webview.canGoBack, "no way back to the listing")
    }

    // MARK: - helpers

    private func hrefs(in html: String) -> [String] {
        var found: [String] = []
        var rest = html[...]

        while let start = rest.range(of: "href=\"") {
            let tail = rest[start.upperBound...]
            guard let end = tail.firstIndex(of: "\"") else { break }

            let href = String(tail[..<end])
            // a `data:` href is not the server's to answer
            if !href.hasPrefix("data:"), !found.contains(href) {
                found.append(href)
            }
            rest = tail[end...]
        }

        return found
    }

    private func fetch(_ url: URL) throws -> (Data, URLResponse) {
        var result: Result<(Data, URLResponse), Error> = .failure(URLError(.timedOut))
        let done = expectation(description: "GET \(url)")

        URLSession.shared.dataTask(with: url) { data, response, error in
            if let data, let response {
                result = .success((data, response))
            } else if let error {
                result = .failure(error)
            }

            done.fulfill()
        }.resume()

        wait(for: [done], timeout: 30)

        return try result.get()
    }

    private func present(_ url: URL) throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: DocumentViewController.self))
        controller = try XCTUnwrap(
            storyboard.instantiateViewController(withIdentifier: "TextDocumentViewController")
                as? DocumentViewController)

        document = Document(fileURL: url)
        controller.document = document

        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()

        controller.view.layoutIfNeeded()
    }

    private func waitForPage(
        where condition: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(60)

        while Date() < deadline {
            if evaluate(condition) as? Bool == true { return }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        XCTFail("timed out waiting for \(condition)", file: file, line: line)
    }

    @discardableResult
    private func evaluate(_ script: String) -> Any? {
        let done = expectation(description: "evaluated")
        var result: Any?

        controller.webview.evaluateJavaScript(script) { value, _ in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 30)

        return result
    }
}
