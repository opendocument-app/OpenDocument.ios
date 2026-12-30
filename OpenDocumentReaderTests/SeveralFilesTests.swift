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
        XCTAssertEqual(list.documents.map(\.name), ["several-three.ods", "several-two.pdf", "several-one.odt"])
        XCTAssertEqual(list.documents.map(\.hasUnsavedEdits), [false, false, true])
        XCTAssertEqual(list.documents.map(\.kind), [.sheet, .pdf, .text])

        list.loadViewIfNeeded()
        let values = (0..<3).map {
            list.tableView(list.tableView, cellForRowAt: IndexPath(row: $0, section: 0)).accessibilityValue
        }
        XCTAssertEqual(values, [nil, nil, NSLocalizedString("unsaved_changes", comment: "")])

        list.close(list.documents[1])
        XCTAssertEqual(list.documents.map(\.name), ["several-three.ods", "several-one.odt"])
        XCTAssertEqual(documents.front?.name, "several-three.ods")
    }

    func testTheCrossOfARowLeavesTheListOnScreen() throws {
        start()
        for name in ["one", "two", "three"] { open(try file(name, "odt")) }
        documents.presentList(from: nil)
        waitUntil { self.documents.presentedViewController?.isBeingPresented == false }
        let navigation = try XCTUnwrap(documents.presentedViewController as? UINavigationController)
        let list = try XCTUnwrap(navigation.viewControllers.first as? OpenDocumentsList)

        // a hidden one, and the one on screen
        for row in [1, 0] {
            list.close(list.documents[row])
            pause(1)
            XCTAssertTrue(documents.presentedViewController === navigation)
        }
        XCTAssertEqual(list.documents.map(\.name), ["several-one.odt"])
        XCTAssertEqual(documents.documents.count, 1)
        navigation.dismiss(animated: false)
        waitUntil { self.documents.presentedViewController == nil }
    }

    func testAPlainTextFileHasTheGrayBand() throws {
        start()
        let url = store.deletingPathExtension().appendingPathExtension("txt")
        try Data("Some text\n".utf8).write(to: url)
        files.append(url)
        open(url)

        waitUntil { self.documents.front?.kind == .other }
        XCTAssertEqual(DocumentKind.other.color, .systemGray)
        XCTAssertEqual(DocumentKind.pdf.color, .systemRed)
    }

    // MARK: - a file that another app moves or changes

    private func rename(_ url: URL) throws -> URL {
        let renamed = url.deletingLastPathComponent().appendingPathComponent("several-renamed.odt")
        try? FileManager.default.removeItem(at: renamed)
        files.append(renamed)
        let done = expectation(description: "renamed")
        DispatchQueue.global().async {
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(
                writingItemAt: url, options: .forMoving, writingItemAt: renamed, options: .forReplacing, error: nil
            ) { from, to in
                try? FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        pause(1)

        return renamed
    }

    func testARenamedFileIsNotOpenedTwice() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        let reader = front
        open(try file("two", "pdf"))

        let renamed = try rename(first)
        browser.presentDocument(at: renamed)
        pause(2)

        XCTAssertEqual(documents.documents.map(\.name), ["several-renamed.odt", "several-two.pdf"])
        XCTAssertTrue(front === reader)
    }

    func testARenamedFileComesBackAfterItsReaderWent() throws {
        let hidden = try unloadOneWithEdits()
        let renamed = try rename(hidden.url)

        browser.presentDocument(at: renamed)
        waitUntil { self.documents.front?.reader?.isEditSessionReady == true }
        XCTAssertTrue(documents.front === hidden)
        XCTAssertEqual(documents.documents.map(\.name), ["several-renamed.odt", "several-two.pdf"])
        XCTAssertTrue(shows("Unsaved", in: front))
        XCTAssertFalse(try XCTUnwrap(front.document).needsNewPlace)
    }

    /// Without a coordinator, as a share or a sync may do it, so that nobody is told.
    private func change(_ url: URL) throws -> Data {
        let changed = try Data(
            contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "test-long", withExtension: "odt")))
        try changed.write(to: url)

        return changed
    }

    private func length(in reader: DocumentViewController) -> Int {
        let done = expectation(description: "evaluated")
        var length = 0
        reader.webview.evaluateJavaScript("document.body.textContent.length") { value, _ in
            length = value as? Int ?? 0
            done.fulfill()
        }
        wait(for: [done], timeout: Self.patience)

        return length
    }

    func testAnOpenFileThatChangedIsReadAgain() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        let before = length(in: front)
        open(try file("two", "pdf"))
        _ = try change(first)

        browser.presentDocument(at: first)
        waitUntil { self.isUp(first) && ![0, before].contains(self.length(in: self.front)) }
        XCTAssertEqual(documents.documents.count, 2)
        XCTAssertEqual(front.document?.edit, false)

        // and it saves as usual
        edit(front, "Unsaved")
        let saved = expectation(description: "saved")
        front.saveAndStay { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
        XCTAssertFalse(front.hasUnsavedEdits)
    }

    func testAnOpenFileThatChangedUnderEditsKeepsThem() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        open(try file("two", "pdf"))
        let changed = try change(first)

        browser.presentDocument(at: first)
        waitUntil { !self.front.noticeBar.isHidden }
        XCTAssertEqual(
            front.noticeBar.text,
            String(format: NSLocalizedString("original_changed", comment: ""), first.lastPathComponent))
        XCTAssertTrue(shows("Unsaved", in: front))
        XCTAssertTrue(front.hasUnsavedEdits)
        XCTAssertTrue(try XCTUnwrap(front.document).needsNewPlace)
        XCTAssertEqual(try Data(contentsOf: first), changed)
    }

    func testBackClosesTheShownDocumentAndLeavesTheOthers() throws {
        start()
        open(try file("one", "odt"))
        let second = try file("two", "pdf")
        open(second)

        front.returnToDocuments(self)
        waitUntil { self.browser.presentedViewController == nil && self.documents.documents.count == 1 }

        XCTAssertEqual(documents.documents.first?.name, "several-one.odt")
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
        XCTAssertEqual(documents.front?.name, "several-one.odt")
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

    func testLeavingTheAppCountsAsSeen() throws {
        start()
        open(try file("one", "odt"))
        pause(3)
        let left = Date()
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)

        let seen = try XCTUnwrap(DocumentsViewController(store: store).documents.first?.lastSeen)
        XCTAssertGreaterThanOrEqual(seen.timeIntervalSince(left), -0.1)
    }

    /// Nothing typed while the reader is about to go gets lost.
    func testTextTypedDuringAnUnloadKeepsTheReader() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        let reader = front
        open(try file("two", "pdf"))
        pause(2)
        let ask = try XCTUnwrap(reader.autosave?.ask)
        var typed = false
        reader.autosave?.ask = { leaving, then in
            ask(leaving) { answer in
                guard !typed else { return then(answer) }
                typed = true
                reader.webview.evaluateJavaScript(Self.typing("Later")) { _, _ in then(answer) }
            }
        }

        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { typed }
        pause(3)
        if hidden.reader != nil {
            NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
            waitUntil { hidden.reader == nil }
        }
        documents.show(hidden)
        waitUntil { self.front.isEditSessionReady }
        XCTAssertTrue(shows("Unsaved", in: front))
        XCTAssertTrue(shows("Later", in: front))
    }

    func testClosingADocumentThatStillLoadsSaysNothing() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        open(try file("two", "pdf"))
        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        waitUntil { hidden.reader == nil }

        weak var document: Document?
        weak var reader: DocumentViewController?
        autoreleasepool {
            documents.show(hidden)
            document = front.document
            reader = front
            XCTAssertNotNil(document)
            documents.close(hidden)
        }
        waitUntil { document == nil && reader == nil }
        pause(2)

        XCTAssertNil(documents.presentedViewController)
        XCTAssertEqual(documents.documents.map(\.name), ["several-two.pdf"])
        XCTAssertTrue(isUp(try XCTUnwrap(documents.front?.url)))
    }

    func testTheCleanupLeavesTheChangesOfAnUnloadedDocument() throws {
        let hidden = try unloadOneWithEdits()
        Checkpoints.shared.cleanUp(now: Date(timeIntervalSinceNow: 2 * Checkpoints.lifetime))

        documents.show(hidden)
        waitUntil { self.front.isEditSessionReady }
        XCTAssertTrue(shows("Unsaved", in: front))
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

        // removed off the main thread
        waitUntil { Checkpoints.shared.all().isEmpty }
        XCTAssertEqual(try Data(contentsOf: hidden.url), before)
    }

    func testAReaderThatGoesOffersTheChangesAgain() throws {
        let hidden = try unloadOneWithEdits()
        documents.show(hidden)
        documents.closeUnshown(hidden)

        waitUntil { Checkpoints.shared.left().count == 1 }
    }

    /// The file opens as it is, and what was kept is still there.
    func testACheckpointThatDoesNotOpenIsSaid() throws {
        let hidden = try unloadOneWithEdits()
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        // no format odrcore knows
        try Data((0..<2).flatMap { _ in (0...255).map(UInt8.init) }).write(to: kept)

        documents.show(hidden)
        waitUntil { hidden.reader?.hasRenderedDocument == true && !self.front.noticeBar.isHidden }

        XCTAssertEqual(front.noticeBar.text, NSLocalizedString("checkpoint_gone", comment: ""))
        XCTAssertEqual(documents.documents.count, 2)
        XCTAssertNil(documents.presentedViewController)
        XCTAssertEqual(Checkpoints.shared.left().count, 1)
    }

    /// The app was stopped, and the first document has changes on disk.
    private func restartWithEdits(from fixture: String = "test", password: String? = nil) throws -> OpenDocument {
        let hidden = try unloadOneWithEdits(from: fixture, password: password)
        let url = hidden.url
        documents.documents.forEach { $0.reader?.letGo() }
        documents.documents.forEach { $0.forget() }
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

    /// They open as unsaved, and Save asks for a place.
    func testClosingWithAChangedOriginalAsksForAPlace() throws {
        let left = try restartWithEdits()
        let changed = try change(left.url)

        documents.close(left)
        XCTAssertEqual(question()?.title, NSLocalizedString("alert_unsaved_changes", comment: ""))
        try answer(NSLocalizedString("yes", comment: ""))
        waitUntil { self.picker != nil }
        let picker = try XCTUnwrap(picker)
        picker.dismiss(animated: false)
        waitUntil { self.picker == nil }
        picker.delegate?.documentPickerWasCancelled?(picker)
        pause(1)

        XCTAssertEqual(documents.documents.count, 2)
        XCTAssertTrue(front.hasUnsavedEdits)
        XCTAssertEqual(try Data(contentsOf: left.url), changed)
        XCTAssertEqual(Checkpoints.shared.all().count, 1)
    }

    private var picker: UIDocumentPickerViewController? {
        var over = documents.presentedViewController
        while let next = over?.presentedViewController { over = next }

        return over as? UIDocumentPickerViewController
    }

    /// The changes are all there is left of it.
    func testChangesOfAFileThatIsGoneStayInTheList() throws {
        let hidden = try unloadOneWithEdits()
        let url = hidden.url
        documents.documents.forEach {
            $0.reader?.letGo()
            $0.forget()
        }
        try FileManager.default.removeItem(at: url)

        let next = DocumentsViewController(store: store)
        XCTAssertEqual(next.documents.map(\.name), ["several-one.odt", "several-two.pdf"])
        XCTAssertEqual(next.documents.first?.hasUnsavedEdits, true)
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

    func testEditsOfAFileWithAPasswordComeBack() throws {
        let hidden = try unloadOneWithEdits(from: "test-password", password: "passwort")
        XCTAssertTrue(hidden.hasUnsavedEdits)

        documents.show(hidden)
        waitUntil { self.front.isEditSessionReady && self.front.hasUnsavedEdits }

        XCTAssertNil(documents.presentedViewController)
        waitForPage(in: front, where: "document.body.textContent.indexOf('Unsaved') >= 0")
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
        XCTAssertEqual(documents.documents.map(\.name), ["several-one.odt", "several-three.odt"])
    }

    func testTheOpenDocumentsAreThereAtTheNextStart() throws {
        start()
        open(try file("one", "odt"))
        open(try file("two", "pdf"))

        let next = DocumentsViewController(store: store)
        XCTAssertEqual(next.documents.map(\.name), ["several-one.odt", "several-two.pdf"])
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
                .init(name: "several-one.odt", kind: .text, isUnsaved: true),
                .init(name: "several-two.pdf", kind: .pdf, isUnsaved: false),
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

    func testSideBySideNeedsRoomForTwo() throws {
        start(width: 780)
        open(try file("one", "odt"))
        open(try file("two", "pdf"))
        XCTAssertFalse(documents.offersSideBySide)

        window.frame.size.width = 1194
        documents.view.layoutIfNeeded()
        pause(0.5)
        documents.toggleSideBySide()
        XCTAssertEqual(documents.shown.count, 2)

        window.frame.size.width = 780
        documents.view.layoutIfNeeded()
        pause(0.5)
        XCTAssertEqual(documents.shown.count, 1)
        // the hidden one has no half any more
        for document in documents.documents { XCTAssertEqual(document.reader?.pageAreaInsets, .zero) }
    }

    /// The room of the page counts, not the one of the window.
    func testTheOverviewStandsBesideThePageWhereAHalfIsWide() throws {
        start(width: 1366)
        open(try file("one", "odt"))
        open(try file("two", "pdf"))
        documents.toggleSideBySide()
        documents.view.layoutIfNeeded()
        pause(0.5)
        front.openOverview()
        front.view.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(front.overview).view.frame.width, 300, accuracy: 1)
        XCTAssertEqual(front.webview.frame.width, 383, accuracy: 1)

        window.frame.size.width = 1000
        documents.view.layoutIfNeeded()
        pause(0.5)
        front.view.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(front.overview).view.frame.width, 500, accuracy: 1)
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

    // MARK: - a document that is not in front

    func testEditsOfAHiddenReaderStayWhenAnotherOneGoesHome() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        edit(front, "Unsaved")
        let reader = front
        open(try file("two", "pdf"))

        front.returnToDocuments(self)
        waitUntil { self.browser.presentedViewController == nil && self.documents.documents.count == 1 }
        documents.pick(documents.documents[0])
        waitUntil { self.isUp(first) }

        XCTAssertTrue(front === reader)
        XCTAssertTrue(front.hasUnsavedEdits)
        XCTAssertTrue(shows("Unsaved", in: front))
    }

    func testAHiddenDocumentThatBreaksLeavesTheOneInFront() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        let second = try file("two", "pdf")
        open(second)

        let done = expectation(description: "written")
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: first, options: .forReplacing, error: nil) { url in
                // no format odrcore knows
                try? Data((0..<2).flatMap { _ in (0...255).map(UInt8.init) }).write(to: url)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        waitUntil { self.documents.documents.count == 1 }
        pause(2)

        XCTAssertTrue(isUp(second))
        XCTAssertTrue(documents.presentedViewController is UIAlertController)
    }

    /// The pass is said for the document on screen, not for the edit of a hidden one.
    func testThePassIsSaidForTheDocumentInFront() throws {
        start()
        open(try file("one", "odt"))
        edit(front, "Unsaved")
        open(try file("two", "pdf"))

        NotificationCenter.default.post(name: Pass.didUnlock, object: nil)
        waitUntil { self.documents.presentedViewController is UIAlertController }
        XCTAssertEqual(
            (documents.presentedViewController as? UIAlertController)?.message,
            NSLocalizedString("pass_restored", comment: ""))
        waitUntil { self.documents.presentedViewController == nil }
    }

    func testAFileTappedTwiceOpensOnce() throws {
        start()
        let url = try file("one", "odt")
        browser.presentDocument(at: url)
        browser.presentDocument(at: url)
        waitUntil { self.isUp(url) }
        pause(1)

        XCTAssertEqual(documents.documents.count, 1)
    }

    /// The edits stay, and so does the edit.
    func testTypingGoesOnWhenTheFileChangesUnderRestoredEdits() throws {
        let hidden = try unloadOneWithEdits()
        documents.show(hidden)
        waitUntil { self.front.isEditSessionReady && self.front.hasUnsavedEdits }
        _ = try change(hidden.url)

        browser.presentDocument(at: hidden.url)
        waitUntil { !self.front.noticeBar.isHidden }
        waitForPage(in: front, where: "odr.editing.isEnabled()")
        waitForPage(in: front, where: Self.typing("Later"))
        pause(1)

        XCTAssertTrue(shows("Later", in: front))
        XCTAssertTrue(shows("Unsaved", in: front))
    }

    /// The save that waited for the restored edits does not come with a later edit.
    func testAFailedRestoreForgetsWhatWaitedForIt() throws {
        let hidden = try unloadOneWithEdits()
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        try Data((0..<2).flatMap { _ in (0...255).map(UInt8.init) }).write(to: kept)

        documents.show(hidden)
        var ran = false
        front.afterRestoring { ran = true }
        waitUntil { self.front.hasRenderedDocument && !self.front.noticeBar.isHidden }
        front.toggleEdit(front.editButton)
        waitUntil { self.front.isEditSessionReady }
        pause(1)

        XCTAssertFalse(ran)
    }

    func testChangesAreFoundAfterTheFileWasRenamed() throws {
        let hidden = try unloadOneWithEdits()
        let url = hidden.url
        documents.documents.forEach {
            $0.reader?.letGo()
            $0.forget()
        }
        _ = try rename(url)

        let next = DocumentsViewController(store: store)
        XCTAssertEqual(next.documents.map(\.name), ["several-renamed.odt", "several-two.pdf"])
        XCTAssertEqual(next.documents.map(\.hasUnsavedEdits), [true, false])
    }

    /// A checkpoint that odrcore did not take whole is not all of the edits.
    func testAReaderStaysWhenOnlySomeOfItsEditsAreKept() throws {
        start()
        let first = try file("one", "odt")
        open(first)
        let reader = front
        edit(reader, "Unsaved")
        let ask = try XCTUnwrap(reader.autosave?.ask)
        reader.autosave?.ask = { insisting, then in
            ask(insisting) { answer in
                guard case .changes(let payload) = answer else { return then(answer) }
                then(.changes(Self.addingARefusedOperation(to: payload)))
            }
        }
        open(try file("two", "pdf"))
        pause(2)

        let hidden = try XCTUnwrap(documents.document(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        pause(3)

        XCTAssertTrue(hidden.reader === reader)
    }

    private static func addingARefusedOperation(to payload: String) -> String {
        var content = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] ?? [:]
        content["ops"] =
            (content["ops"] as? [Any] ?? []) + [["op": "insertText", "id": 99_999_999, "offset": 0, "text": "Refused"]]
        let data = (try? JSONSerialization.data(withJSONObject: content)) ?? Data()

        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - helpers

    private func edit(_ reader: DocumentViewController, _ text: String) {
        reader.toggleEdit(reader.editButton)
        waitUntil { reader.isEditSessionReady }
        waitForPage(
            in: reader,
            where: Self.typing(text))
        waitUntil { reader.hasUnsavedEdits }
    }

    private static func typing(_ text: String) -> String {
        """
        (function () {
            const run = document.querySelector('.odr-pagination-body x-s');
            if (!run || !run.firstChild) { return false; }
            getSelection().collapse(run.firstChild, 0);
            run.dispatchEvent(new InputEvent('beforeinput', {
                inputType: 'insertText', data: '\(text)', bubbles: true, cancelable: true }));
            return true;
        })()
        """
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
