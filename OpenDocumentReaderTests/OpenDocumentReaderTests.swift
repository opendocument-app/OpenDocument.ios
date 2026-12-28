//  Copyright © 2020 Thomas Taschauer. All rights reserved.

import WebKit
import XCTest

@testable import OpenDocumentReader

class OpenDocumentReaderTests: XCTestCase {
    private let temporaryDirectory = NSTemporaryDirectory()
    private var documentURL: URL!

    override func setUpWithError() throws {
        documentURL = try copyFixture(ofType: "odt")
    }

    /// Out of the read-only test bundle, and away from the temporary directory
    /// translating uses for its cache and output.
    private func copyFixture(ofType pathExtension: String, named name: String = "test") throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false)

        let url = documentsURL.appendingPathComponent(name + "." + pathExtension)
        try? FileManager.default.removeItem(at: url)

        let bundlePath = try XCTUnwrap(
            Bundle(for: Self.self).path(forResource: name, ofType: pathExtension))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: bundlePath), to: url)

        return url
    }

    func testTranslatesDocumentIntoPages() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertFalse(wrapper.pageURLs.isEmpty)
        XCTAssertEqual(wrapper.pageURLs.count, wrapper.pageNames.count)
    }

    /// A text document has nothing but its combined view.
    func testTextDocumentIsASinglePage() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["document"])
    }

    /// The one format that drops the combined view: a workbook is read a sheet
    /// at a time.
    func testSpreadsheetBecomesOnePagePerSheet() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "ods")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["Alpha", "Beta", "Gamma"])
    }

    /// The combined view already holds every slide, so listing the slides next
    /// to it would show each of them twice.
    func testPresentationKeepsOnlyTheCombinedPage() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "odp")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["document"])
    }

    /// A csv is a spreadsheet of one sheet, so it gets one page.
    func testCsvIsTranslated() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "csv")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames.count, 1)
    }

    /// odrcore renders these now; they used to be handed to the web view.
    func testPdfIsTranslated() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["document"])
    }

    /// Its text has to reach the page, or there is nothing for search to walk.
    /// The second page loads as the reader comes near, from a script of its own.
    func testPdfPageCarriesItsText() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let pageURL = try XCTUnwrap(wrapper.pageURLs.first)
        let (data, _) = try fetch(pageURL)
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(html.contains("First"), html)

        let attribute = try XCTUnwrap(
            html.range(of: #"data-odr-chunk-src="[^"]+""#, options: .regularExpression),
            "the second page is not loaded lazily")
        let source = html[attribute].dropFirst("data-odr-chunk-src=\"".count).dropLast()
        let (script, _) = try fetch(try XCTUnwrap(URL(string: String(source), relativeTo: pageURL)))
        XCTAssertTrue(String(decoding: script, as: UTF8.self).contains("Second"))
    }

    /// `wrongPassword` rather than `unsupportedFileType`, because that is what
    /// `Document.parse` turns into the prompt instead of the error page.
    func testEncryptedPdfAsksForItsPassword() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf", named: "test-encrypted")

        for password in [nil, "wrong"] {
            XCTAssertThrowsError(
                try wrapper.translate(
                    url.path, into: temporaryDirectory, with: password, editable: false, scope: .document)
            ) { error in
                XCTAssertEqual((error as NSError).code, CoreWrapperError.wrongPassword.rawValue)
            }
        }
    }

    func testEncryptedPdfOpensWithItsPassword() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf", named: "test-encrypted")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: "secret", editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["document"])

        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        XCTAssertTrue(try XCTUnwrap(String(data: data, encoding: .utf8)).contains("First"))
    }

    func testPdfIsNotEditable() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertFalse(wrapper.isEditable)
    }

    /// odrcore renders a picture too.
    func testImageIsTranslated() throws {
        let wrapper = CoreWrapper()

        let image = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("test.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: image)

        try wrapper.translate(
            image.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["image"])
    }

    /// The cells of a csv take edits, but the csv is not plain text, so it
    /// gets the sheet tools.
    func testCsvIsEditableAsASheet() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "csv")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertTrue(wrapper.isEditable)
        XCTAssertFalse(wrapper.isPlainText)
    }

    /// The odt takes edits too.
    func testATextDocumentIsEditable() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertTrue(wrapper.isEditable)
    }

    /// Nothing is rendered to disk up front any more, so the pages have to come
    /// back off the loopback server odrcore is serving them on.
    func testPagesAreServedOverLoopback() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "ods")

        try wrapper.translate(
            url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertFalse(wrapper.pageURLs.isEmpty)

        for pageURL in wrapper.pageURLs {
            XCTAssertEqual(pageURL.scheme, "http")

            let (data, response) = try fetch(pageURL)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(pageURL)")
            XCTAssertTrue(
                String(decoding: data, as: UTF8.self).contains("<html"), "\(pageURL) served no html")
        }
    }

    /// The page carries both sheets and picks between them itself, so turning
    /// the device dark needs no second translation.
    func testAPageFollowsTheReadersAppearance() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(html.contains("(prefers-color-scheme: dark)"), html)
    }

    func testAPageFitsItselfToTheView() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(html.contains("--odr-fit:view"), html)
    }

    /// The same URL would come back out of the web view's cache holding the
    /// pages the document had before the password or the edit.
    func testRetranslatingMovesThePagesToNewAddresses() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)
        let before = wrapper.pageURLs

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertNotEqual(before, wrapper.pageURLs)
    }

    func testTheWebViewLoadsAServedPage() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let url = try XCTUnwrap(wrapper.pageURLs.first)
        let recorder = NavigationRecorder(finished: expectation(description: "loaded \(url)"))
        let webview = WKWebView()
        webview.navigationDelegate = recorder

        webview.load(URLRequest(url: url))

        wait(for: [recorder.finished], timeout: 30)
        XCTAssertNil(recorder.error)
    }

    /// A failing page is treated as the document failing to render, so a link
    /// in the document that answers 404 must not take the document down too.
    func testOnlyTheServersOwnURLsCountAsPages() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let page = try XCTUnwrap(wrapper.pageURLs.first)
        XCTAssertTrue(CoreWrapper.isServedURL(page))

        let port = try XCTUnwrap(page.port)

        for other in [
            "https://opendocument.app/missing.html",
            "http://opendocument.app/missing.html",
            "http://127.0.0.1:\(port + 1)/file/odr1/document.html",
            "http://127.0.0.1/file/odr1/document.html",
            "http://localhost:\(port)/file/odr1/document.html",
            "http://127.0.0.1:4294967296/file/odr1/document.html",
        ] {
            XCTAssertFalse(CoreWrapper.isServedURL(try XCTUnwrap(URL(string: other))), other)
        }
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

    /// The first run of the page, by the address an edit names it with.
    private func firstRunId(of wrapper: CoreWrapper) throws -> Int {
        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        let html = String(decoding: data, as: UTF8.self)

        let match = try XCTUnwrap(html.range(of: #"<x-s[^>]*data-odr-id="\d+""#, options: .regularExpression))
        let digits = html[match].split(separator: "\"").last ?? ""

        return try XCTUnwrap(Int(digits))
    }

    private func insertText(_ id: Int, _ text: String) -> String {
        #"{"version": 3, "ops": [{"op": "insertText", "id": \#(id), "offset": 0, "text": "\#(text)"}]}"#
    }

    func testSaveWritesEditedDocument() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        let editedURL = URL(fileURLWithPath: temporaryDirectory)
            .appendingPathComponent("test-edited.odt")
        try? FileManager.default.removeItem(at: editedURL)

        try wrapper.save(insertText(try firstRunId(of: wrapper), "Edited by the test"), into: editedURL.path)

        XCTAssertTrue(FileManager.default.fileExists(atPath: editedURL.path))
    }

    /// Where every real save lands: on the document odrcore still has open.
    func testSaveOverTheOpenDocumentLeavesItReadable() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        try wrapper.save(insertText(try firstRunId(of: wrapper), "Saved over itself."), into: documentURL.path)

        // the whole document has to survive, not only the part the edit rewrote
        let reopened = CoreWrapper()
        try reopened.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        XCTAssertFalse(reopened.pageURLs.isEmpty)
        XCTAssertTrue(reopened.isEditable)
    }

    /// A refused style is left out alone, and what follows any other refused edit goes with it.
    func testARefusedEditDoesNotBlockTheOthers() throws {
        let wrapper = CoreWrapper()
        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)
        let id = try firstRunId(of: wrapper)
        let insert = { (run: Int, text: String) in
            #"{"op": "insertText", "id": \#(run), "offset": 0, "text": "\#(text)"}"#
        }
        let missing = 99_999_999
        let style =
            #"{"op": "setTextStyle", "id": \#(missing), "from": {"bold": false}, "style": {"bold": true}}"#
        let operations = [style, insert(id, "Kept"), insert(missing, "Refused"), insert(id, "Later")]

        try wrapper.save(
            #"{"version": 3, "ops": [\#(operations.joined(separator: ", "))]}"#, into: documentURL.path)
        XCTAssertTrue(wrapper.hasDroppedEdits)
        XCTAssertFalse(wrapper.hasUnwrittenEdits)

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)
        XCTAssertFalse(wrapper.hasDroppedEdits)
        let html = try String(contentsOf: try XCTUnwrap(wrapper.pageURLs.first), encoding: .utf8)
        XCTAssertTrue(html.contains("Kept"))
        XCTAssertFalse(html.contains("LaterKept"))
    }

    /// The page hands an edit over once, so the next save has to write it.
    func testAFailedWriteKeepsTheEditForTheNextSave() throws {
        let wrapper = CoreWrapper()
        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        let locked = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("locked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        var applied = false
        XCTAssertThrowsError(
            try wrapper.save(
                insertText(try firstRunId(of: wrapper), "Kept for later"),
                into: locked.appendingPathComponent("test.odt").path
            ) { applied = true })
        XCTAssertTrue(applied)
        XCTAssertTrue(wrapper.hasUnwrittenEdits)

        try wrapper.save(#"{"version": 3, "ops": []}"#, into: documentURL.path)
        XCTAssertFalse(wrapper.hasUnwrittenEdits)

        let reopened = CoreWrapper()
        try reopened.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)
        let html = try String(contentsOf: try XCTUnwrap(reopened.pageURLs.first), encoding: .utf8)
        XCTAssertEqual(html.components(separatedBy: "Kept for later").count, 2)
    }

    /// Nothing typed is a save of the file as it is.
    func testSaveWithNoOperationsWritesTheDocument() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)

        let editedURL = URL(fileURLWithPath: temporaryDirectory)
            .appendingPathComponent("test-unedited.odt")
        try? FileManager.default.removeItem(at: editedURL)

        try wrapper.save(#"{"version": 3, "ops": []}"#, into: editedURL.path)

        XCTAssertTrue(FileManager.default.fileExists(atPath: editedURL.path))
    }

    /// Saving used to dereference an empty std::optional when nothing had
    /// been translated yet.
    func testSaveWithoutTranslateFails() {
        let wrapper = CoreWrapper()

        let editedURL = URL(fileURLWithPath: temporaryDirectory)
            .appendingPathComponent("never-translated.odt")

        XCTAssertThrowsError(try wrapper.save("{}", into: editedURL.path)) { error in
            XCTAssertEqual((error as NSError).domain, CoreWrapperErrorDomain)
        }
    }

    /// A pdf is not edited but marked, and says so; a text document does not.
    func testAPdfTakesMarks() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf")

        try wrapper.translate(url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertTrue(wrapper.isAnnotatable)
        XCTAssertFalse(wrapper.isEditable)
        XCTAssertEqual(wrapper.editPayloadScript, "odr.annotation.getAnnotations()")

        let text = CoreWrapper()
        try text.translate(documentURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertFalse(text.isAnnotatable)
        XCTAssertEqual(text.editPayloadScript, "odr.editing.getOperations()")
    }

    /// The marks go in as an update behind the file, so the file is still there.
    func testSavingMarksWritesThePdf() throws {
        let wrapper = CoreWrapper()
        let url = try copyFixture(ofType: "pdf")

        try wrapper.translate(url.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        let markedURL = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("test-marked.pdf")
        try? FileManager.default.removeItem(at: markedURL)

        try wrapper.save(#"{"version": 1, "annotations": []}"#, into: markedURL.path)

        let reopened = CoreWrapper()
        try reopened.translate(
            markedURL.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertFalse(reopened.pageURLs.isEmpty)
    }

    /// odrcore recognising nothing at all is the message, not a page.
    func testUnsupportedFileTypeReportsTypedError() throws {
        let wrapper = CoreWrapper()

        let notADocument = URL(fileURLWithPath: temporaryDirectory)
            .appendingPathComponent("not-a-document.odt")
        // every byte value: text in no encoding, so odrcore has nothing to read
        try Data((0..<2).flatMap { _ in (0...255).map(UInt8.init) }).write(to: notADocument)

        XCTAssertThrowsError(
            try wrapper.translate(
                notADocument.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)
        ) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, CoreWrapperErrorDomain)
            XCTAssertEqual(error.code, CoreWrapperError.unsupportedFileType.rawValue)
        }
    }

    /// The other side of it: real text has a charset, and must still open.
    func testTextFileIsTranslated() throws {
        let wrapper = CoreWrapper()

        let notes = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("notes.txt")
        try "Alpha\nBeta\n".write(to: notes, atomically: true, encoding: .utf8)

        try wrapper.translate(
            notes.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["text"])
    }

    func testSavingATextFileWritesTheText() throws {
        let wrapper = CoreWrapper()

        let notes = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("notes-edited.txt")
        try "Alpha\nBeta\n".write(to: notes, atomically: true, encoding: .utf8)

        try wrapper.translate(notes.path, into: temporaryDirectory, with: nil, editable: true, scope: .document)
        XCTAssertTrue(wrapper.isPlainText)

        try wrapper.save(
            #"{"version": 3, "ops": [{"op": "setContent", "from": "Alpha\nBeta\n", "text": "Gamma"}]}"#,
            into: notes.path)

        XCTAssertEqual(try String(contentsOf: notes, encoding: .utf8), "Gamma")
    }

    /// A text file comes back as `text`; a markdown one as a document, with the
    /// hashes and stars turned into a heading and a bold run.
    func testMarkdownIsReadAsProse() throws {
        let wrapper = CoreWrapper()

        let notes = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("notes.md")
        try "# Heading\n\nSome **bold** prose.\n".write(to: notes, atomically: true, encoding: .utf8)

        try wrapper.translate(
            notes.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertEqual(wrapper.pageNames, ["document"])

        let (data, _) = try fetch(try XCTUnwrap(wrapper.pageURLs.first))
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(html.contains("font-size:2em"), "the heading is not one")
        XCTAssertTrue(html.contains("font-weight:bold"), "the bold run is not bold")
        XCTAssertFalse(html.contains("# Heading"), "the hashes are still in it")
        XCTAssertFalse(html.contains("**bold**"), "the stars are still in it")
    }

    /// A `.csv` is odrcore's decision from the text; the name must not take it.
    func testCsvIsStillOdrcoresDecision() throws {
        let wrapper = CoreWrapper()

        let rows = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("rows.csv")
        try "a,b\n1,2\n".write(to: rows, atomically: true, encoding: .utf8)

        try wrapper.translate(
            rows.path, into: temporaryDirectory, with: nil, editable: false, scope: .document)

        XCTAssertFalse(wrapper.pageNames.isEmpty)
    }

    func testTranslatePerformance() throws {
        let wrapper = CoreWrapper()
        let path = documentURL.path
        let directory = temporaryDirectory

        measure {
            do {
                try wrapper.translate(path, into: directory, with: nil, editable: true, scope: .document)
            } catch {
                XCTFail("translate threw \(error)")
            }
        }
    }
}

/// Fulfills its expectation once, whichever way the navigation ends.
/// Also used by `PrintAppearanceTests`.
class NavigationRecorder: NSObject, WKNavigationDelegate {
    let finished: XCTestExpectation
    private(set) var error: Error?
    private var isDone = false

    init(finished: XCTestExpectation) {
        self.finished = finished
    }

    private func complete(_ error: Error?) {
        guard !isDone else { return }

        isDone = true
        self.error = error
        finished.fulfill()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        complete(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        complete(error)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        complete(error)
    }
}
