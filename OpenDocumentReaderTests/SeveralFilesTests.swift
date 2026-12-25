import WebKit
import XCTest

@testable import OpenDocumentReader

/// Several documents open at the same time: the number, the list, the tabs and side by side.
class SeveralFilesTests: XCTestCase {
    private var browser: DocumentBrowserViewController!
    private var window: UIWindow!
    private var files: [URL] = []

    private static let patience: TimeInterval = 240
    private var store: URL!

    private var documents: DocumentsViewController { browser.documents }
    private var front: DocumentViewController { documents.front!.reader! }

    override func setUp() {
        store = FileManager.default.temporaryDirectory.appendingPathComponent("open-\(UUID().uuidString).json")
        DocumentBrowserViewController.openDocumentsStore = store
        for checkpoint in Checkpoints.shared.all() { Checkpoints.shared.remove(checkpoint.id) }
        UserDefaults.standard.removeObject(forKey: "reading_positions")
    }

    override func tearDown() {
        guard browser != nil else { return }

        for document in documents.documents { document.reader?.letGo() }
        if browser.presentedViewController != nil {
            let gone = expectation(description: "gone")
            browser.dismiss(animated: false) { gone.fulfill() }
            wait(for: [gone], timeout: 10)
        }
        window.isHidden = true
        window = nil
        browser = nil
        pause(0.5)
        for file in files + [store!] { try? FileManager.default.removeItem(at: file) }
        for checkpoint in Checkpoints.shared.all() { Checkpoints.shared.remove(checkpoint.id) }
    }

    private func start(width: CGFloat = 390) {
        browser = DocumentBrowserViewController(forOpening: nil)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 844))
        // the browser presents nothing in a window without a scene
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = CGRect(x: 0, y: 0, width: width, height: 844)
        window.rootViewController = browser
        window.makeKeyAndVisible()
    }

    private func file(_ name: String, _ pathExtension: String, from fixture: String = "test") throws -> URL {
        let folder = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let url = folder.appendingPathComponent("several-\(name).\(pathExtension)")
        try? FileManager.default.removeItem(at: url)
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: fixture, withExtension: pathExtension))
        try FileManager.default.copyItem(at: source, to: url)
        files.append(url)

        return url
    }

    private func open(_ url: URL) {
        browser.presentDocument(at: url)
        waitUntil { self.isUp(url) }
    }

    private func isUp(_ url: URL) -> Bool {
        documents.isOnScreen && documents.front?.url == url && documents.front?.reader?.hasRenderedDocument == true
            && !documents.isBeingPresented
    }

    // MARK: - the number and the list

    func testOneDocumentLooksAsBefore() throws {
        start()
        open(try file("one", "odt"))

        front.view.layoutIfNeeded()
        XCTAssertTrue(front.documentNumber.isHidden)
        XCTAssertTrue(front.documentTabs.isHidden)
        XCTAssertFalse(front.documentTitleLabel.isHidden)
    }

    func testAnotherFileJoinsAndNothingIsAsked() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        let reader = front

        open(try file("two", "pdf"))

        XCTAssertNil(documents.presentedViewController)
        XCTAssertEqual(documents.documents.count, 2)
        front.view.layoutIfNeeded()
        XCTAssertFalse(front.documentNumber.isHidden)
        XCTAssertEqual(front.documentNumber.number, 2)
        XCTAssertTrue(reader.view.isHidden)

        // the first one is as it was left
        documents.showPrevious()
        XCTAssertTrue(front === reader)
        XCTAssertTrue(front.hasUnsavedEdits)
        XCTAssertFalse(front.view.isHidden)
        waitForPage(in: reader, where: "document.body.textContent.indexOf('Unsaved') >= 0")
    }

    func testAnOpenFileIsShownAndNotOpenedTwice() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        let reader = front
        open(try file("two", "pdf"))

        browser.presentDocument(at: first)

        XCTAssertTrue(front === reader)
        XCTAssertEqual(documents.documents.count, 2)
    }

    func testTheListShowsTheNewestFirstAndClosesOne() throws {
        start()
        open(try file("one", "odt"))
        edit(front, "Unsaved")
        open(try file("two", "pdf"))
        open(try file("three", "ods"))

        let list = OpenDocumentsList(of: documents, offersFiles: true)
        XCTAssertEqual(list.documents.map(\.name), ["several-three", "several-two", "several-one"])
        XCTAssertEqual(list.documents.map(\.hasUnsavedEdits), [false, false, true])
        XCTAssertEqual(list.documents.map(\.kind), [.sheet, .pdf, .text])

        list.close(list.documents[1])
        XCTAssertEqual(list.documents.map(\.name), ["several-three", "several-one"])
        XCTAssertEqual(documents.front?.name, "several-three")
    }

    func testBackClosesTheShownDocumentAndLeavesTheOthers() throws {
        start()
        open(try file("one", "odt"))
        let second = try file("two", "pdf")
        open(second)

        front.returnToDocuments(self)
        waitUntil { self.browser.presentedViewController == nil && self.documents.documents.count == 1 }

        XCTAssertEqual(documents.documents.first?.name, "several-one")
        let items = browser.additionalTrailingNavigationBarButtonItems
        XCTAssertEqual(items.first?.accessibilityValue, "1")

        // the number brings it back
        documents.pick(documents.documents[0])
        waitUntil { self.documents.isOnScreen && self.front.view.window != nil }
        XCTAssertFalse(front.view.isHidden)
    }

    func testClosingADocumentWithEditsAsksAndShowsTheNext() throws {
        start()
        open(try file("one", "odt"))
        open(try file("two", "odt"))
        edit(front, "Unsaved")

        documents.close(try XCTUnwrap(documents.front))
        let alert = try XCTUnwrap(documents.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("alert_unsaved_changes", comment: ""))
        documents.dismiss(animated: false)
        waitUntil { self.documents.presentedViewController == nil }
        XCTAssertEqual(documents.documents.count, 2)

        front.dropChanges()
        front.discardChanges()
        waitUntil { !self.front.hasUnsavedEdits || self.front.document?.edit == false }
        documents.close(try XCTUnwrap(documents.front))
        waitUntil { self.documents.documents.count == 1 }
        XCTAssertEqual(documents.front?.name, "several-one")
        XCTAssertTrue(documents.isOnScreen)
    }

    // MARK: - memory and time

    func testAnUnloadedDocumentComesBackWithItsEditsAndPlace() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        let before = try Data(contentsOf: first)
        open(try file("two", "pdf"))

        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { hidden.reader == nil }
        XCTAssertTrue(hidden.hasUnsavedEdits)
        XCTAssertTrue(Checkpoints.shared.left().isEmpty, "offered while its document is open")

        documents.show(hidden)
        waitUntil { self.front.isEditSessionReady && self.front.hasUnsavedEdits }
        waitForPage(in: front, where: "document.body.textContent.indexOf('Unsaved') >= 0")
        XCTAssertEqual(try Data(contentsOf: first), before)
    }

    // MARK: - coming back from a checkpoint

    /// Two documents, the first unloaded with unsaved edits.
    private func unloadOneWithEdits(from fixture: String = "test", password: String? = nil) throws -> OpenDocument {
        start()
        let first = try file("one", "odt", from: fixture)
        browser.presentDocument(at: first)
        if let password {
            waitUntil { self.documents.presentedViewController is UIAlertController }
            (documents.presentedViewController as? UIAlertController)?.textFields?.first?.text = password
            try answer(NSLocalizedString("ok", comment: ""))
        }
        waitUntil { self.isUp(first) }
        edit(front, "Unsaved")
        open(try file("two", "pdf"))
        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { hidden.reader == nil }

        return hidden
    }

    func testAReturningDocumentIsUnsavedFromTheStart() throws {
        let hidden = try unloadOneWithEdits()

        documents.show(hidden)
        XCTAssertFalse(front.isEditSessionReady)
        XCTAssertTrue(hidden.hasUnsavedEdits)
        XCTAssertEqual(front.documentTabs.tabs.map(\.isUnsaved), [true, false])

        documents.close(hidden)
        XCTAssertEqual(question()?.title, NSLocalizedString("alert_unsaved_changes", comment: ""))
        XCTAssertEqual(documents.documents.count, 2)
    }

    func testAnUnloadBeforeTheEditIsReadyKeepsTheEdits() throws {
        let hidden = try unloadOneWithEdits()
        documents.show(hidden)
        // it renders and does not get to its edit
        front.editsWhenShown = false
        waitUntil { hidden.reader?.hasRenderedDocument == true }

        documents.show(documents.documents[1])
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { hidden.reader == nil }
        XCTAssertTrue(hidden.hasUnsavedEdits)
        XCTAssertTrue(Checkpoints.shared.left().isEmpty, "offered while its document is open")

        documents.show(hidden)
        pause(5)
        XCTAssertTrue(front.isEditSessionReady && front.hasUnsavedEdits)
        XCTAssertTrue(shows("Unsaved", in: front))
    }

    func testSavingBeforeTheEditIsReadyWaitsForIt() throws {
        let hidden = try unloadOneWithEdits()
        documents.close(hidden)
        try answer(NSLocalizedString("yes", comment: ""))
        waitUntil { self.documents.documents.count == 1 }

        let wrapper = CoreWrapper()
        try wrapper.translate(
            hidden.url.path, into: NSTemporaryDirectory(), with: nil, editable: false, scope: .document)
        let page = try String(contentsOf: try XCTUnwrap(wrapper.pageURLs.first), encoding: .utf8)
        XCTAssertTrue(page.contains("Unsaved"))
        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    func testDiscardingBeforeTheEditIsReadyRemovesTheCheckpoint() throws {
        let hidden = try unloadOneWithEdits()
        let before = try Data(contentsOf: hidden.url)
        documents.close(hidden)
        try answer(NSLocalizedString("no", comment: ""))
        waitUntil { self.documents.documents.count == 1 }

        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
        XCTAssertEqual(try Data(contentsOf: hidden.url), before)
    }

    func testAReaderThatGoesOffersTheChangesAgain() throws {
        let hidden = try unloadOneWithEdits()
        documents.show(hidden)
        documents.closeUnshown(hidden)

        XCTAssertEqual(Checkpoints.shared.left().count, 1)
    }

    func testACheckpointThatDoesNotOpenIsOfferedAgain() throws {
        let hidden = try unloadOneWithEdits()
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        // no format odrcore knows
        try Data((0..<2).flatMap { _ in (0...255).map(UInt8.init) }).write(to: kept)

        documents.show(hidden)
        waitUntil { self.documents.documents.count == 1 }
        pause(1)

        XCTAssertEqual(Checkpoints.shared.left().count, 1)
    }

    /// The app was stopped, and the first document has changes on disk.
    private func restartWithEdits(from fixture: String = "test", password: String? = nil) throws -> OpenDocument {
        let hidden = try unloadOneWithEdits(from: fixture, password: password)
        let url = hidden.url
        documents.documents.forEach { $0.reader?.letGo() }
        Checkpoints.shared.all().forEach { Checkpoints.shared.setOpen($0.id, false) }
        let gone = expectation(description: "gone")
        browser.dismiss(animated: false) { gone.fulfill() }
        wait(for: [gone], timeout: 10)
        window.isHidden = true

        start()
        documents.pick(documents.documents[1])
        waitUntil { self.isUp(self.documents.documents[1].url) }

        return try XCTUnwrap(documents.document(at: url))
    }

    func testClosingAfterARestartAsksStraightAway() throws {
        let left = try restartWithEdits()
        XCTAssertNil(left.reader)
        XCTAssertTrue(left.hasUnsavedEdits)

        documents.close(left)
        XCTAssertEqual(question()?.title, NSLocalizedString("alert_unsaved_changes", comment: ""))
    }

    /// The edit that starts afterwards does not close the document.
    func testAnEditAfterACancelledCloseStaysOpen() throws {
        let left = try restartWithEdits()
        documents.close(left)
        try answer(NSLocalizedString("cancel", comment: ""))
        waitUntil { self.front.isEditSessionReady }
        pause(3)

        XCTAssertNil(documents.presentedViewController)
        XCTAssertEqual(documents.documents.count, 2)
        XCTAssertTrue(shows("Unsaved", in: front))
    }

    func testClosingFromTheBrowserAsksAndLeadsBack() throws {
        let hidden = try unloadOneWithEdits()
        front.returnToDocuments(self)
        waitUntil { self.browser.presentedViewController == nil && self.documents.documents.count == 1 }

        documents.close(hidden)
        waitUntil { self.documents.presentedViewController is UIAlertController }
        try answer(NSLocalizedString("no", comment: ""))
        waitUntil { self.browser.presentedViewController == nil && self.documents.documents.isEmpty }
        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
    }

    func testClosingWithAChangedOriginalOffersACopy() throws {
        let left = try restartWithEdits()
        let changed = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "test-long", withExtension: "odt"))
        try Data(contentsOf: changed).write(to: left.url)

        documents.close(left)
        XCTAssertEqual(
            question()?.message,
            String(format: NSLocalizedString("original_changed", comment: ""), left.url.lastPathComponent))
        try answer(NSLocalizedString("cancel", comment: ""))
        XCTAssertEqual(documents.documents.count, 2)
        XCTAssertEqual(Checkpoints.shared.left().count, 1)
    }

    /// The question comes first, and Save then needs the password.
    func testSavingAfterARestartAsksForThePassword() throws {
        let left = try restartWithEdits(from: "test-password", password: "passwort")
        documents.close(left)
        try answer(NSLocalizedString("yes", comment: ""))
        waitUntil { (self.documents.presentedViewController as? UIAlertController)?.textFields?.isEmpty == false }
        (documents.presentedViewController as? UIAlertController)?.textFields?.first?.text = "passwort"
        try answer(NSLocalizedString("ok", comment: ""))
        waitUntil { self.documents.documents.count == 1 }

        XCTAssertNoThrow(try OpenedFile(reading: left.url, password: "passwort").decode())
        XCTAssertThrowsError(try OpenedFile(reading: left.url, password: "wrong").decode())
        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    private func question() -> UIAlertController? {
        pause(1)

        return documents.presentedViewController as? UIAlertController
    }

    /// Taps the answer of the question on screen.
    private func answer(_ title: String) throws {
        let alert = try XCTUnwrap(question())
        let action = try XCTUnwrap(alert.actions.first { $0.title == title })
        let handler = try XCTUnwrap(action.value(forKey: "handler"))
        let gone = expectation(description: "gone")
        alert.dismiss(animated: false) { gone.fulfill() }
        wait(for: [gone], timeout: 10)
        unsafeBitCast(handler as AnyObject, to: (@convention(block) (UIAlertAction) -> Void).self)(action)
    }

    private func shows(_ text: String, in reader: DocumentViewController) -> Bool {
        let done = expectation(description: "evaluated")
        var result = false
        reader.webview.evaluateJavaScript("document.body.textContent.indexOf('\(text)') >= 0") { value, _ in
            result = value as? Bool == true
            done.fulfill()
        }
        wait(for: [done], timeout: Self.patience)

        return result
    }

    func testAReaderStaysWhenItsEditsCannotBeKept() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        let reader = front
        edit(reader, "Unsaved")
        reader.autosave?.ask = { _, then in then(.changes("not a payload")) }
        open(try file("two", "pdf"))
        pause(2)

        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        pause(3)

        XCTAssertTrue(hidden.reader === reader)
        XCTAssertTrue(reader.hasUnsavedEdits)
    }

    func testAPasswordIsNotAskedAgainOnTheWayBack() throws {
        start()
        let locked = try file("one", "odt", from: "test-password")
        browser.presentDocument(at: locked)
        waitUntil { self.documents.presentedViewController is UIAlertController }
        documents.dismiss(animated: false)
        waitUntil { self.documents.presentedViewController == nil }
        front.document?.password = "passwort"
        waitUntil { self.isUp(locked) }
        open(try file("two", "pdf"))

        let hidden = try XCTUnwrap(documents.document(at: locked))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { hidden.reader == nil }
        documents.show(hidden)
        waitUntil { self.isUp(locked) }

        XCTAssertNil(documents.presentedViewController)
        // the list of open documents never holds it
        XCTAssertFalse(try String(contentsOf: store, encoding: .utf8).contains("passwort"))
    }

    func testOnlyAFewReadersStayLoaded() throws {
        start()
        for name in ["one", "two", "three", "four"] { open(try file(name, "odt")) }

        waitUntil {
            self.documents.documents.filter { $0.reader != nil }.count == DocumentsViewController.hiddenReaders + 1
        }
        XCTAssertNil(documents.documents[0].reader)
        XCTAssertEqual(documents.documents.count, 4)
    }

    func testAPhoneClosesWhatNobodySawForADay() throws {
        start()
        open(try file("one", "odt"))
        edit(front, "Unsaved")
        open(try file("two", "pdf"))
        open(try file("three", "odt"))
        let later = Date(timeIntervalSinceNow: 25 * 60 * 60)

        documents.closeUnseen(now: later, isPhone: false)
        XCTAssertEqual(documents.documents.count, 3)

        documents.closeUnseen(now: later, isPhone: true)
        XCTAssertEqual(documents.documents.map(\.name), ["several-one", "several-three"])
    }

    func testTheOpenDocumentsAreThereAtTheNextStart() throws {
        start()
        open(try file("one", "odt"))
        open(try file("two", "pdf"))

        let next = DocumentsViewController(store: store)
        XCTAssertEqual(next.documents.map(\.name), ["several-one", "several-two"])
        XCTAssertEqual(next.documents.map(\.kind), [.text, .pdf])
        XCTAssertTrue(next.documents.allSatisfy { $0.reader == nil })
    }

    // MARK: - a wide window

    func testAWideWindowHasTabsWhereTheNameWas() throws {
        start(width: 1194)
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        open(try file("two", "pdf"))
        front.view.layoutIfNeeded()

        XCTAssertFalse(front.documentTabs.isHidden)
        XCTAssertTrue(front.documentTitleLabel.isHidden)
        XCTAssertTrue(front.documentNumber.isHidden)
        XCTAssertEqual(
            front.documentTabs.tabs,
            [
                .init(name: "several-one", kind: .text, isUnsaved: true),
                .init(name: "several-two", kind: .pdf, isUnsaved: false),
            ])

        front.documentTabs.onSelect?(0)
        XCTAssertEqual(documents.front?.url, first)
    }

    func testTabsShrinkAndTheRestGoesBehindANumber() {
        XCTAssertEqual(DocumentTabs.visible(count: 5, selected: 0, width: 616), 0..<5)
        XCTAssertEqual(DocumentTabs.visible(count: 6, selected: 0, width: 616), 0..<4)
        XCTAssertEqual(DocumentTabs.visible(count: 6, selected: 5, width: 616), 2..<6)
        XCTAssertEqual(DocumentTabs.visible(count: 3, selected: 1, width: 130), 1..<2)
    }

    func testSideBySideShowsTwoAndTheBarFollowsTheTouchedOne() throws {
        start(width: 1194)
        open(try file("one", "odt"))
        let first = front
        XCTAssertFalse(documents.offersSideBySide)
        open(try file("two", "pdf"))
        let second = front

        documents.toggleSideBySide()
        documents.view.layoutIfNeeded()
        pause(0.5)

        XCTAssertEqual(documents.shown.count, 2)
        XCTAssertTrue(front === second)
        XCTAssertFalse(first.view.isHidden)
        XCTAssertFalse(second.view.isHidden)
        XCTAssertEqual(first.webview.frame.width, 597, accuracy: 1)
        XCTAssertEqual(second.webview.frame.width, 597, accuracy: 1)
        XCTAssertEqual(first.webview.frame.minY, second.webview.frame.minY, accuracy: 1)

        // each half gets its own touches, and the bar is the front one's
        let inFirst = first.webview.convert(CGPoint(x: 300, y: 300), to: documents.view)
        let inSecond = second.webview.convert(CGPoint(x: 300, y: 300), to: documents.view)
        XCTAssertEqual(documents.view.hitTest(inFirst, with: nil)?.isDescendant(of: first.view), true)
        XCTAssertEqual(documents.view.hitTest(inSecond, with: nil)?.isDescendant(of: second.view), true)
        XCTAssertEqual(
            documents.view.hitTest(CGPoint(x: 30, y: second.barStack.frame.midY), with: nil)?.isDescendant(
                of: second.view), true)

        documents.show(documents.documents[0])
        XCTAssertTrue(front === first)
        XCTAssertEqual(documents.shown.count, 2)
        first.toggleEdit(first.editButton)
        waitUntil { first.isEditSessionReady }
        pause(0.5)
        XCTAssertEqual(first.webview.frame.minY, second.webview.frame.minY, accuracy: 1)

        documents.toggleSideBySide()
        documents.view.layoutIfNeeded()
        XCTAssertEqual(documents.shown.count, 1)
        XCTAssertEqual(first.webview.frame.width, 1194, accuracy: 1)
        XCTAssertTrue(second.view.isHidden)
    }

    /// Both are served at the same time, so a later page of the first still loads.
    func testBothDocumentsAreServed() throws {
        start(width: 1194)
        open(try file("one", "pdf", from: "test-long"))
        let first = front
        open(try file("two", "odt"))

        documents.show(documents.documents[0])
        let url = try XCTUnwrap(first.document?.result)
        let loaded = expectation(description: "loaded")
        URLSession.shared.dataTask(with: url) { _, response, _ in
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            loaded.fulfill()
        }.resume()
        wait(for: [loaded], timeout: 30)
    }

    // MARK: - helpers

    private func edit(_ reader: DocumentViewController, _ text: String) {
        reader.toggleEdit(reader.editButton)
        waitUntil { reader.isEditSessionReady }
        waitForPage(
            in: reader,
            where: """
                (function () {
                    const run = document.querySelector('.odr-pagination-body x-s');
                    if (!run || !run.firstChild) { return false; }
                    getSelection().collapse(run.firstChild, 0);
                    run.dispatchEvent(new InputEvent('beforeinput', {
                        inputType: 'insertText', data: '\(text)', bubbles: true, cancelable: true }));
                    return true;
                })()
                """)
        waitUntil { reader.hasUnsavedEdits }
    }

    private func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: seconds)
    }

    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(Self.patience)
        while Date() < deadline {
            if condition() { return }
            pause(0.1)
        }

        XCTFail("timed out", file: file, line: line)
    }

    private func waitForPage(
        in reader: DocumentViewController, where condition: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        waitUntil(file: file, line: line) {
            let done = self.expectation(description: "evaluated")
            var result = false
            reader.webview.evaluateJavaScript(condition) { value, _ in
                result = value as? Bool == true
                done.fulfill()
            }
            self.wait(for: [done], timeout: Self.patience)

            return result
        }
    }
}
