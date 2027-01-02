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

    override func setUp() {
        Autosave.pause = 0.3
        Self.removeCheckpoints()
        UserDefaults.standard.removeObject(forKey: "reading_positions")
    }

    override func tearDown() {
        Autosave.pause = 5
        Autosave.limit = 30
        Autosave.retry = 30
        // what is still being written would land in the next test
        if let autosave = controller?.session.autosave {
            let idle = expectation(description: "idle")
            autosave.end()
            autosave.whenIdle { idle.fulfill() }
            wait(for: [idle], timeout: Self.patience)
            controller.session.autosave = nil
        }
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
        waitUntil { !self.controller.session.noticeBar.isHidden }
        XCTAssertEqual(
            controller.session.noticeBar.actions.map(\.title),
            ["changes_restore", "changes_discard"].map { NSLocalizedString($0, comment: "") })

        controller.session.noticeBar.tap(0)
        waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }
        waitForPage(where: Self.showsTheMarker)
        XCTAssertEqual(try Data(contentsOf: url), before, "the restore wrote the file")
        XCTAssertTrue(controller.bar.saveButton.isEnabled)

        save()
        waitUntil { Checkpoints.shared.all().isEmpty }
        XCTAssertFalse(controller.session.hasUnsavedEdits)
        XCTAssertTrue(try text(of: url).contains(Self.marker))
    }

    func testMoreChangesAfterARestoreAreKeptWithTheFirst() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        try open()
        waitUntil { !self.controller.session.noticeBar.isHidden }
        controller.session.noticeBar.tap(0)
        waitUntil { self.controller.session.isReady }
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
        waitUntil { !self.controller.session.noticeBar.isHidden }
        controller.session.noticeBar.tap(1)

        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
        XCTAssertTrue(controller.session.noticeBar.isHidden)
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

    /// The changes open as an unsaved document, and Save asks for a place of their own.
    func testAChangedOriginalIsNotOverwritten() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        let changed = try Data(contentsOf: fixture("test-long", "odt"))
        try changed.write(to: url)

        try open()
        waitUntil { !self.controller.session.noticeBar.isHidden }
        controller.session.noticeBar.tap(0)
        waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }
        waitForPage(where: Self.showsTheMarker)
        XCTAssertEqual(controller.session.noticeBar.text, Self.changedOriginal(url))

        let place = try saveToAnotherPlace()
        XCTAssertEqual(try Data(contentsOf: url), changed)
        XCTAssertTrue(try text(of: place).contains(Self.marker))
        XCTAssertEqual(document.fileURL.lastPathComponent, place.lastPathComponent)
        XCTAssertFalse(controller.session.hasUnsavedEdits)
        XCTAssertTrue(controller.session.noticeBar.isHidden)
        waitUntil { Checkpoints.shared.all().isEmpty }

        // it goes on there
        typeText("AndMore")
        waitForACheckpoint()
        XCTAssertEqual(Checkpoints.shared.all().first?.name, place.lastPathComponent)
        save()
        XCTAssertTrue(try text(of: place).contains("AndMore"))
        XCTAssertEqual(try Data(contentsOf: url), changed)
    }

    func testChangesOfAFileThatIsGoneOpenAndAskForAPlace() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        let kept = try XCTUnwrap(Checkpoints.shared.left().first)
        try FileManager.default.removeItem(at: url)

        try open(restoring: kept)
        waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }
        waitForPage(where: Self.showsTheMarker)
        XCTAssertTrue(controller.session.noticeBar.isHidden)

        let place = try saveToAnotherPlace()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(try text(of: place).contains(Self.marker))
        XCTAssertFalse(controller.session.hasUnsavedEdits)
        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    func testACancelledPlaceKeepsTheChangesUnsaved() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        _ = try writeAsAnotherApp()
        waitUntil { !self.controller.session.noticeBar.isHidden }

        var result: Bool?
        controller.session.saveContent { result = $0 }
        waitUntil { self.controller.presentedViewController is UIDocumentPickerViewController }
        let export = try XCTUnwrap(CopyExport.current)
        let picker = try XCTUnwrap(controller.presentedViewController as? UIDocumentPickerViewController)
        export.documentPickerWasCancelled(picker)

        XCTAssertEqual(result, false)
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        controller.dismiss(animated: false)
        waitForACheckpoint(with: Self.marker)
    }

    func testAnUnreadableCheckpointLeavesTheFile() throws {
        try openWithACheckpoint { $0.prefix(200) }
    }

    /// It opens as plain text, which is not what was kept.
    func testACheckpointOfAnotherKindLeavesTheFile() throws {
        try openWithACheckpoint { _ in Data("not a document".utf8) }
    }

    private func openWithACheckpoint(damaged damage: (Data) -> Data) throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        stopTheApp()
        let kept = try XCTUnwrap(Checkpoints.shared.left().first)
        let file = try XCTUnwrap(Checkpoints.shared.url(of: kept))
        try damage(Data(contentsOf: file)).write(to: file)

        try open(restoring: kept)
        waitUntil { self.controller.hasRenderedDocument && !self.controller.session.noticeBar.isHidden }

        XCTAssertEqual(controller.session.noticeBar.text, NSLocalizedString("checkpoint_gone", comment: ""))
        XCTAssertFalse(document.edit)
        XCTAssertFalse(controller.session.hasUnsavedEdits)
        XCTAssertNil(document.restored)
        XCTAssertNil(controller.presentedViewController)
    }

    func testARenamedFileKeepsItsChangesUnderTheNewName() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        let renamed = try documentsFolder().appendingPathComponent("autosave-renamed.odt")
        try? FileManager.default.removeItem(at: renamed)
        let old = try XCTUnwrap(url)
        let done = expectation(description: "renamed")
        DispatchQueue.global().async {
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(
                writingItemAt: old, options: .forMoving, writingItemAt: renamed, options: .forReplacing, error: nil
            ) { from, to in
                try? FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        url = renamed
        waitUntil { self.document.fileURL.lastPathComponent == renamed.lastPathComponent }

        typeText("AndMore")
        waitUntil { Checkpoints.shared.all().first?.name == renamed.lastPathComponent }
        stopTheApp()
        XCTAssertEqual(Checkpoints.shared.left(of: renamed).count, 1)
    }

    // MARK: - what a save must not lose

    /// The system puts the file in place last, and only then the changes are in it.
    func testASaveThatFailsAtItsEndKeepsTheChanges() throws {
        let folder = try documentsFolder().appendingPathComponent("autosave-locked", isDirectory: true)
        let lock = { (locked: Bool) in
            try FileManager.default.setAttributes(
                [.posixPermissions: locked ? 0o555 : 0o755], ofItemAtPath: folder.path)
        }
        try? lock(false)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? lock(false)
            leave()
            try? FileManager.default.removeItem(at: folder)
        }
        try openForEditing("test", "odt", in: folder)
        typeText()
        waitForACheckpoint()

        try lock(true)
        XCTAssertFalse(saves())
        pause(1)
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        XCTAssertNotNil(Checkpoints.shared.all().first?.file)

        try lock(false)
        save()
        XCTAssertFalse(controller.session.hasUnsavedEdits)
        waitUntil { Checkpoints.shared.all().isEmpty }
        XCTAssertTrue(try text(of: url).contains(Self.marker))
    }

    func testChangesComeBackAfterThePagesProcessDied() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()

        endPageProcess(of: controller.webview)
        waitForPage(where: Self.showsTheMarker)
        waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }

        typeText("AndMore")
        save()
        let text = try text(of: url)
        XCTAssertTrue(text.contains(Self.marker))
        XCTAssertTrue(text.contains("AndMore"))
        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    func testAnotherAppsChangeDuringAnEditKeepsBoth() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()

        let other = try writeAsAnotherApp()
        waitUntil { !self.controller.session.noticeBar.isHidden }
        XCTAssertEqual(controller.session.noticeBar.text, Self.changedOriginal(url))
        XCTAssertEqual(evaluate(Self.showsTheMarker) as? Bool, true)
        XCTAssertTrue(controller.session.hasUnsavedEdits)

        controller.session.saveContent(completion: nil)
        waitUntil { self.controller.presentedViewController is UIDocumentPickerViewController }
        XCTAssertEqual(try Data(contentsOf: url), other)
        XCTAssertNotNil(Checkpoints.shared.all().first?.file)
    }

    func testAnotherAppsChangeShowsInAnEditWithoutChanges() throws {
        try openForEditing("test", "odt")
        let before = evaluate("document.body.textContent.length") as? Int

        _ = try writeAsAnotherApp()
        waitForPage(where: "window.odr && document.body.textContent.length > \((before ?? 0) + 1000)")
        waitUntil { self.controller.session.isReady }
        XCTAssertTrue(document.edit)
        XCTAssertTrue(controller.session.noticeBar.isHidden)
    }

    /// The page goes on taking text while the save is written.
    func testTextTypedDuringASaveIsStillUnsaved() throws {
        try openForEditing("test", "odt")
        typeText()
        // types right after the save has read the changes
        _ = evaluate(
            """
            (function () {
                const read = odr.editing.getOperations;
                odr.editing.getOperations = function () {
                    odr.editing.getOperations = read;
                    const payload = read.call(odr.editing);
                    setTimeout(function () { \(Self.typing("DuringTheSave")) }, 0);
                    return payload;
                };
            })()
            """)
        save()

        waitForPage(where: Self.shows("DuringTheSave"))
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        waitForACheckpoint(with: "DuringTheSave")
        save()
        let text = try text(of: url)
        XCTAssertEqual(text.components(separatedBy: Self.marker).count, 2)
        XCTAssertEqual(text.components(separatedBy: "DuringTheSave").count, 2)
        XCTAssertFalse(controller.session.hasUnsavedEdits)
    }

    /// An undo takes back what came after the save, and not what the save wrote.
    func testAnUndoAfterTypingDuringASaveGoesBackToTheFile() throws {
        try openForEditing("test", "odt")
        typeText()
        _ = evaluate(
            """
            (function () {
                const read = odr.editing.getOperations;
                odr.editing.getOperations = function () {
                    odr.editing.getOperations = read;
                    const payload = read.call(odr.editing);
                    setTimeout(function () { \(Self.typing("DuringTheSave")) }, 0);
                    return payload;
                };
            })()
            """)
        save()
        waitForPage(where: Self.shows("DuringTheSave"))
        waitUntil { self.controller.session.hasUnsavedEdits }

        waitForPage(where: "odr.editing.undo(), JSON.parse(odr.editing.getOperations()).ops.length === 0")
        waitUntil { !self.controller.session.hasUnsavedEdits }
        XCTAssertFalse(evaluate("odr.editing.undo()") as? Bool ?? true)
        XCTAssertTrue(try text(of: url).contains(Self.marker))
    }

    /// The page is without its edits before the file has them, and a checkpoint stays until then.
    func testASaveThatFailsKeepsTheChangesUnsaved() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        let locked = FileManager.default.temporaryDirectory.appendingPathComponent("gone/\(UUID().uuidString).odt")

        let failed = expectation(description: "failed")
        document.writeCopy(to: locked) { success in
            XCTAssertFalse(success)
            failed.fulfill()
        }
        wait(for: [failed], timeout: Self.patience)
        waitForPage(where: "JSON.parse(odr.editing.getOperations()).ops.length === 0")
        pause(1)
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        XCTAssertFalse(Checkpoints.shared.all().isEmpty)

        save()
        XCTAssertTrue(try text(of: url).contains(Self.marker))
        XCTAssertFalse(controller.session.hasUnsavedEdits)
    }

    /// The same for the other kinds, and a pdf is not rendered again over the new change.
    func testEveryKindOfFileTakesAChangeDuringASave() throws {
        for (pathExtension, read, change, count) in [
            (
                "ods", "editing.getOperations", "odr.editing.insertSheet({ index: 1 })",
                "odr.editing.sheetNames().length"
            ),
            ("odp", "editing.getOperations", "odr.editing.insertSlide({ layout: 0, index: 1 })", "odr.getPageCount()"),
            ("pdf", "annotation.getAnnotations", "odr.annotation.insertPage(0)", "odr.getPageCount()"),
        ] {
            try openForEditing("test", pathExtension)
            let before = try XCTUnwrap(evaluate(count) as? Int, pathExtension)
            _ = evaluate(change)
            waitUntil { self.controller.session.hasUnsavedEdits }
            _ = evaluate(
                """
                (function () {
                    const read = odr.\(read);
                    odr.\(read) = function () {
                        odr.\(read) = read;
                        const payload = read.call(this);
                        setTimeout(function () { \(change) }, 0);
                        return payload;
                    };
                })()
                """)
            for wanted in [true, false] {
                let saved = expectation(description: "saved")
                controller.session.saveAndStay { success in
                    XCTAssertTrue(success)
                    saved.fulfill()
                }
                wait(for: [saved], timeout: Self.patience)
                pause(2)
                waitUntil { self.controller.session.isReady }
                XCTAssertEqual(controller.session.hasUnsavedEdits, wanted, pathExtension)
                XCTAssertEqual(evaluate(count) as? Int, before + 2, pathExtension)
            }
            leave()

            try open()
            waitForPage(where: "window.odr && \(count) === \(before + 2)")
            leave()
        }
    }

    func testPlainTextTypedDuringASaveIsStillUnsaved() throws {
        url = try documentsFolder().appendingPathComponent("autosave.txt")
        try Data("One line\n".utf8).write(to: url)
        try open()
        controller.toggleEdit(controller.editButton)
        waitUntil { self.controller.session.isReady }
        let type = { (text: String) in
            "document.querySelector('[contenteditable]').focus(); document.execCommand('insertText', false, '\(text)');"
        }
        waitForPage(where: "document.querySelector('[contenteditable]') !== null")
        _ = evaluate(type("First"))
        waitUntil { self.controller.session.hasUnsavedEdits }
        _ = evaluate(
            """
            (function () {
                const read = odr.editing.getOperations;
                odr.editing.getOperations = function () {
                    odr.editing.getOperations = read;
                    const payload = read.call(odr.editing);
                    setTimeout(function () { \(type("Second")) }, 0);
                    return payload;
                };
            })()
            """)
        save()
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("Second"))
        save()

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "First").count, 2)
        XCTAssertEqual(text.components(separatedBy: "Second").count, 2)
        XCTAssertFalse(controller.session.hasUnsavedEdits)
    }

    /// The page keeps the names its elements had before the save.
    func testAnEditBelowANewParagraphGoesToItsPlaceAfterASave() throws {
        try openForEditing("test-long", "odt")
        let input = { (index: Int, type: String, data: String) in
            """
            (function () {
                const p = Array.from(document.querySelectorAll('.odr-pagination-body x-p')).filter(p => p.textContent.length > 5)[\(index)];
                const run = p && p.querySelector('x-s');
                if (!run || !run.firstChild) { return false; }
                getSelection().collapse(run.firstChild, 2);
                run.dispatchEvent(new InputEvent('beforeinput', {
                    inputType: '\(type)', data: '\(data)', bubbles: true, cancelable: true }));
                return true;
            })()
            """
        }
        waitForPage(where: input(0, "insertParagraph", ""))
        waitUntil { self.controller.session.hasUnsavedEdits }
        save()
        let before = url.deletingPathExtension().appendingPathExtension("before.odt")
        try? FileManager.default.removeItem(at: before)
        try FileManager.default.copyItem(at: url, to: before)
        defer { try? FileManager.default.removeItem(at: before) }

        waitForPage(where: input(3, "insertText", "Below"))
        waitForACheckpoint()
        let paragraphs = try self.paragraphs(of: before)
        XCTAssertGreaterThan(paragraphs.count, 4)
        let kept = before.deletingPathExtension().appendingPathExtension("kept.odt")
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.copyItem(
            at: XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:))), to: kept)
        defer { try? FileManager.default.removeItem(at: kept) }
        save()

        for file in [kept, url!] {
            let now = try self.paragraphs(of: file)
            XCTAssertEqual(now.count, paragraphs.count)
            let changed = now.indices.filter { now[$0] != paragraphs[$0] }
            XCTAssertEqual(changed.count, 1)
            let index = try XCTUnwrap(changed.first)
            XCTAssertGreaterThan(index, 1)
            XCTAssertEqual(now[index].replacingOccurrences(of: "Below", with: ""), paragraphs[index])
        }
    }

    func testTwoSavesAtOnceSaveOnce() throws {
        try openForEditing("test", "odt")
        typeText()
        let saved = expectation(description: "saved")
        saved.expectedFulfillmentCount = 2
        for _ in 0..<2 {
            document.save(to: url, for: .forOverwriting) { success in
                XCTAssertTrue(success)
                saved.fulfill()
            }
        }
        wait(for: [saved], timeout: Self.patience)

        XCTAssertFalse(document.hasUnwrittenEdits)
        XCTAssertEqual(try text(of: url).components(separatedBy: Self.marker).count, 2)
        typeText("Later")
        save()
        XCTAssertEqual(try text(of: url).components(separatedBy: Self.marker).count, 2)
        XCTAssertTrue(try text(of: url).contains("Later"))
    }

    /// The reader asks after a save whether anything is left, also while the next save waits.
    func testNothingIsUnsavedAfterTheFirstOfTwoSaves() throws {
        try openForEditing("test", "odt")
        typeText()
        let document = try XCTUnwrap(document)
        let asked = expectation(description: "asked")
        let saved = expectation(description: "saved")
        document.save(to: url, for: .forOverwriting) { success in
            XCTAssertTrue(success)
            document.pageHoldsEdits { holds in
                XCTAssertFalse(holds)
                XCTAssertFalse(document.hasUnwrittenEdits)
                asked.fulfill()
            }
        }
        document.save(to: url, for: .forOverwriting) { _ in saved.fulfill() }
        wait(for: [asked, saved], timeout: Self.patience)
    }

    func testASaveAnswersBeforeTheNextOneStarts() throws {
        try openForEditing("test", "odt")
        typeText()
        var answers: [Bool] = []
        let answered = expectation(description: "answered")
        answered.expectedFulfillmentCount = 2
        for _ in 0..<2 {
            document.save(to: url, for: .forOverwriting) { success in
                answers.append(success)
                answered.fulfill()
            }
        }
        // the first has asked its page already, and the second finds none
        document.webview = nil
        wait(for: [answered], timeout: Self.patience)
        document.webview = controller.webview

        XCTAssertEqual(answers, [true, false])
    }

    /// Each copy empties the page's list, so two lists can be the same.
    func testChangesBetweenTwoCopiesAreKept() throws {
        try openForEditing("test", "odt")
        func copy() {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("autosave-copy.odt")
            let written = expectation(description: "written")
            document.writeCopy(to: copy) { success in
                XCTAssertTrue(success)
                written.fulfill()
            }
            wait(for: [written], timeout: Self.patience)
            try? FileManager.default.removeItem(at: copy)
        }
        typeText("First")
        copy()
        waitForACheckpoint(with: "First")
        // no checkpoint between the change and the copy
        Autosave.pause = 2
        typeText("Second")
        copy()
        waitForACheckpoint(with: "Second")
    }

    /// The place in the document is asked for after the changes.
    func testDiscardedChangesAreNotKeptLate() throws {
        try openForEditing("test", "odt")
        var answer: ((ReadingPosition?) -> Void)?
        controller.session.autosave?.position = { answer = $0 }
        typeText()
        waitUntil { answer != nil }
        let autosave = try XCTUnwrap(controller.session.autosave)

        controller.session.discardChanges()
        waitUntil { !self.document.edit }
        answer?(nil)
        let idle = expectation(description: "idle")
        autosave.whenIdle { idle.fulfill() }
        wait(for: [idle], timeout: Self.patience)

        XCTAssertTrue(Checkpoints.shared.all().isEmpty)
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
            waitUntil { self.controller.session.hasUnsavedEdits }
            waitForACheckpoint()
            stopTheApp()

            try open()
            waitUntil { !self.controller.session.noticeBar.isHidden }
            controller.session.noticeBar.tap(0)
            waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }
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
        waitUntil { self.controller.session.isReady }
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
        _ = evaluate("document.body.dispatchEvent(new Event('compositionstart', { bubbles: true }))")
        typeText()
        pause(2)
        XCTAssertTrue(Checkpoints.shared.all().isEmpty)

        _ = evaluate("document.body.dispatchEvent(new Event('compositionend', { bubbles: true }))")
        waitForACheckpoint()
    }

    /// A keyboard can leave the last word open.
    func testAnOpenCompositionHoldsACheckpointUpOnlySoLong() throws {
        Autosave.limit = 1
        try openForEditing("test", "odt")
        _ = evaluate("document.body.dispatchEvent(new Event('compositionstart', { bubbles: true }))")
        typeText()

        waitForACheckpoint(with: Self.marker)
    }

    func testAnUndoneChangeLeavesNothing() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()

        controller.undoTapped(controller.bar.undoButton)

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

        controller.session.discardChanges()

        waitUntil { Checkpoints.shared.all().isEmpty }
    }

    /// The last good state stays, and the reader hears once.
    func testChangesThatDoNotApplyAreSaidOnce() throws {
        try openForEditing("test", "odt")
        typeText()
        waitForACheckpoint()
        let good = try XCTUnwrap(Checkpoints.shared.all().first)

        controller.session.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText("Lost")
        waitUntil { !self.controller.session.noticeBar.isHidden }

        XCTAssertEqual(
            controller.session.noticeBar.actions.map(\.title), [NSLocalizedString("save_copy", comment: "")])
        XCTAssertEqual(Checkpoints.shared.all(), [good])
        XCTAssertNil(controller.presentedViewController)

        controller.session.noticeBar.hide()
        typeText("Again")
        pause(2)
        XCTAssertTrue(controller.session.noticeBar.isHidden)
    }

    /// odrcore takes the text and refuses what follows, which a save would drop too.
    func testACheckpointWithoutAllTheChangesSaysSo() throws {
        try openForEditing("test", "odt")
        let ask = try XCTUnwrap(controller.session.autosave?.ask)
        controller.session.autosave?.ask = { insisting, then in
            ask(insisting) { answer in
                guard case .changes(let payload) = answer,
                    var content = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any],
                    let operations = content["ops"] as? [[String: Any]]
                else { return then(answer) }

                content["ops"] =
                    operations + [["op": "insertText", "id": 99_999_999, "offset": 0, "text": "Refused"]]
                let data = try? JSONSerialization.data(withJSONObject: content)
                then(.changes(String(decoding: data ?? Data(), as: UTF8.self)))
            }
        }
        typeText()
        waitForACheckpoint(with: Self.marker)
        waitUntil { !self.controller.session.noticeBar.isHidden }
        XCTAssertEqual(
            controller.session.noticeBar.actions.map(\.title), [NSLocalizedString("save_copy", comment: "")])

        controller.session.autosave?.ask = ask
        typeText("Works")
        waitUntil { self.controller.session.noticeBar.isHidden }
    }

    func testAFailureIsTriedAgainWithoutANewChange() throws {
        Autosave.retry = 1
        try openForEditing("test", "odt")
        let ask = try XCTUnwrap(controller.session.autosave?.ask)
        controller.session.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText()
        waitUntil { !self.controller.session.noticeBar.isHidden }
        XCTAssertNil(Checkpoints.shared.all().first?.file)

        controller.session.autosave?.ask = ask
        waitForACheckpoint()

        let kept = try XCTUnwrap(Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)))
        XCTAssertTrue(try text(of: kept).contains(Self.marker))
    }

    func testAPageThatDoesNotAnswerIsSaid() throws {
        try openForEditing("test", "odt")
        let ask = controller.session.autosave?.ask
        controller.session.autosave?.ask = { _, then in then(.failed) }
        typeText()
        waitUntil { !self.controller.session.noticeBar.isHidden }

        // nothing to say any more once a checkpoint works
        Autosave.retry = 1
        controller.session.autosave?.ask = ask
        typeText("Works")
        waitForACheckpoint()
        waitUntil { self.controller.session.noticeBar.isHidden }
    }

    func testADocumentWithoutItsFirstStateSaysItIsNotKept() throws {
        try openForEditing("test", "odt")
        controller.session.autosave?.openedFile = { nil }
        typeText()
        waitUntil { !self.controller.session.noticeBar.isHidden }

        save()
        XCTAssertTrue(controller.session.noticeBar.isHidden)
    }

    func testEachRunOfFailuresIsSaidOnce() throws {
        try openForEditing("test", "odt")
        let ask = try XCTUnwrap(controller.session.autosave?.ask)
        controller.session.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText()
        waitUntil { !self.controller.session.noticeBar.isHidden }
        controller.session.noticeBar.hide()

        controller.session.autosave?.ask = ask
        typeText("Works")
        waitForACheckpoint()
        XCTAssertTrue(controller.session.noticeBar.isHidden)

        controller.session.autosave?.ask = { _, then in then(.changes("not a payload")) }
        typeText("Fails")
        waitUntil { !self.controller.session.noticeBar.isHidden }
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
        controller.session.autosave?.ask = { _, then in then(.changes(Self.secret)) }
        typeText(Self.secret)
        waitUntil { !self.controller.session.noticeBar.isHidden }

        XCTAssertEqual(try filesWithTheSecret(), [])

        stopTheApp()
        try open(password: nil)
        waitUntil { self.controller.presentedViewController is UIAlertController }
        controller.dismiss(animated: false)
        document.password = Self.password
        waitUntil { !self.controller.session.noticeBar.isHidden }
        controller.session.noticeBar.tap(0)
        waitForPage(where: Self.shows(Self.secret))
        waitUntil { self.controller.session.isReady }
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

    /// Another window, the notice in it, and the clean-up leave it to the document.
    func testACheckpointThatIsOpenIsNotRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Checkpoints(folder: folder)
        let kept = try store.keep(checkpoint()) { try Data().write(to: $0) }

        store.hold(kept.id)
        store.hold(kept.id)
        store.release(kept.id)
        store.discard(kept)
        store.cleanUp(now: Date(timeIntervalSinceNow: 2 * Checkpoints.lifetime))
        XCTAssertEqual(store.all(), [kept])
        XCTAssertTrue(store.left().isEmpty)

        store.release(kept.id)
        store.discard(kept)
        XCTAssertTrue(store.all().isEmpty)
    }

    /// The app was stopped in the first checkpoint of a document.
    func testFoldersWithoutACheckpointGo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Checkpoints(folder: folder)
        let own = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: own.appendingPathComponent("unfinished-a.odt"))

        store.cleanUp()
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path))
        store.cleanUp(now: Date(timeIntervalSinceNow: 2 * 24 * 60 * 60))
        XCTAssertFalse(FileManager.default.fileExists(atPath: own.path))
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

    /// The same with slides, which the page names by their place, in both formats and also after a
    /// restore.
    func testAnEditOfALaterSlideGoesToItsPlaceAfterASave() throws {
        let slides = try XCTUnwrap(NewDocumentSheet.kinds.last)
        for (type, pathExtension) in [(slides.openDocument, "odp"), (slides.office, "pptx")] {
            for restores in [false, true] {
                let new = try NewDocumentSheet.create(type, named: "autosave")
                defer { try? FileManager.default.removeItem(at: new.deletingLastPathComponent()) }
                XCTAssertEqual(new.pathExtension, pathExtension)
                try checkALaterSlide(of: new, restores: restores)
            }
        }
    }

    private func checkALaterSlide(of new: URL, restores: Bool) throws {
        let name = "\(new.pathExtension) \(restores)"
        url = try documentsFolder().appendingPathComponent(new.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: new, to: url)
        try openTheSlides()
        XCTAssertEqual(evaluate("odr.editing.insertSlide({ layout: 0, index: 1 })") as? Bool, true, name)
        typeInANewBox("First", onSlide: 0)
        typeInANewBox("Last", onSlide: 1)
        save()
        leave()

        try openTheSlides()
        XCTAssertEqual(slides(), ["First", "Last"], name)
        XCTAssertEqual(evaluate("odr.editing.insertSlide({ layout: 0, index: 1 })") as? Bool, true, name)
        waitUntil { self.controller.session.hasUnsavedEdits }
        save()
        XCTAssertFalse(controller.session.hasUnsavedEdits, name)

        typeBefore("Last", "Below")
        typeInANewBox("Box", onSlide: 2)
        waitForACheckpoint(with: "Box")
        if restores {
            stopTheApp()
            try open(restoring: XCTUnwrap(Checkpoints.shared.left().first))
            waitUntil { self.controller.session.isReady && self.controller.session.hasUnsavedEdits }
            XCTAssertEqual(slides(), ["First", "", "BelowLastBox"], name)
        }
        typeBefore("BelowLast", "Again")
        save()
        XCTAssertFalse(controller.session.hasUnsavedEdits, name)
        leave()

        try openTheSlides()
        XCTAssertEqual(slides(), ["First", "", "AgainBelowLastBox"], name)
        leave()
    }

    private func openTheSlides() throws {
        try open()
        controller.toggleEdit(controller.editButton)
        waitUntil { self.controller.session.isReady }
    }

    private func slides() -> [String] {
        evaluate(
            """
            Array.from(document.querySelectorAll('.odr-pages > [data-odr-page]')).map(e => e.textContent.trim())
            """) as? [String] ?? []
    }

    private func typeInANewBox(_ text: String, onSlide index: Int) {
        let typed = evaluate(
            """
            (function () {
                if (!odr.editing.insertTextBox({ page: \(index) })) { return false; }
                const node = getSelection().anchorNode;
                (node.nodeType === 1 ? node : node.parentElement).dispatchEvent(new InputEvent('beforeinput', {
                    inputType: 'insertText', data: '\(text)', bubbles: true, cancelable: true }));
                return true;
            })()
            """)
        XCTAssertEqual(typed as? Bool, true, text)
        waitForPage(where: Self.shows(text))
    }

    private func typeBefore(_ text: String, _ typed: String) {
        waitForPage(
            where: """
                (function () {
                    const run = Array.from(document.querySelectorAll('.odr-pages x-s')).find(e => e.textContent === '\(text)');
                    if (!run) { return false; }
                    getSelection().collapse(run.firstChild, 0);
                    run.dispatchEvent(new InputEvent('beforeinput', {
                        inputType: 'insertText', data: '\(typed)', bubbles: true, cancelable: true }));
                    return true;
                })()
                """)
        waitUntil { self.controller.session.hasUnsavedEdits }
    }

    private func openForEditing(
        _ name: String, _ pathExtension: String, password: String? = nil, in folder: URL? = nil
    ) throws {
        url = try (folder ?? documentsFolder()).appendingPathComponent("autosave." + pathExtension)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: try fixture(name, pathExtension), to: url)
        try open(password: password)
        controller.toggleEdit(controller.editButton)
        waitUntil { self.controller.session.isReady }
    }

    private func open(password: String? = nil, restoring kept: Checkpoint? = nil) throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: DocumentViewController.self))
        controller = try XCTUnwrap(
            storyboard.instantiateViewController(withIdentifier: "TextDocumentViewController")
                as? DocumentViewController)
        document = Document(fileURL: url)
        if let password { document.password = password }
        controller.document = document
        if let kept { controller.session.open(kept, in: document) }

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
        controller.session.autosave?.end()
        // the checkpoint is let go of only then
        controller.session.autosave?.whenIdle { idle.fulfill() }
        wait(for: [idle], timeout: Self.patience)
        controller.session.autosave = nil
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

    private func typeText(_ text: String = marker) {
        waitForPage(where: Self.typing(text))
        waitUntil { self.controller.session.hasUnsavedEdits }
    }

    private func save() {
        XCTAssertTrue(saves())
    }

    private func saves() -> Bool {
        let saved = expectation(description: "saved")
        var result = false
        controller.session.saveContent { success in
            result = success
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)

        return result
    }

    /// Saves, picks a place in the sheet that asks for one, and answers the file there.
    private func saveToAnotherPlace() throws -> URL {
        let saved = expectation(description: "saved")
        controller.session.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        waitUntil { self.controller.presentedViewController is UIDocumentPickerViewController }
        let export = try XCTUnwrap(CopyExport.current)
        let picker = try XCTUnwrap(controller.presentedViewController as? UIDocumentPickerViewController)
        // the picker puts the copy there itself
        let folder = FileManager.default.temporaryDirectory
        let copy = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first {
                $0.lastPathComponent.hasPrefix("copy-")
            }
        ).appendingPathComponent(url.lastPathComponent)
        let place = try documentsFolder().appendingPathComponent("autosave-place.odt")
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: copy, to: place)
        addTeardownBlock { try? FileManager.default.removeItem(at: place) }
        controller.dismiss(animated: false)
        export.documentPicker(picker, didPickDocumentsAt: [place])
        wait(for: [saved], timeout: Self.patience)

        return place
    }

    /// Replaces the file the way another app does, and answers what it holds now.
    private func writeAsAnotherApp() throws -> Data {
        let other = try Data(contentsOf: fixture("test-long", "odt"))
        let file = try XCTUnwrap(url)
        let written = expectation(description: "written")
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: nil) {
                try? other.write(to: $0)
            }
            written.fulfill()
        }
        wait(for: [written], timeout: Self.patience)

        return other
    }

    private static func changedOriginal(_ file: URL) -> String {
        String(format: NSLocalizedString("original_changed", comment: ""), file.lastPathComponent)
    }

    /// The paragraphs of a file, as odrcore reads it.
    private func paragraphs(of file: URL) throws -> [String] {
        try text(of: file).components(separatedBy: "<x-p").dropFirst().map {
            $0.components(separatedBy: "</x-p>")[0]
                .replacingOccurrences(of: "^[^>]*>|<[^>]*>", with: "", options: .regularExpression)
        }
    }

    /// The text of a file, as odrcore reads it.
    private func text(of file: URL) throws -> String {
        let wrapper = try CoreWrapper(opening: file.path, password: nil, editable: false, scope: .document)

        return try String(contentsOf: try XCTUnwrap(wrapper.translation.pageURLs.first), encoding: .utf8)
    }

    private func waitForACheckpoint(
        with text: String? = nil, file: StaticString = #filePath, line: UInt = #line
    ) {
        waitUntil(file: file, line: line) {
            guard let kept = Checkpoints.shared.all().first.flatMap(Checkpoints.shared.url(of:)) else { return false }
            guard let text else { return true }

            return (try? self.text(of: kept))?.contains(text) == true
        }
    }

    private func waitForPage(where condition: String, file: StaticString = #filePath, line: UInt = #line) {
        waitForPage(in: controller.webview, where: condition, file: file, line: line)
    }

    private func evaluate(_ script: String) -> Any? {
        evaluate(script, in: controller.webview)
    }
}
