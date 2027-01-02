import XCTest

@testable import OpenDocumentReader

/// Tests of a document in the reader, on a window of its own.
class ReaderTestCase: XCTestCase {

    var documentURL: URL!
    var window: UIWindow!
    var controller: DocumentViewController!
    var document: Document!

    override func setUpWithError() throws {
        // every test opens its document at the top
        UserDefaults.standard.removeObject(forKey: "reading_positions")
        Self.forgetTheLook()
    }

    private static func forgetTheLook() {
        for key in ["pdf_page_by_page", "text_page_by_page", "text_scale"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        Self.forgetTheLook()
        // an open document loads again when the next test changes its file; one that failed to open
        // never says that it closed
        if let document, document.result != nil, !document.documentState.contains(.closed) {
            let closed = expectation(description: "closed")
            document.close { _ in closed.fulfill() }
            wait(for: [closed], timeout: Self.patience)
        }

        window?.isHidden = true
        window = nil
        controller = nil
        document = nil
    }

    /// On a key window, because the controller hands the web view to the
    /// document as it appears and the page has to be laid out to be tapped.
    func present(_ url: URL) throws {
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

    // MARK: - the page

    /// Nil also for a page that is not there yet.
    @discardableResult
    func evaluate(_ script: String) -> Any? {
        evaluate(script, in: controller.webview)
    }

    func waitForPage(where condition: String, file: StaticString = #filePath, line: UInt = #line) {
        waitForPage(in: controller.webview, where: condition, file: file, line: line)
    }

    /// The alert that comes up over the reader.
    func waitForAlert(file: StaticString = #filePath, line: UInt = #line) -> UIAlertController? {
        waitUntil(file: file, line: line) { self.controller.presentedViewController is UIAlertController }

        return controller.presentedViewController as? UIAlertController
    }

    // MARK: - what the tests do in it

    static let editedText = "Edited by the test"

    /// The text as the pages show it; the runs with an id are the hidden source.
    static let shownRun = ".odr-pagination-body x-s"

    func save() {
        let saved = expectation(description: "saved")
        controller.session.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
    }

    static func picture(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1

        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Where the page says the reader is.
    func place() -> ReadingPosition.Place? {
        let answered = expectation(description: "the place")
        var place: ReadingPosition.Place?
        controller.readPosition {
            place = $0?.place
            answered.fulfill()
        }
        wait(for: [answered], timeout: Self.patience)

        return place
    }

    /// The page answers each call in turn, so the place is kept once this returns.
    func remember() {
        controller.rememberPosition()
        evaluate("0")
    }

    /// How far down the page is scrolled.
    func scrolledDown() -> CGFloat {
        let scrollView = controller.webview.scrollView

        return scrollView.contentOffset.y + scrollView.adjustedContentInset.top
    }

    func scrollHalfway() {
        let scrollView = controller.webview.scrollView
        let insets = scrollView.adjustedContentInset
        let scrollable = scrollView.contentSize.height + insets.top + insets.bottom - scrollView.bounds.height
        scrollView.setContentOffset(CGPoint(x: 0, y: scrollable / 2 - insets.top), animated: false)
    }

    /// The page lays itself out in parts after it loads.
    func waitForTheHeightToSettle() {
        var height: CGFloat = -1
        waitUntil {
            let now = self.controller.webview.scrollView.contentSize.height
            defer { height = now }
            _ = XCTWaiter.wait(for: [self.expectation(description: "a moment")], timeout: 0.5)

            return now == height && now > 0
        }
    }

    func menuTitles() -> [String] {
        (controller.menuSections() as? [UIMenu] ?? []).flatMap { $0.children.map(\.title) }
    }

    /// Closes the document and opens the same file in a new reader.
    func reopen(where condition: String) throws {
        let closed = expectation(description: "closed")
        document.close { _ in closed.fulfill() }
        wait(for: [closed], timeout: Self.patience)

        try present(documentURL)
        openDocument(where: condition)
    }

    func openTheLongPdf() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "pdf")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")
    }

    func barContains(_ item: UIBarButtonItem) -> Bool {
        (controller.toolBar.items ?? []).contains { $0 === item }
    }

    func openDocument(where condition: String = "document.querySelectorAll('x-s').length > 0") {
        let opened = expectation(description: "opened")
        document.open { success in
            XCTAssertTrue(success)
            opened.fulfill()
        }
        wait(for: [opened], timeout: Self.patience)

        waitForPage(where: condition)
        // the buttons come with the page's load, a moment after its first text
        waitUntil { self.controller.hasRenderedDocument }
    }

    func openSheetForEditing() throws {
        documentURL = try copyFixture(ofType: "ods")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")

        controller.toggleEdit(controller.editButton)
        waitForTools()
    }

    /// By the key, which also opens it past the content, where a sheet has no cells to click.
    func openTheEditor(column: Int, row: Int) {
        _ = evaluate(
            """
            odr.goToCell(\(column), \(row));
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'F2', bubbles: true }));
            """)
    }

    /// Opens the cell editor, types `text` and presses Enter, as the reader does.
    func type(_ text: String, intoColumn column: Int, row: Int) {
        openTheEditor(column: column, row: row)
        waitForPage(where: "document.querySelector('.odr-sheet-editor') !== null")
        controller.webview.callAsyncJavaScript(
            """
            const editor = document.querySelector('.odr-sheet-editor');
            editor.value = text;
            editor.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
            """, arguments: ["text": text], in: nil, in: .page, completionHandler: nil)
    }

    /// Waits on the page's answer, not on the strip: a plain text file has none.
    func waitForTools(file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(file: file, line: line) { self.controller.session.isReady }
    }

    func waitForEditablePage() {
        waitForPage(where: "document.querySelectorAll('[contenteditable=\"true\"]').length > 0")
    }

    func saveAndStay() {
        let saved = expectation(description: "saved")
        controller.session.saveAndStay { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
    }

    /// An input at the caret, as the keyboard makes it.
    func input(_ type: String, _ data: String = "") {
        // the pages have no text for a moment while they are laid out again
        waitForPage(
            where:
                """
                (function () {
                    var node = window.getSelection().anchorNode;
                    (node.nodeType === 1 ? node : node.parentElement).dispatchEvent(new InputEvent('beforeinput', {
                        inputType: '\(type)', data: '\(data)', bubbles: true, cancelable: true
                    }));
                    return true;
                })()
                """)
    }

    /// What typing amounts to: the caret in a run, and a `beforeinput` the
    /// editor takes and applies itself - the same way odrcore's own tests type.
    func typeIntoTheFirstRun() {
        // the pages have no text for a moment while they are laid out again
        waitForPage(
            where:
                """
                (function () {
                    var run = document.querySelector('\(Self.shownRun)');
                    var range = document.createRange();
                    range.setStart(run.firstChild, 0);
                    range.collapse(true);
                    var selection = window.getSelection();
                    selection.removeAllRanges();
                    selection.addRange(range);
                    run.dispatchEvent(new InputEvent('beforeinput', {
                        inputType: 'insertText',
                        data: '\(Self.editedText) ',
                        bubbles: true,
                        cancelable: true
                    }));
                    return true;
                })()
                """)

        // the log is reported on the next turn
        _ = XCTWaiter.wait(for: [expectation(description: "the editor to log it")], timeout: 0.5)
    }

    /// The file as it now stands on disk, translated afresh.
    func reopenedText() throws -> String {
        let wrapper = try CoreWrapper(opening: documentURL.path, password: nil, editable: false, scope: .document)
        let url = try XCTUnwrap(wrapper.translation.pageURLs.first)

        var html = ""
        let fetched = expectation(description: "fetched")
        URLSession.shared.dataTask(with: url) { data, _, _ in
            html = String(decoding: data ?? Data(), as: UTF8.self)
            fetched.fulfill()
        }.resume()
        wait(for: [fetched], timeout: 30)

        return html
    }
}

/// Starts with a text document in the reader, not opened yet.
class TextReaderTestCase: ReaderTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()

        documentURL = try copyFixture(ofType: "odt")
        try present(documentURL)
    }
}
