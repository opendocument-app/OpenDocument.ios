import WebKit
import XCTest

@testable import OpenDocumentReader

/// Checkpoints of an edit, and how one comes back after the app was stopped.
class AutosaveTests: XCTestCase {
    private var url: URL!
    private var window: UIWindow!
    private var controller: DocumentViewController!
    private var document: Document!

    private static let marker = "KeptByTheCheckpoint"
    /// Typed only into the file with a password.
    private static let secret = "ReadableWithThePasswordOnly"
    /// The password of `test-password.odt`.
    private static let password = "passwort"
    private static let patience: TimeInterval = 240

    override func setUp() {
        Autosave.pause = 0.3
        Self.removeCheckpoints()
        UserDefaults.standard.removeObject(forKey: "reading_positions")
    }

    override func tearDown() {
        Autosave.pause = 5
        Autosave.retry = 30
        leave()
        Self.removeCheckpoints()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private static func removeCheckpoints() {
        for checkpoint in Checkpoints.shared.all() { Checkpoints.shared.remove(checkpoint.id) }
    }

    // MARK: - after the app was stopped

    func testChangesComeBackAfterTheAppWasStopped() throws {
        try openForEditing("test", "odt")
        let before = try Data(contentsOf: url)
        typeText()
        waitForACheckpoint()
        XCTAssertEqual(try Data(contentsOf: url), before, "the file itself changed")
        XCTAssertTrue(Checkpoints.shared.left().isEmpty, "offered while it is open")

        stopTheApp()
        try open()
        waitUntil { !self.controller.noticeBar.isHidden }
        XCTAssertEqual(
            controller.noticeBar.actions.map(\.title),
            ["changes_restore", "changes_discard"].map { NSLocalizedString($0, comment: "") })

        controller.noticeBar.tap(0)
        waitUntil { self.controller.isEditSessionReady && self.controller.hasUnsavedEdits }
        waitForPage(where: Self.showsTheMarker)
        XCTAssertEqual(try Data(contentsOf: url), before, "the restore wrote the file")
        XCTAssertTrue(controller.saveButton.isEnabled)

        save()
        waitUntil { Checkpoints.shared.all().isEmpty }
        XCTAssertFalse(controller.hasUnsavedEdits)
        XCTAssertTrue(try text(of: url).contains(Self.marker))
    }

    func testMoreChangesAfterARestoreAreKeptWithTheFirst() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        try open()
        waitUntil { !self.controller.noticeBar.isHidden }
        controller.noticeBar.tap(0)
        waitUntil { self.controller.isEditSessionReady }
        waitForPage(where: Self.showsTheMarker)
        let first = Checkpoints.shared.all().first?.file

        typeText("AndMore")
        waitUntil { Checkpoints.shared.all().first?.file != first }

        XCTAssertEqual(Checkpoints.shared.all().count, 1)
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        let text = try text(of: kept)
        XCTAssertTrue(text.contains(Self.marker))
        XCTAssertTrue(text.contains("AndMore"))
    }

    func testDiscardRemovesWhatWasKept() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()

        try open()
        waitUntil { !self.controller.noticeBar.isHidden }
        controller.noticeBar.tap(1)

        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
        XCTAssertTrue(controller.noticeBar.isHidden)
    }

    func testTheBrowserOffersWhatWasKept() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()

        let browser = DocumentBrowserViewController(forOpening: nil)
        browser.loadViewIfNeeded()
        browser.offerKeptChanges()

        XCTAssertFalse(browser.keptBar.isHidden)
        XCTAssertEqual(browser.keptBar.text?.hasPrefix(url.lastPathComponent), true)
        browser.keptBar.tap(1)
        XCTAssertTrue(browser.keptBar.isHidden)
        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
    }

    func testAChangedOriginalIsNotOverwritten() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        let changed = try Data(contentsOf: fixture("test-long", "odt"))
        try changed.write(to: url)

        try open()
        waitUntil { !self.controller.noticeBar.isHidden }
        controller.noticeBar.tap(0)
        waitUntil { self.controller.presentedViewController is UIAlertController }

        let alert = try XCTUnwrap(controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(
            alert.message, String(format: NSLocalizedString("original_changed", comment: ""), url.lastPathComponent))
        XCTAssertEqual(alert.actions.last?.title, NSLocalizedString("save_copy", comment: ""))
        XCTAssertNil(document.restored)
        XCTAssertEqual(try Data(contentsOf: url), changed)
        XCTAssertEqual(Checkpoints.shared.left().count, 1)
    }

    // MARK: - every kind of file

    func testEveryKindOfFileIsKept() throws {
        for (name, pathExtension, change) in [
            ("test", "ods", "odr.editing.insertRows('above')"), ("test", "csv", "odr.editing.insertRows('above')"),
            ("test", "odp", "odr.editing.insertSlide({ layout: 0, index: 1 })"),
            ("test", "pdf", "odr.annotation.insertPage(0)"),
        ] {
            try openForEditing(name, pathExtension)
            _ = evaluate("odr.goToCell && document.querySelector('td') && odr.goToCell(0, 0)")
            _ = evaluate(change)
            waitUntil { self.controller.hasUnsavedEdits }
            waitForACheckpoint()
            stopTheApp()

            try open()
            waitUntil { !self.controller.noticeBar.isHidden }
            controller.noticeBar.tap(0)
            waitUntil { self.controller.isEditSessionReady && self.controller.hasUnsavedEdits }
            let before = try Data(contentsOf: url)
            save()
            waitUntil { Checkpoints.shared.all().isEmpty }
            XCTAssertNotEqual(try Data(contentsOf: url), before, pathExtension)
            leave()
        }
    }

    func testAPlainTextFileIsKept() throws {
        url = try documentsFolder().appendingPathComponent("autosave.txt")
        try Data("One line\n".utf8).write(to: url)
        try open()
        controller.toggleEdit(controller.editButton)
        waitUntil { self.controller.isEditSessionReady }
        waitForPage(
            where: """
                (function () {
                    const line = document.querySelector('[contenteditable]');
                    if (!line) { return false; }
                    line.focus();
                    document.execCommand('insertText', false, '\(Self.marker)');
                    return true;
                })()
                """)
        waitForACheckpoint()

        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        XCTAssertTrue(try String(contentsOf: kept, encoding: .utf8).contains(Self.marker))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "One line\n")
    }

    // MARK: - while editing

    func testAnOpenCellIsKeptAndStaysOpen() throws {
        try openForEditing("test", "ods")
        _ = evaluate(
            """
            odr.goToCell(0, 1);
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'F2', bubbles: true }));
            """)
        waitForPage(where: "document.querySelector('.odr-sheet-editor') !== null")
        _ = evaluate(
            """
            const editor = document.querySelector('.odr-sheet-editor');
            editor.value = '\(Self.marker)';
            editor.dispatchEvent(new InputEvent('input', { bubbles: true }));
            editor.setSelectionRange(3, 3);
            """)

        controller.keepBeforeLeaving()
        waitForACheckpoint()

        XCTAssertEqual(
            evaluate(
                "(e => e && e.value === '\(Self.marker)' && e.selectionStart === 3)(document.querySelector('.odr-sheet-editor'))"
            ) as? Bool, true)
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        XCTAssertTrue(try text(of: kept).contains(Self.marker))
    }

    func testNothingIsKeptWhileTextIsComposed() throws {
        try openForEditing("test", "odt")
        _ = evaluate("window.dispatchEvent(new Event('compositionstart'))")
        typeText()
        pause(2)
        XCTAssertTrue(Checkpoints.shared.all().isEmpty)

        _ = evaluate("window.dispatchEvent(new Event('compositionend'))")
        waitForACheckpoint()
    }

    func testAnUndoneChangeLeavesNothing() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()

        controller.undoTapped(controller.undoButton)

        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    func testChangesAfterASaveAreKept() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        save()
        waitUntil { Checkpoints.shared.all().isEmpty }

        typeText("AfterTheSave")
        waitForACheckpoint()

        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        let text = try text(of: kept)
        XCTAssertEqual(text.components(separatedBy: Self.marker).count, 2)
        XCTAssertTrue(text.contains("AfterTheSave"))
    }

    func testDiscardingTheEditRemovesTheCheckpoint() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()

        controller.discardChanges()

        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    /// The last good state stays, the changes are kept as they are, and the reader hears once.
    func testChangesThatDoNotApplyAreSaidOnce() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        let good = try XCTUnwrap(Checkpoints.shared.all().first)

        controller.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText("Lost")
        waitUntil { !self.controller.noticeBar.isHidden }

        XCTAssertEqual(
            controller.noticeBar.actions.map(\.title), [NSLocalizedString("save_copy", comment: "")])
        XCTAssertEqual(Checkpoints.shared.all(), [good])
        let folder = try XCTUnwrap(Checkpoints.shared.url(of: good)).deletingLastPathComponent()
        XCTAssertEqual(
            try String(contentsOf: folder.appendingPathComponent("changes.json"), encoding: .utf8), "not a payload")
        XCTAssertNil(controller.presentedViewController)

        controller.noticeBar.hide()
        typeText("Again")
        pause(2)
        XCTAssertTrue(controller.noticeBar.isHidden)
    }

    func testAFailureIsTriedAgainWithoutANewChange() throws {
        Autosave.retry = 1
        try openForEditing("test", "odt")
        let ask = try XCTUnwrap(controller.autosave?.ask)
        controller.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText()
        waitUntil { !self.controller.noticeBar.isHidden }
        XCTAssertNil(Checkpoints.shared.all().first?.file)

        controller.autosave?.ask = ask
        waitForACheckpoint()

        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        XCTAssertTrue(try text(of: kept).contains(Self.marker))
    }

    func testEachRunOfFailuresIsSaidOnce() throws {
        try openForEditing("test", "odt")
        let ask = try XCTUnwrap(controller.autosave?.ask)
        controller.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText()
        waitUntil { !self.controller.noticeBar.isHidden }
        controller.noticeBar.hide()

        controller.autosave?.ask = ask
        typeText("Works")
        waitForACheckpoint()
        XCTAssertTrue(controller.noticeBar.isHidden)

        controller.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText("Fails")
        waitUntil { !self.controller.noticeBar.isHidden }
    }

    func testACopyOfTheDocumentLeavesTheFileAlone() throws {
        try openForEditing("test", "odt")
        let before = try Data(contentsOf: url)
        typeText()
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("autosave-copy.odt")
        defer { try? FileManager.default.removeItem(at: copy) }

        let written = expectation(description: "written")
        document.writeCopy(to: copy) { success in
            XCTAssertTrue(success)
            written.fulfill()
        }
        wait(for: [written], timeout: Self.patience)

        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertTrue(document.hasUnwrittenEdits)
        XCTAssertTrue(try text(of: copy).contains(Self.marker))
    }

    // MARK: - a file with a password

    func testAFileWithAPasswordLeavesNoClearText() throws {
        try openForEditing("test-password", "odt", password: Self.password)
        typeText(Self.secret)
        waitForACheckpoint()
        controller.autosave?.ask = { _, then in then(.changes(Self.secret)) }
        typeText(Self.secret)
        waitUntil { !self.controller.noticeBar.isHidden }

        XCTAssertEqual(try filesWithTheSecret(), [])

        stopTheApp()
        try open(password: nil)
        waitUntil { self.controller.presentedViewController is UIAlertController }
        controller.dismiss(animated: false)
        document.password = Self.password
        waitUntil { !self.controller.noticeBar.isHidden }
        controller.noticeBar.tap(0)
        waitForPage(where: Self.shows(Self.secret))
        waitUntil { self.controller.isEditSessionReady }
        XCTAssertEqual(try filesWithTheSecret(), [])

        // its own password opens the checkpoint, and nothing else does
        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        XCTAssertThrowsError(try OpenedFile(reading: kept, password: "wrong").decode())
        XCTAssertNoThrow(try OpenedFile(reading: kept, password: Self.password).decode())
    }

    /// Files of the app that hold the secret in clear text.
    private func filesWithTheSecret() throws -> [String] {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let files = try XCTUnwrap(FileManager.default.enumerator(at: home, includingPropertiesForKeys: nil))
        let needles = [Data(Self.secret.utf8), try XCTUnwrap(Self.secret.data(using: .utf16LittleEndian))]

        return files.compactMap { $0 as? URL }.filter { file in
            guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return false }

            return needles.contains { data.range(of: $0) != nil }
        }.map(\.path)
    }

    // MARK: - the store

    func testAnUnfinishedCheckpointLeavesTheLastGoodOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Checkpoints(folder: folder)
        let first = try store.keep(checkpoint()) { try Data("one".utf8).write(to: $0) }

        XCTAssertThrowsError(
            try store.keep(first) {
                try Data("tw".utf8).write(to: $0)
                throw CocoaError(.fileWriteOutOfSpace)
            })

        XCTAssertEqual(store.all(), [first])
        let file = try XCTUnwrap(store.url(of: first))
        XCTAssertEqual(try Data(contentsOf: file), Data("one".utf8))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count, 2)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testOldCheckpointsGo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Checkpoints(folder: folder)
        let day: TimeInterval = 24 * 60 * 60
        var old = checkpoint()
        old.time = Date(timeIntervalSinceNow: -31 * day)
        var recent = checkpoint()
        recent.time = Date(timeIntervalSinceNow: -29 * day)
        _ = try store.keep(old) { try Data().write(to: $0) }
        recent = try store.keep(recent) { try Data().write(to: $0) }

        store.cleanUp()

        XCTAssertEqual(store.all().map(\.id), [recent.id])
    }

    func testASlowCheckpointWaitsLonger() {
        let now = Date()
        func due(first: TimeInterval, last: TimeInterval, end: TimeInterval, took: TimeInterval) -> TimeInterval {
            Autosave.due(
                firstChange: now + first, lastChange: now + last, lastEnd: now + end, duration: took
            ).timeIntervalSince(now)
        }
        Autosave.pause = 5

        XCTAssertEqual(due(first: 0, last: 0, end: -100, took: 0.1), 5, accuracy: 0.01)
        XCTAssertEqual(due(first: -28, last: 0, end: -100, took: 0.1), 2, accuracy: 0.01)
        XCTAssertEqual(due(first: 0, last: 0, end: 0, took: 4), 36, accuracy: 0.01)
    }

    private func checkpoint() -> Checkpoint {
        Checkpoint(name: "a.odt", path: "~/Documents/a.odt", kind: .text, time: Date())
    }

    // MARK: - helpers

    private static let showsTheMarker = shows(marker)

    private static func shows(_ text: String) -> String {
        "document.body !== null && document.body.textContent.indexOf('\(text)') >= 0"
    }

    private func documentsFolder() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    }

    private func fixture(_ name: String, _ pathExtension: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: pathExtension))
    }

    private func openForEditing(_ name: String, _ pathExtension: String, password: String? = nil) throws {
        url = try documentsFolder().appendingPathComponent("autosave." + pathExtension)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: try fixture(name, pathExtension), to: url)
        try open(password: password)
        controller.toggleEdit(controller.editButton)
        waitUntil { self.controller.isEditSessionReady }
    }

    private func open(password: String? = nil) throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: DocumentViewController.self))
        controller = try XCTUnwrap(
            storyboard.instantiateViewController(withIdentifier: "TextDocumentViewController")
                as? DocumentViewController)
        document = Document(fileURL: url)
        if let password { document.password = password }
        controller.document = document

        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: Self.patience)
        if url.lastPathComponent != "autosave.odt" || password != nil || document.openedFile != nil {
            waitUntil { self.controller.hasRenderedDocument }
        }
    }

    /// Lets go of the reader without a close, as a killed app does.
    private func stopTheApp() {
        let idle = expectation(description: "idle")
        controller.autosave?.whenIdle { idle.fulfill() }
        wait(for: [idle], timeout: Self.patience)
        controller.autosave?.end()
        controller.autosave = nil
        leave()
    }

    private func leave() {
        if let document, !document.documentState.contains(.closed) {
            let closed = expectation(description: "closed")
            document.close { _ in closed.fulfill() }
            wait(for: [closed], timeout: Self.patience)
        }
        window?.isHidden = true
        window = nil
        controller = nil
        document = nil
        // the closing document lets go on the next turns of the run loop
        pause(0.2)
    }

    private func typeText(_ text: String = marker) {
        waitForPage(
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
        waitUntil { self.controller.hasUnsavedEdits }
    }

    private func save() {
        let saved = expectation(description: "saved")
        controller.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
    }

    /// The text of a file, as odrcore reads it.
    private func text(of file: URL) throws -> String {
        let wrapper = CoreWrapper()
        try wrapper.translate(file.path, into: NSTemporaryDirectory(), with: nil, editable: false, scope: .document)

        return try String(contentsOf: try XCTUnwrap(wrapper.pageURLs.first), encoding: .utf8)
    }

    private func waitForACheckpoint(file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(file: file, line: line) { Checkpoints.shared.all().first?.file != nil }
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

    private func waitForPage(where condition: String, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(file: file, line: line) { self.evaluate(condition) as? Bool == true }
    }

    private func evaluate(_ script: String) -> Any? {
        let done = expectation(description: "evaluated")
        var result: Any?
        controller.webview.evaluateJavaScript(script) { value, _ in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: Self.patience)

        return result
    }
}
