import XCTest

@testable import OpenDocumentReader

/// Into an edit, through its saves, and out of it.
class EditSessionTests: TextReaderTestCase {

    func testSavingWritesTheEditToTheFile() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        typeIntoTheFirstRun()

        let saved = expectation(description: "saved")
        controller.session.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)

        XCTAssertTrue(try reopenedText().contains(Self.editedText))
    }

    /// The second save edits a paragraph that the first one created.
    func testSavingStaysInThePage() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        _ = evaluate("window.samePage = true")
        typeIntoTheFirstRun()
        input("insertParagraph")
        input("insertText", "First save ")
        saveAndStay()
        waitUntil { !self.controller.bar.saveButton.isEnabled }

        input("insertText", "Second save ")
        waitUntil { self.controller.bar.saveButton.isEnabled }
        saveAndStay()
        waitUntil { !self.controller.bar.saveButton.isEnabled }

        XCTAssertEqual(evaluate("window.samePage") as? Bool, true)
        let text = try reopenedText()
        XCTAssertEqual(text.components(separatedBy: "First save").count, 2)
        XCTAssertEqual(text.components(separatedBy: "Second save").count, 2)

        XCTAssertTrue(document.edit)
        XCTAssertTrue(controller.editButton.isSelected)
        XCTAssertTrue(barContains(controller.bar.saveButton))
        XCTAssertTrue(try reopenedText().contains(Self.editedText))
    }

    func testPlainTextSavesTwiceInThePage() throws {
        documentURL = documentURL.deletingLastPathComponent().appendingPathComponent("two-saves.txt")
        try "Alpha\r\nBeta\r\n".write(to: documentURL, atomically: true, encoding: .utf8)
        try present(documentURL)
        openDocument(where: "document.querySelector('.odr-text-body') !== null")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        _ = evaluate("window.samePage = true")

        for text in ["First save ", "Second save "] {
            _ = evaluate(
                """
                (function () {
                    var walker = document.createTreeWalker(document.querySelector('.odr-text-body'), NodeFilter.SHOW_TEXT);
                    while (walker.nextNode() && walker.currentNode.data.indexOf('Beta') < 0) {}
                    window.getSelection().collapse(walker.currentNode, 0);
                })()
                """)
            input("insertText", text)
            waitUntil { self.controller.bar.saveButton.isEnabled }
            saveAndStay()
            waitUntil { !self.controller.bar.saveButton.isEnabled }
        }

        XCTAssertEqual(evaluate("window.samePage") as? Bool, true)
        let saved = try String(contentsOf: documentURL, encoding: .utf8)
        XCTAssertTrue(saved.contains("First save "), saved)
        XCTAssertTrue(saved.contains("Second save "), saved)
        XCTAssertEqual(saved.components(separatedBy: "Beta").count, 2, saved)
    }

    /// The way back to reading without saving, and the only one besides leaving
    /// the document altogether.
    func testDiscardingChangesLeavesEditModeAndTheFileAlone() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        typeIntoTheFirstRun()

        controller.session.discardChanges()
        waitForPage(where: "document.querySelectorAll('x-s').length > 0")

        XCTAssertFalse(document.edit)
        XCTAssertEqual(controller.editButton.image, UIImage(systemName: "pencil"))
        XCTAssertFalse(try reopenedText().contains(Self.editedText))
    }

    @available(iOS 16.0, *)
    func testTheMenuAsksBeforeItDiscards() throws {
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        typeIntoTheFirstRun()
        waitUntil { self.controller.session.hasUnsavedEdits }

        let rows = controller.menuSections().compactMap { $0 as? UIMenu }.flatMap(\.children)
        let discard = rows.first { $0.title == NSLocalizedString("menu_discard_changes", comment: "") }
        try XCTUnwrap(discard as? UIAction).performWithSender(nil, target: nil)

        waitUntil { self.controller.presentedViewController is UIAlertController }
        XCTAssertTrue(document.edit)
        XCTAssertTrue(controller.session.hasUnsavedEdits)
        controller.dismiss(animated: false)
    }

    func testEditingEndsTheReading() throws {
        openDocument()
        waitUntil { self.controller.canReadAloud }
        controller.readAloud.start()

        controller.editDocument()

        XCTAssertTrue(controller.readAloud.bar.isHidden)
        XCTAssertFalse(controller.canReadAloud)
    }

    func testCoveringTheReaderKeepsTheDocumentAndEdits() throws {
        openDocument()
        controller.editDocument()
        waitForEditablePage()
        typeIntoTheFirstRun()

        let modal = UIViewController()
        modal.modalPresentationStyle = .fullScreen
        let presented = expectation(description: "modal presented")
        controller.present(modal, animated: false) { presented.fulfill() }
        wait(for: [presented], timeout: 10)

        XCTAssertTrue(controller.document === document)
        XCTAssertFalse(document.documentState.contains(.closed))

        let dismissed = expectation(description: "modal dismissed")
        modal.dismiss(animated: false) { dismissed.fulfill() }
        wait(for: [dismissed], timeout: 10)

        XCTAssertTrue(document.edit)
        XCTAssertTrue(controller.bar.saveButton.isEnabled)
        XCTAssertTrue((evaluate("document.body.textContent") as? String ?? "").contains(Self.editedText))
    }

    func testAnEditableDocumentOffersThePencil() throws {
        openDocument()

        XCTAssertTrue(barContains(controller.editButton))
        XCTAssertEqual(controller.editButton.image, UIImage(systemName: "pencil"))
    }

    /// Undo, redo and save join the bar only while editing, and each is
    /// enabled only once the page says so.
    func testTheBarTakesUndoRedoAndSaveWhileEditing() throws {
        openDocument()

        XCTAssertFalse(barContains(controller.bar.saveButton))
        XCTAssertFalse(barContains(controller.bar.undoButton))
        XCTAssertFalse(barContains(controller.bar.redoButton))

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()

        XCTAssertTrue(document.edit)
        XCTAssertTrue(barContains(controller.editButton))
        XCTAssertEqual(controller.editButton.image, UIImage(systemName: "pencil"))
        XCTAssertTrue(controller.editButton.isSelected)
        XCTAssertTrue(barContains(controller.bar.undoButton))
        XCTAssertTrue(barContains(controller.bar.redoButton))
        XCTAssertTrue(barContains(controller.bar.saveButton))
        XCTAssertFalse(controller.bar.saveButton.isEnabled)
        XCTAssertFalse(controller.bar.undoButton.isEnabled)

        typeIntoTheFirstRun()
        waitUntil { self.controller.bar.saveButton.isEnabled }
        waitUntil { self.controller.bar.undoButton.isEnabled }
    }

    /// The magnifier stands down while an edit is on.
    func testTheSearchButtonLeavesTheBarWhileEditing() throws {
        openDocument()
        waitUntil { self.barContains(self.controller.searchButton) }

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()

        XCTAssertFalse(barContains(controller.searchButton))

        controller.session.discardChanges()
        waitForPage(where: "document.querySelectorAll('x-s').length > 0")

        waitUntil { self.barContains(self.controller.searchButton) }
    }

    /// With nothing to lose the pen only turns the mode off, and the page stays.
    func testThePenLeavesAnUnchangedEditAtOnce() throws {
        openDocument()
        XCTAssertTrue(controller.webview.allowsBackForwardNavigationGestures)

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        XCTAssertFalse(controller.webview.allowsBackForwardNavigationGestures)

        controller.toggleEdit(controller.editButton)
        waitForPage(where: "document.querySelectorAll('[contenteditable=\"true\"]').length === 0")

        XCTAssertFalse(document.edit)
        XCTAssertTrue(controller.webview.allowsBackForwardNavigationGestures)
        XCTAssertFalse(controller.editButton.isSelected)
        XCTAssertFalse(barContains(controller.bar.saveButton))
        XCTAssertFalse(barContains(controller.bar.undoButton))
        XCTAssertNil(controller.editToolBar.layout)
    }

    func testTappingTheTextReachesTheEditableRun() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForPage(where: "document.querySelector('\(Self.shownRun)') !== null")

        let tapped =
            evaluate(
                """
                (function () {
                    var run = document.querySelector('\(Self.shownRun)');
                    // not getBoundingClientRect: the view applies a zoom to fit,
                    // which webkit leaves out of it but elementFromPoint expects
                    var box = odr.getViewportRect(run);
                    var hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);

                    return hit ? hit.tagName : 'none';
                })()
                """) as? String

        XCTAssertEqual(tapped, "X-S")
    }

    /// Programmatic focus is not what the user does, but it proves the run is
    /// editable and that only reaching it is the problem.
    func testAFocusedRunTakesTheEdit() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()

        typeIntoTheFirstRun()

        let text = evaluate("document.querySelector('x-s[data-odr-id]').textContent") as? String ?? ""
        XCTAssertTrue(text.contains(Self.editedText), text)
    }
}
