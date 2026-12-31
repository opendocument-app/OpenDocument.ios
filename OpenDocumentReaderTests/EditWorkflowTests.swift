import PDFKit
import WebKit
import XCTest

@testable import OpenDocumentReader

class EditWorkflowTests: XCTestCase {
    private var documentURL: URL!
    private var window: UIWindow!
    private var controller: DocumentViewController!
    private var document: Document!

    private static let editedText = "Edited by the test"

    /// How long to wait on the page or the file. The CI simulator stalls the
    /// app for up to three minutes at a time while its push service spins, so
    /// a shorter wait fails tests that would pass a moment later.
    private static let patience: TimeInterval = 240

    /// The text as the pages show it; the runs with an id are the hidden source.
    private static let shownRun = ".odr-pagination-body x-s"

    override func setUpWithError() throws {
        // every test opens its document at the top
        UserDefaults.standard.removeObject(forKey: "reading_positions")
        Self.forgetTheLook()
        documentURL = try copyFixture(ofType: "odt")
        try present(documentURL)
    }

    private static func forgetTheLook() {
        for key in ["pdf_page_by_page", "text_page_by_page", "text_scale"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        Self.forgetTheLook()
        // an open document loads again when the next test changes its file
        if !document.documentState.contains(.closed) {
            let closed = expectation(description: "closed")
            document.close { _ in closed.fulfill() }
            wait(for: [closed], timeout: Self.patience)
        }

        window?.isHidden = true
        window = nil
        controller = nil
        document = nil
    }

    /// Out of the read-only test bundle, and away from the temporary directory
    /// translating uses for its cache and output.
    private func copyFixture(named name: String = "test", ofType pathExtension: String) throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)

        let url = documentsURL.appendingPathComponent("edit-workflow." + pathExtension)
        try? FileManager.default.removeItem(at: url)

        let bundlePath = try XCTUnwrap(
            Bundle(for: Self.self).path(forResource: name, ofType: pathExtension))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: bundlePath), to: url)

        return url
    }

    /// On a key window, because the controller hands the web view to the
    /// document as it appears and the page has to be laid out to be tapped.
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

    // MARK: - the bar

    func testSearchPassesSpecialCharactersAsText() throws {
        openDocument()
        _ = evaluate("odr.search = query => { window.lastQuery = query; }")
        let query = "quote\" slash\\ newline\nreturn\rtab\t\u{2028}"

        controller.search.searchBar(controller.searchBar, textDidChange: query)

        waitForPage(where: "typeof window.lastQuery === 'string'")
        XCTAssertEqual(evaluate("window.lastQuery") as? String, query)
    }

    func testSearchShowsTheSelectedHitAndTheCount() throws {
        openDocument()
        controller.searchButton(controller.searchButton)
        controller.searchBar.text = "simple"

        controller.search.searchBar(controller.searchBar, textDidChange: "simple")
        waitUntil { self.controller.search.countLabel.text?.hasPrefix("1/") == true }
        let count = try XCTUnwrap(controller.search.countLabel.text?.dropFirst(2))
        XCTAssertGreaterThan(Int(count) ?? 0, 1)

        controller.search.searchBarResultsListButtonClicked(controller.searchBar)
        waitUntil { self.controller.search.countLabel.text == "2/\(count)" }
    }

    func testALongPdfLoadsItsLaterPagesLazily() throws {
        try openTheLongPdf()

        XCTAssertEqual(evaluate("document.querySelectorAll('[data-odr-chunk-src]').length > 0") as? Bool, true)
    }

    func testSearchFindsAPageThatHasNotLoaded() throws {
        try openTheLongPdf()
        controller.searchButton(controller.searchButton)
        controller.searchBar.text = "Last page"

        controller.search.searchBar(controller.searchBar, textDidChange: "Last page")

        waitUntil { self.controller.search.countLabel.text == "1/1" }
    }

    func testPrintingLoadsEveryPageFirst() throws {
        try openTheLongPdf()

        let loaded = expectation(description: "loaded")
        controller.page.preparePrint { loaded.fulfill() }
        wait(for: [loaded], timeout: Self.patience)

        XCTAssertEqual(evaluate("document.querySelectorAll('[data-odr-chunk-src]').length") as? Int, 0)
        let printed = try XCTUnwrap(PDFDocument(data: printedPdf()))
        XCTAssertTrue(printed.string?.contains("Last page") ?? false)
    }

    /// The print takes the text once, not the pages and their source.
    func testPrintingATextDocumentPrintsItsTextOnce() throws {
        openDocument(where: "document.querySelectorAll('\(Self.shownRun)').length > 0")
        let paragraphs = try XCTUnwrap(evaluate("odr.pagination.getState().totalBlocks") as? Int)

        let printed = try XCTUnwrap(PDFDocument(data: printedPdf()))

        // the sample says the same in every paragraph
        XCTAssertEqual(printed.findString("This is a simple", withOptions: []).count, paragraphs)
    }

    // MARK: - reading aloud

    func testReadingAloudGoesThroughTheDocumentAndEnds() throws {
        openDocument()
        waitUntil { self.controller.canReadAloud }

        controller.readAloud.start()
        waitForPage(where: "odr.readAloud.current() !== null")
        XCTAssertFalse(controller.readAloud.bar.isHidden)

        controller.readAloud.playButton.sendActions(for: .touchUpInside)
        XCTAssertFalse(controller.readAloud.isPlaying)
        XCTAssertEqual(controller.readAloud.status, .paused)

        // Done, the status, Previous, Play, Next
        let next = try XCTUnwrap(controller.readAloud.bar.arrangedSubviews[4] as? UIButton)
        waitUntil {
            guard self.controller.readAloud.status != .finished else { return true }
            next.sendActions(for: .touchUpInside)

            return false
        }
        // the strip stays, and says so
        XCTAssertFalse(controller.readAloud.bar.isHidden)
        XCTAssertFalse(controller.readAloud.isPlaying)

        let previous = try XCTUnwrap(controller.readAloud.bar.arrangedSubviews[2] as? UIButton)
        XCTAssertFalse(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.readAloud.playButton.sendActions(for: .touchUpInside)
        waitForPage(where: "odr.readAloud.current() !== null")
        XCTAssertTrue(previous.isEnabled)
        XCTAssertTrue(next.isEnabled)

        let done = try XCTUnwrap(controller.readAloud.bar.arrangedSubviews[0] as? UIButton)
        done.sendActions(for: .touchUpInside)
        XCTAssertTrue(controller.readAloud.bar.isHidden)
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

    func testSwitchingSheetsResumesEditing() throws {
        try openSheetForEditing()
        type("Kept", intoColumn: 0, row: 1)
        waitUntil { self.controller.bar.saveButton.isEnabled }

        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)
        waitForPage(where: "odr.getPage() === 1")

        // the edits of the first sheet stay in the page, so nothing is asked
        XCTAssertNil(controller.presentedViewController)
        XCTAssertEqual(document.page, 1)
        XCTAssertTrue(document.edit)
        XCTAssertEqual(controller.editToolBar.layout, .sheet)
        XCTAssertTrue(controller.bar.saveButton.isEnabled)

        save()
        XCTAssertTrue(try reopenedText().contains("Kept"))
    }

    /// The editor of a cell would stay over the other sheet.
    func testChangingTheSheetTakesACellThatIsStillOpen() throws {
        try openSheetForEditing()
        openTheEditor(column: 0, row: 1)
        waitForPage(where: "document.querySelector('.odr-sheet-editor') !== null")
        _ = evaluate("document.querySelector('.odr-sheet-editor').value = 'Still open'")

        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)
        waitForPage(where: "odr.getPage() === 1 && document.querySelector('.odr-sheet-editor') === null")

        save()
        XCTAssertTrue(try reopenedText().contains("Still open"))
    }

    /// A formula of another sheet that reads the edited one shows its new result after a save.
    func testAWorkbookThatReadsAcrossSheetsRendersAgainAfterASave() throws {
        try openSheetForEditing()
        _ = evaluate("window.isTheOldPage = true")
        _ = evaluate(
            "document.querySelector('[data-odr-sheet=\"1\"] td').setAttribute('data-odr-reads', '0,0,0,1,1')")
        type("Kept", intoColumn: 0, row: 1)
        waitUntil { self.controller.bar.saveButton.isEnabled }
        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)
        waitForPage(where: "odr.getPage() === 1")

        saveAndStay()
        waitForPage(where: "window.isTheOldPage === undefined && window.odr && odr.getPage && odr.getPage() === 1")
        waitForTools()
        XCTAssertEqual(document.page, 1)
        XCTAssertEqual(controller.pageTabBar.selectedIndex, 1)
    }

    /// A workbook too large for one page has a page per sheet, and leaving one asks.
    func testSwitchingSheetsWithEditsKeepsThePageUntilConfirmed() throws {
        try openSheetForEditing()
        let url = try XCTUnwrap(document.result)
        document.show(Translation(pageNames: document.pageNames, pageURLs: document.pageNames.map { _ in url }))
        _ = evaluate("odr.onEditChange({ dirty: true, canUndo: true, canRedo: false })")
        waitUntil { self.controller.bar.saveButton.isEnabled }
        let firstPage = document.result

        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)

        XCTAssertEqual(document.page, 0)
        XCTAssertEqual(document.result, firstPage)
        XCTAssertEqual(controller.pageTabBar.selectedIndex, 0)
        XCTAssertTrue(controller.bar.saveButton.isEnabled)
        let alert = try XCTUnwrap(controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.actions.count, 3)
        XCTAssertTrue(alert.actions.contains { $0.style == .cancel })
    }

    /// New, moved and deleted at the tabs, which follow the page; an undo too.
    func testTheSheetToolsAddMoveAndDeleteASheet() throws {
        try openSheetForEditing()
        let names = document.pageNames
        XCTAssertFalse(controller.sheetTools.isHidden)
        XCTAssertFalse(controller.sheetTools.offered.contains(.left))

        controller.sheetTools.onEdit?(.add)
        waitUntil { self.document.pageNames.count == names.count + 1 && self.document.page == 1 }
        XCTAssertEqual(controller.pageTabBar.selectedIndex, 1)
        let added = document.pageNames[1]
        XCTAssertFalse(names.contains(added))

        controller.sheetTools.onEdit?(.left)
        waitUntil { self.document.pageNames.first == added && self.document.page == 0 }
        save()

        controller.sheetTools.onEdit?(.delete)
        waitUntil { self.document.pageNames == names }
        controller.undoTapped(controller.bar.undoButton)
        waitUntil { self.document.pageNames.first == added }

        let saved = try CoreWrapper(opening: documentURL.path, password: nil, editable: false, scope: .document)
        XCTAssertEqual(saved.translation.pageNames, [added] + names)
    }

    /// The view of the whole workbook has that name too.
    func testASheetNamedDocumentHasItsTab() throws {
        documentURL = try copyFixture(named: "test-sheet-names", ofType: "ods")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")

        XCTAssertEqual(document.pageNames, ["A", "document", "B"])
        XCTAssertEqual(evaluate("odr.editing.sheetNames()") as? [String], document.pageNames)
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

        controller.discardChanges()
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

    /// A csv takes values but no cell style, so it gets only the row and
    /// column tools.
    func testACsvEditsWithTheRowAndColumnTools() throws {
        documentURL = try copyFixture(ofType: "csv")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")

        XCTAssertTrue(controller.document?.isEditable ?? false)
        // the pencil comes with the page's load, a moment after its first cells
        waitUntil { self.barContains(self.controller.editButton) }

        controller.toggleEdit(controller.editButton)
        waitForTools()

        XCTAssertEqual(controller.editToolBar.layout, .values)
        XCTAssertTrue(controller.editToolBar.shows(.rows))
        XCTAssertTrue(controller.editToolBar.shows(.columns))
        XCTAssertFalse(controller.editToolBar.shows(.bold))
    }

    // MARK: - the page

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

    // MARK: - the tools

    /// The strip: formatting for a text document, and gone again with the
    /// edit.
    func testATextDocumentShowsTheFormattingToolsWhileEditing() throws {
        openDocument()

        XCTAssertNil(controller.editToolBar.layout)

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()

        XCTAssertEqual(controller.editToolBar.layout, .text)
        XCTAssertTrue(controller.editToolBar.shows(.bold))
        XCTAssertTrue(controller.editToolBar.shows(.highlight))
        XCTAssertTrue(controller.editToolBar.shows(.textColor))
        XCTAssertTrue(controller.editToolBar.shows(EditToolBar.Group.text))
        XCTAssertFalse(controller.editToolBar.shows(.fill))

        controller.discardChanges()
        waitForPage(where: "document.querySelectorAll('x-s').length > 0")

        XCTAssertNil(controller.editToolBar.layout)
    }

    /// A cell takes a style, so a spreadsheet gets the strip with a fill in
    /// place of the highlight.
    func testASpreadsheetShowsTheCellTools() throws {
        try openSheetForEditing()

        XCTAssertEqual(controller.editToolBar.layout, .sheet)
        XCTAssertFalse(controller.editToolBar.isHidden)
        XCTAssertTrue(controller.editToolBar.shows(.bold))
        XCTAssertTrue(controller.editToolBar.shows(.fill))
        XCTAssertTrue(controller.editToolBar.shows(EditToolBar.Group.text))
        XCTAssertTrue(controller.editToolBar.shows(EditToolBar.Group.table))
        XCTAssertFalse(controller.editToolBar.shows(.highlight))
        XCTAssertTrue(barContains(controller.bar.undoButton))
        XCTAssertTrue(barContains(controller.bar.redoButton))
        XCTAssertTrue(barContains(controller.bar.saveButton))
    }

    /// A slide's text boxes are outlined while editing, and an empty one asks
    /// for text in the reader's language.
    func testASlideOutlinesItsTextBoxesAndPromptsInTheReadersLanguage() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()

        let prompt = NSLocalizedString("edit_frame_prompt", comment: "")
        XCTAssertNotEqual(prompt, "edit_frame_prompt")
        waitForPage(where: "document.querySelectorAll('.odr-text-frame').length > 0")
        let property = "getComputedStyle(document.body).getPropertyValue('--odr-frame-prompt').trim()"
        waitForPage(where: "\(property) !== ''")
        // the page holds the text as a quoted css string
        let shown = evaluate("JSON.parse(\(property))") as? String
        XCTAssertEqual(shown, prompt)
    }

    // MARK: - formulas

    /// A3 is the sum of A1 and A2, and computes again as they change.
    func testAFormulaCellComputesAsTheSheetChanges() throws {
        try openTheFormulaSheetForEditing()

        type("7", intoColumn: 0, row: 0)

        waitForPage(where: "odr.sheet.cellAt(0, 2).textContent.trim() === '10'")
    }

    func testATypedFormulaComputes() throws {
        try openTheFormulaSheetForEditing()

        type("=A1*10", intoColumn: 0, row: 1)

        waitForPage(where: "odr.sheet.cellAt(0, 1).textContent.trim() === '20'")
        waitForPage(where: "odr.sheet.cellAt(0, 2).textContent.trim() === '22'")
    }

    func testAFormulaCellOpensOnItsFormula() throws {
        try openTheFormulaSheetForEditing()

        openTheEditor(column: 0, row: 2)

        waitForPage(where: "document.querySelector('.odr-sheet-editor')?.value === '=SUM(A1:A2)'")
    }

    func testAWrongFormulaSaysWhy() throws {
        try openTheFormulaSheetForEditing()

        type("=SUM(", intoColumn: 0, row: 0)

        waitUntil { self.controller.presentedViewController is UIAlertController }
        XCTAssertEqual(
            (controller.presentedViewController as? UIAlertController)?.message,
            NSLocalizedString("edit_refused_formula_invalid", comment: ""))
    }

    /// The fill button paints the pinned cell, and the edit goes into the log.
    func testTheFillButtonPaintsTheCell() throws {
        try openSheetForEditing()

        _ = evaluate("odr.goToCell(0, 0)")
        controller.editToolBar.onTap?(.fill)

        waitForPage(where: "odr.sheet.cellAt(0, 0).style.backgroundColor !== ''")
        waitUntil { self.controller.bar.saveButton.isEnabled }
    }

    /// A row inserted above the pinned cell pushes the rows down, and the
    /// edit goes into the log.
    func testTheRowsToolInsertsARow() throws {
        try openSheetForEditing()

        let rows = evaluate("document.querySelectorAll('tr').length") as? Int ?? 0
        _ = evaluate("odr.goToCell(0, 0)")
        controller.editToolBar.onChoice?(.rows, .structure(.insertRowsAbove))

        waitForPage(where: "document.querySelectorAll('tr').length === \(rows + 1)")
        waitUntil { self.controller.bar.saveButton.isEnabled }
    }

    func testADrawingTakesATextBoxButNoTableOrComment() {
        for advanced in [true, false] {
            let tools = EditToolBar()
            tools.frame = CGRect(x: 0, y: 0, width: 390, height: 52)
            tools.advancedEditing = advanced
            tools.abilities = EditToolBar.Abilities(
                gestures: ["insertImage", "insertTextBox", "setTool"], formats: ["color", "highlight"])
            tools.layout = .drawing
            tools.open(.insert)

            XCTAssertTrue(tools.shows(EditToolBar.Tool.picture))
            XCTAssertTrue(tools.shows(EditToolBar.Tool.slides), "the text box")
            XCTAssertTrue(tools.shows(EditToolBar.Tool.draw))
            XCTAssertFalse(tools.shows(EditToolBar.Tool.table))
            XCTAssertFalse(tools.shows(EditToolBar.Tool.comment))
        }
    }

    func testAClosedGroupShowsThatItsPenIsOn() {
        let tools = EditToolBar()
        tools.frame = CGRect(x: 0, y: 0, width: 390, height: 52)
        tools.layout = .text
        tools.setPressed(.strikethrough, true)
        tools.setPressed(.draw, true)
        XCTAssertTrue(tools.isPressed(group: .insert))
        XCTAssertFalse(tools.isPressed(group: .text), "a style is no tool that stays on")

        tools.open(.insert)
        tools.open(nil)
        XCTAssertTrue(tools.isPressed(group: .insert))

        tools.setPressed(.draw, false)
        XCTAssertFalse(tools.isPressed(group: .insert))
    }

    func testTheFontButtonShowsNoNameOfWebKitsOwn() {
        let tools = EditToolBar()
        tools.setFont("-webkit-standard")
        XCTAssertNil(tools.font)

        tools.setFont("Arial")
        XCTAssertEqual(tools.font, "Arial")
    }

    func testTheSlideToolsStandInTheCommonOrder() {
        XCTAssertEqual(EditToolBar.SlideEdit.allCases, [.add, .textBox, .earlier, .later, .delete])
    }

    /// A presentation's slides are deleted down to the last, added and moved from the strip.
    func testTheSlideToolsDeleteAddAndMoveSlides() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        XCTAssertEqual(controller.editToolBar.layout, .presentation)

        let count = "document.querySelectorAll('.odr-pages > [data-odr-page]').length"
        let firstTitle = "document.querySelector('.odr-pages > [data-odr-page]').textContent"
        let first = evaluate(firstTitle) as? String
        _ = evaluate(
            "getSelection().collapse(document.querySelector('.odr-pages > [data-odr-page] x-p'), 0)")
        controller.editToolBar.onChoice?(.slides, .slide(.later))
        waitForPage(where: "\(firstTitle) !== \(String(reflecting: first ?? ""))")

        controller.editToolBar.onChoice?(.slides, .slide(.delete))
        waitForPage(where: "\(count) === 1")
        controller.editToolBar.onChoice?(.slides, .slide(.delete))
        waitForTheToast("edit_refused_last_slide")
        XCTAssertEqual(evaluate(count) as? Int, 1)
        controller.page.changeSlide(.add)
        waitForPage(where: "\(count) === 2")
        waitUntil { self.controller.bar.saveButton.isEnabled }
    }

    /// A style the caret sits in is shown pressed, the way the page reports it.
    func testTheSelectionStyleReachesTheButtons() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()

        _ = evaluate("odr.onSelectionChange({ bold: true, italic: false })")
        waitUntil { self.controller.editToolBar.isPressed(.bold) }

        XCTAssertFalse(controller.editToolBar.isPressed(.italic))
    }

    /// The reader's menu: the file, reading, then the look while reading. Discard joins during an
    /// edit, and the look leaves.
    func testTheMenuGroupsTheFileReadingAndTheLook() throws {
        openDocument()

        let titles = { (self.controller.menuSections() as? [UIMenu] ?? []).map { $0.children.map(\.title) } }
        let reading = titles()
        XCTAssertEqual(
            reading.first,
            [NSLocalizedString("menu_share", comment: ""), NSLocalizedString("menu_cloud_print", comment: "")])
        XCTAssertTrue(reading.joined().contains(NSLocalizedString("menu_fullscreen", comment: "")))
        XCTAssertTrue(reading.joined().contains(NSLocalizedString("menu_page_borders", comment: "")))
        XCTAssertFalse(reading.joined().contains(NSLocalizedString("menu_discard_changes", comment: "")))

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()

        let editing = titles().joined()
        XCTAssertTrue(editing.contains(NSLocalizedString("menu_discard_changes", comment: "")))
        XCTAssertFalse(editing.contains(NSLocalizedString("menu_page_borders", comment: "")))
    }

    /// Page borders off renders the open text document again, without the printed page around it.
    func testPageBordersOffRendersTheDocumentWithoutPages() throws {
        openDocument()
        defer { UserDefaults.standard.removeObject(forKey: "page_borders") }

        // the pages are laid out a moment after the first text
        waitForPage(where: "document.querySelectorAll('.odr-page-outer').length > 0")

        ReadingSettings.pageBorders = false
        waitForPage(
            where: "document.querySelectorAll('x-s').length > 0 && !document.querySelector('.odr-page-outer')")
    }

    /// A new render is blank until its pages are laid out, so the old page stays over it until then.
    func testRenderingAgainKeepsTheOldPageUntilTheNewOneIsLaidOut() throws {
        openDocument()
        defer { UserDefaults.standard.removeObject(forKey: "page_borders") }
        waitForPage(where: "document.querySelectorAll('.odr-page-outer').length > 0")
        XCTAssertFalse(controller.cover.isUp)

        ReadingSettings.pageBorders = false
        XCTAssertTrue(controller.cover.isUp)
        waitUntil { !self.controller.cover.isUp }
        XCTAssertEqual(evaluate("!document.querySelector('.odr-page-outer')") as? Bool, true)

        ReadingSettings.pageBorders = true
        XCTAssertTrue(controller.cover.isUp)
        waitUntil { !self.controller.cover.isUp }
        XCTAssertEqual(
            evaluate(
                "document.querySelectorAll('.odr-page-outer').length > 0"
                    + " && !document.querySelector('[data-odr-pagination=true]:not(.odr-pagination-shown)')")
                as? Bool, true)
    }

    /// The cover is there for the last render, however long the ones before it took.
    func testAnotherRenderKeepsTheCoverUpForLonger() throws {
        openDocument()
        waitUntil { !self.controller.cover.isUp }
        defer { RenderCover.limit = 10 }
        RenderCover.limit = 2

        // no render ends while the main thread sleeps
        document.reload()
        Thread.sleep(forTimeInterval: 1.5)
        document.reload()
        Thread.sleep(forTimeInterval: 1)
        RunLoop.main.run(until: Date() + 0.02)

        XCTAssertTrue(controller.cover.isUp)
        XCTAssertEqual(controller.cover.alpha, 1)
        waitUntil { !self.controller.cover.isUp }
    }

    /// Page borders on or off, the document comes back where the reader was, not at its top.
    func testTogglingPageBordersKeepsThePlace() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "odt")
        try present(documentURL)
        openDocument()
        defer { UserDefaults.standard.removeObject(forKey: "page_borders") }
        waitForPage(where: "document.querySelectorAll('.odr-page-outer').length > 3")
        waitUntil { !self.controller.cover.isUp }

        for borders in [false, true] {
            waitForTheHeightToSettle()
            scrollHalfway()
            waitForTheHeightToSettle()
            waitUntil { (self.place()?.text ?? 0) > 1000 }
            let left = try XCTUnwrap(place()?.text)

            ReadingSettings.pageBorders = borders
            waitUntil { !self.controller.cover.isUp }
            waitForTheHeightToSettle()

            // the line keeps its height on screen, so one under a page's margin has text above it now
            XCTAssertEqual(try XCTUnwrap(place()?.text), left, accuracy: 1000, "borders \(borders)")
            XCTAssertGreaterThan(controller.webview.scrollView.contentOffset.y, 500)
        }
    }

    /// The highlight's bar and the size follow the selection; the text colour's bar keeps the
    /// colour a tap applies.
    func testTheSelectionColorsAndSizeReachTheTools() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()

        XCTAssertNil(controller.editToolBar.fontSizeTitle)

        _ = evaluate("odr.onSelectionChange({ color: '#e53935', highlight: '#c5e1a5', size: '12pt' })")
        waitUntil { self.controller.editToolBar.isPressed(.highlight) }

        XCTAssertEqual(controller.editToolBar.color(of: .textColor).hexString, "#191c1e")
        XCTAssertEqual(controller.editToolBar.color(of: .highlight).hexString, "#c5e1a5")
        XCTAssertEqual(controller.editToolBar.fontSizeTitle, "12")
    }

    /// A colour from the palette colours the selection and becomes the one a tap applies.
    func testTheTextColorToolAppliesThePickedColor() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()

        controller.editToolBar.onChoice?(.textColor, .color("#1e88e5"))
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.color === 'rgb(30, 136, 229)'")
        XCTAssertEqual(controller.editToolBar.color(of: .textColor).hexString, "#1e88e5")

        // the text turns red elsewhere; the bar keeps blue, and a tap brings blue back
        selectTheFirstRun()
        _ = evaluate("odr.editing.format({ color: '#e53935' })")
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.color === 'rgb(229, 57, 53)'")
        _ = evaluate("odr.onSelectionChange({ color: '#e53935', bold: true })")
        waitUntil { self.controller.editToolBar.isPressed(.bold) }
        XCTAssertEqual(controller.editToolBar.color(of: .textColor).hexString, "#1e88e5")

        selectTheFirstRun()
        controller.editToolBar.onTap?(.textColor)
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.color === 'rgb(30, 136, 229)'")
    }

    /// A tap on the text colour opens the palette where the bar's colour would show no change.
    func testTheTextColorToolOpensThePaletteWhereItWouldShowNoChange() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()

        var opened: [EditToolBar.Tool] = []
        controller.editToolBar.onPalette = { tool, _ in opened.append(tool) }

        // nothing picked yet
        controller.editToolBar.onTap?(.textColor)
        XCTAssertEqual(opened, [.textColor])

        // the text has the picked colour
        controller.editToolBar.onChoice?(.textColor, .color("#1e88e5"))
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.color === 'rgb(30, 136, 229)'")
        waitUntil {
            // again, as the page's own report of the new colour can come after it
            _ = self.evaluate("odr.onSelectionChange({ color: '#1e88e5', bold: true })")
            return self.controller.editToolBar.isPressed(.bold)
        }
        controller.editToolBar.onTap?(.textColor)
        XCTAssertEqual(opened, [.textColor, .textColor])

        // other text takes it
        _ = evaluate("odr.onSelectionChange({ color: '#e53935' })")
        waitUntil { !self.controller.editToolBar.isPressed(.bold) }
        controller.editToolBar.onTap?(.textColor)
        XCTAssertEqual(opened.count, 2)

        // also where the picked colour is the one the bar starts with
        controller.editToolBar.onChoice?(.textColor, .color("#191c1e"))
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.color === 'rgb(25, 28, 30)'")
        waitUntil {
            _ = self.evaluate("odr.onSelectionChange({ color: '#e53935', bold: true })")
            return self.controller.editToolBar.isPressed(.bold)
        }
        controller.editToolBar.onTap?(.textColor)
        XCTAssertEqual(opened.count, 2)
    }

    /// The alignment tool shows the alignment the selection has.
    func testTheSelectionAlignmentReachesTheTool() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()

        _ = evaluate("odr.onSelectionChange({ align: 'center' })")
        waitUntil { self.controller.editToolBar.alignment == .center }

        _ = evaluate("odr.onSelectionChange({})")
        waitUntil { self.controller.editToolBar.alignment == nil }
    }

    /// A pick from the alignment menu aligns the paragraph of the selection.
    func testTheAlignmentToolAlignsTheParagraph() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()

        controller.editToolBar.onChoice?(.align, .align(.center))

        waitForPage(where: "document.querySelector('x-s[data-odr-id]').closest('x-p').style.textAlign === 'center'")
        waitUntil { self.controller.bar.saveButton.isEnabled }
    }

    /// The highlight button turns a highlight on in its colour, and off again.
    func testTheHighlightButtonTogglesTheHighlight() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()

        controller.editToolBar.onTap?(.highlight)
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.backgroundColor !== ''")

        _ = evaluate("odr.onSelectionChange({ highlight: '#fff59d' })")
        waitUntil { self.controller.editToolBar.isPressed(.highlight) }
        selectTheFirstRun()

        controller.editToolBar.onTap?(.highlight)
        waitForPage(where: "document.querySelector('x-s[data-odr-id]').style.backgroundColor === ''")
    }

    // MARK: - the gate

    /// Lite dims what only offers Pro and leaves the highlighter working. A group still opens,
    /// to show what Pro holds. Driven on the strip itself, since the test bundle is Pro's.
    func testALockedStripKeepsTheHighlighterAndDimsTheRest() throws {
        let tools = EditToolBar()
        tools.advancedEditing = false

        tools.layout = .text

        XCTAssertTrue(tools.showsProBadge)
        XCTAssertTrue(tools.isDimmed(.bold))
        XCTAssertFalse(tools.isDimmed(.highlight))

        tools.open(.text)
        XCTAssertEqual(tools.group, .text)
        XCTAssertTrue(tools.isDimmed(.fontSize))
        XCTAssertTrue(tools.isDimmed(.align))

        tools.layout = .sheet

        XCTAssertNil(tools.group)
        XCTAssertTrue(tools.isDimmed(.bold))
        XCTAssertFalse(tools.isDimmed(.fill))
        tools.open(.table)
        XCTAssertTrue(tools.isDimmed(.rows))
        XCTAssertTrue(tools.isDimmed(.columns))

        tools.layout = .pdf

        XCTAssertTrue(tools.showsProBadge)
        XCTAssertTrue(tools.isDimmed(.markDraw))
        XCTAssertTrue(tools.isDimmed(.markErase))
        XCTAssertFalse(tools.isDimmed(.markHighlight))
        tools.open(.lines)
        XCTAssertTrue(tools.isDimmed(.markUnderline))
    }

    /// The phone's strip: two colours, bold, italic, underline, and a button per group. A group
    /// swaps the strip for its tools and ‹ swaps back.
    func testAPhoneStripPutsTheRestBehindGroups() throws {
        let tools = EditToolBar()
        tools.layout = .text

        for tool in [EditToolBar.Tool.highlight, .textColor, .bold, .italic, .underline] {
            XCTAssertTrue(tools.shows(tool), "\(tool) is a quick tool")
        }
        XCTAssertTrue(tools.shows(EditToolBar.Group.text))
        XCTAssertFalse(tools.shows(EditToolBar.Group.table))
        XCTAssertFalse(tools.shows(.strikethrough))
        XCTAssertFalse(tools.shows(.align))

        tools.open(.text)
        XCTAssertTrue(tools.shows(.strikethrough))
        XCTAssertTrue(tools.shows(.fontSize))
        XCTAssertEqual(tools.alignmentCount, 4)
        XCTAssertFalse(tools.shows(.bold))

        tools.open(nil)
        XCTAssertTrue(tools.shows(.bold))

        tools.layout = .sheet
        XCTAssertTrue(tools.shows(EditToolBar.Group.table))
        tools.open(.text)
        // a cell cannot be justified
        XCTAssertEqual(tools.alignmentCount, 3)
        tools.open(.table)
        XCTAssertTrue(tools.shows(.rows))
        XCTAssertTrue(tools.shows(.columns))

        tools.layout = .values
        XCTAssertTrue(tools.shows(.rows))
        XCTAssertFalse(tools.shows(EditToolBar.Group.table))
    }

    /// Where it fits, every group opens out in one row.
    func testAWideStripShowsEveryToolInOneRow() throws {
        let tools = EditToolBar(frame: CGRect(x: 0, y: 0, width: 1194, height: EditToolBar.height))
        tools.layout = .sheet
        tools.layoutIfNeeded()

        XCTAssertTrue(tools.isWide)
        XCTAssertFalse(tools.shows(EditToolBar.Group.text))
        XCTAssertTrue(tools.shows(.strikethrough))
        XCTAssertEqual(tools.alignmentCount, 3)
        XCTAssertTrue(tools.shows(.rows))

        tools.frame.size.width = 390
        tools.layoutIfNeeded()

        XCTAssertFalse(tools.isWide)
        XCTAssertTrue(tools.shows(EditToolBar.Group.text))
    }

    /// The groups fold one at a time, the least used first, and unfold in the same order.
    func testGroupsFoldOneAtATime() throws {
        let tools = EditToolBar(frame: CGRect(x: 0, y: 0, width: 2000, height: EditToolBar.height))
        tools.layout = .text
        tools.isInTable = true

        var seen: [[EditToolBar.Group]] = []
        for width in stride(from: 2000, through: 380, by: -10) {
            tools.frame.size.width = CGFloat(width)
            tools.layoutIfNeeded()
            if seen.last != tools.folded { seen.append(tools.folded) }
        }

        XCTAssertEqual(seen, (0...4).map { Array([.insert, .lists, .table, .text].prefix($0)) })
        XCTAssertFalse(tools.isWide)
    }

    /// The table's tools come and go with the caret, and what the page refuses is not there.
    func testTheStripHoldsWhatThePageTakes() throws {
        let tools = EditToolBar()
        tools.layout = .text
        XCTAssertFalse(tools.shows(EditToolBar.Group.table))
        tools.isInTable = true
        XCTAssertTrue(tools.shows(EditToolBar.Group.table))

        tools.abilities = EditToolBar.Abilities(gestures: ["insertImage", "shiftIndent"], formats: ["size", "list"])
        tools.open(.insert)
        XCTAssertTrue(tools.shows(.picture))
        XCTAssertFalse(tools.shows(EditToolBar.Tool.draw))
        XCTAssertFalse(tools.shows(.comment))
        tools.open(.text)
        XCTAssertTrue(tools.shows(.fontSize))
        XCTAssertFalse(tools.shows(.font))
    }

    /// Only the tools that carry a colour open the palette.
    func testOnlyTheToolsThatCarryAColourOpenThePalette() throws {
        let tools = EditToolBar()
        tools.layout = .text

        XCTAssertFalse(tools.opensPalette(.bold))
        XCTAssertFalse(tools.opensPalette(.underline))
        XCTAssertTrue(tools.opensPalette(.highlight))
        XCTAssertTrue(tools.opensPalette(.textColor))

        tools.layout = .sheet
        XCTAssertTrue(tools.opensPalette(.fill))

        tools.layout = .pdf
        XCTAssertTrue(tools.opensPalette(.markHighlight))
        XCTAssertTrue(tools.opensPalette(.markDraw))
        XCTAssertFalse(tools.opensPalette(.markErase))
        tools.open(.lines)
        for mark in [EditToolBar.Tool.markUnderline, .markStrikeOut, .markSquiggly] {
            XCTAssertTrue(tools.opensPalette(mark), "\(mark) carries a colour")
        }
    }

    /// The palette lists forty named colours, and remembers the ones picked, newest first.
    func testThePaletteNamesItsColorsAndRemembersThePicks() throws {
        XCTAssertEqual(ColorPalette.palette.count, 40)
        XCTAssertEqual(Set(ColorPalette.palette.map(\.hex)).count, 40)
        XCTAssertFalse(ColorPalette.palette.contains { $0.name.isEmpty || $0.name.contains("%") })

        let saved = ColorPalette.recent()
        defer { UserDefaults.standard.set(saved, forKey: "edit_recent_colors") }
        UserDefaults.standard.removeObject(forKey: "edit_recent_colors")

        ColorPalette.remember("#E53935")
        ColorPalette.remember("#1e88e5")
        ColorPalette.remember("#e53935")
        XCTAssertEqual(ColorPalette.recent(), ["#e53935", "#1e88e5"])
    }

    /// Pro dims nothing and wears no badge.
    func testAnUnlockedStripShowsNoBadge() throws {
        let tools = EditToolBar()
        tools.layout = .text

        XCTAssertFalse(tools.showsProBadge)
        XCTAssertFalse(tools.isDimmed(.bold))
    }

    /// After the trial a locked strip carries the dot on each Pro tool, besides the dimming.
    func testALockedStripDotsTheProTools() throws {
        let tools = EditToolBar()
        tools.advancedEditing = false
        tools.layout = .text

        XCTAssertEqual(tools.proBadgeText, NSLocalizedString("tool_pro_badge", comment: ""))
        XCTAssertTrue(tools.hasProDot(.bold))
        XCTAssertFalse(tools.hasProDot(.highlight))
        tools.open(.text)
        XCTAssertTrue(tools.hasProDot(.align))
    }

    /// During the Pro trial every tool works, the Pro ones carry the dot, and the capsule counts the
    /// days. The order stays as it is locked.
    func testATrialStripMarksTheProToolsAndCountsTheDays() throws {
        let tools = EditToolBar()
        tools.trialDays = 5
        tools.layout = .text

        XCTAssertEqual(tools.proBadgeText, Trial.badge(days: 5))
        XCTAssertTrue(tools.hasProDot(.bold))
        XCTAssertFalse(tools.isDimmed(.bold))
        XCTAssertFalse(tools.hasProDot(.highlight))
        tools.open(.text)
        XCTAssertTrue(tools.hasProDot(.fontSize))
        XCTAssertFalse(tools.isDimmed(.fontSize))

        tools.trialDays = 1
        XCTAssertEqual(tools.proBadgeText, Trial.badge(days: 1))
        XCTAssertNotEqual(Trial.badge(days: 1), Trial.badge(days: 2))

        tools.layout = .pdf
        XCTAssertTrue(tools.hasProDot(.markDraw))
        XCTAssertFalse(tools.hasProDot(.markHighlight))
    }

    /// With the pass, or in Pro, the strip has no capsule and no dots.
    func testAnUnlockedStripHasNoDots() throws {
        let tools = EditToolBar()
        tools.layout = .text

        XCTAssertNil(tools.proBadgeText)
        XCTAssertFalse(tools.hasProDot(.bold))
    }

    // MARK: - a pdf

    /// The pencil is the same on a pdf; the label separates them.
    func testAPdfOffersMarksAndSavesThem() throws {
        documentURL = try copyFixture(ofType: "pdf")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")

        XCTAssertTrue(document.isAnnotatable)
        XCTAssertTrue(barContains(controller.editButton))
        XCTAssertEqual(controller.editButton.image, UIImage(systemName: "pencil"))
        XCTAssertEqual(
            controller.editButton.accessibilityLabel, NSLocalizedString("mark_pdf", comment: ""))

        let sizeBefore = try fileSize()

        controller.toggleEdit(controller.editButton)
        waitForPage(where: "document.querySelectorAll('[data-odr-space]').length > 0")
        waitForTools()

        XCTAssertEqual(controller.editToolBar.layout, .pdf)
        XCTAssertTrue(controller.editToolBar.shows(.markHighlight))
        XCTAssertTrue(barContains(controller.bar.undoButton))
        XCTAssertTrue(barContains(controller.bar.redoButton))

        // each marker has a colour of its own
        XCTAssertEqual(controller.editToolBar.color(of: .markHighlight).hexString, "#ffe633")
        XCTAssertEqual(controller.editToolBar.color(of: .markDraw).hexString, "#1e88e5")

        let marks =
            evaluate(
                """
                (function () {
                    var page = document.querySelector('[data-odr-space]');
                    var range = document.createRange();
                    range.selectNodeContents(page);
                    var selection = window.getSelection();
                    selection.removeAllRanges();
                    selection.addRange(range);
                    odr.annotation.setTool('highlight');
                    odr.annotation.mark();
                    odr.annotation.setTool(null);
                    return odr.annotation.list().length;
                })()
                """) as? Int ?? 0
        XCTAssertGreaterThan(marks, 0)

        waitUntil { self.controller.bar.undoButton.isEnabled }
        controller.undoTapped(controller.bar.undoButton)
        waitUntil { self.controller.bar.redoButton.isEnabled }
        controller.redoTapped(controller.bar.redoButton)
        waitForPage(where: "odr.annotation.list().length === \(marks)")

        let saved = expectation(description: "saved")
        controller.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)

        // an incremental update: the marks are written after the file as it was
        XCTAssertGreaterThan(try fileSize(), sizeBefore)
        XCTAssertNoThrow(try reopenedText())
    }

    // MARK: - lists, inserts and tables

    /// Opens the fixture for editing with the caret in its first paragraph.
    private func editWithTheCaretInTheText() {
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()
        _ = evaluate("getSelection().collapseToStart()")
    }

    private func save() {
        let saved = expectation(description: "saved")
        controller.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
    }

    func testTheListToolsMakeAListAndMoveItsLevel() throws {
        editWithTheCaretInTheText()
        XCTAssertNil(controller.editToolBar.listLevel)

        controller.editToolBar.onTap?(.bullets)
        waitUntil { self.controller.editToolBar.listLevel == 0 }
        // typed on, the text stays in the item
        input("insertText", "A")
        input("insertText", "B")
        waitForPage(where: "document.querySelector('.odr-list:not([hidden] *)').textContent.indexOf('AB') > 0")
        input("insertParagraph")
        waitForPage(where: "odr.editing.getOperations().indexOf('splitParagraph') > 0")
        controller.editToolBar.onTap?(.indent)
        waitUntil { self.controller.editToolBar.listLevel == 1 }
        controller.editToolBar.onTap?(.outdent)
        waitUntil { self.controller.editToolBar.listLevel == 0 }

        save()
        XCTAssertTrue(try reopenedText().contains("odr-list-marker"))
    }

    func testTheFontAndTheNumberingStyleReachTheFile() throws {
        editWithTheCaretInTheText()

        controller.editToolBar.onChoice?(.listStyle, .listStyle(EditToolBar.ListStyle.numbers[4]))
        waitUntil { self.controller.editToolBar.listStyle?.format == "roman_lower" }
        // the first item of a list starts the count, the one after it counts on
        XCTAssertEqual(controller.editToolBar.restartsNumbering, true)
        input("insertParagraph")
        waitUntil { self.controller.editToolBar.restartsNumbering == false }
        controller.editToolBar.onTap?(.restart)
        waitUntil { self.controller.editToolBar.restartsNumbering == true }

        _ = evaluate("getSelection().selectAllChildren(getSelection().anchorNode.parentElement.closest('x-p'))")
        controller.editToolBar.onChoice?(.font, .font("Georgia"))
        waitUntil { self.controller.editToolBar.font == "Georgia" }

        save()
        XCTAssertTrue(try reopenedText().contains("Georgia"))
    }

    /// Outside a list the indents move the paragraph.
    func testTheIndentsMoveAPlainParagraph() throws {
        editWithTheCaretInTheText()

        controller.editToolBar.onTap?(.indent)
        waitForPage(
            where:
                "odr.editing.getOperations().indexOf('margin') > 0 || odr.editing.getOperations().indexOf('indent') > 0"
        )
        XCTAssertNil(controller.editToolBar.listLevel)
        controller.undoTapped(controller.bar.undoButton)
        waitUntil { !self.controller.bar.saveButton.isEnabled }
    }

    /// A line drawn on the text goes into the file, and the eraser takes it whole.
    func testThePenDrawsOnATextAndTheEraserTakesTheLine() throws {
        editWithTheCaretInTheText()

        controller.editToolBar.onTap?(.draw)
        waitUntil {
            self.controller.editToolBar.group == .insert || self.evaluate("odr.editing.getTool()") as? String == "pen"
        }
        drag(from: 0.3, to: 0.6)
        waitForPage(where: "odr.editing.getOperations().indexOf('insertStroke') > 0")

        controller.editToolBar.onTap?(.erase)
        waitForPage(where: "odr.editing.getTool() === 'eraser'")
        controller.editToolBar.onTap?(.erase)
        waitForPage(where: "odr.editing.getTool() === null")
        save()
        XCTAssertEqual(try reopenedText().contains("<path"), true)
    }

    /// A pointer pulled across the first page, from and to a share of its width.
    private func drag(from start: Double, to end: Double) {
        _ = evaluate(
            """
            (function () {
                var page = document.querySelector('.odr-page') || document.querySelector('.odr-document');
                var box = page.getBoundingClientRect(), y = box.top + Math.min(box.height, 400) / 2;
                [['pointerdown', \(start)], ['pointermove', \((start + end) / 2)], ['pointermove', \(end)],
                 ['pointerup', \(end)]].forEach(function (step) {
                    var x = box.left + box.width * step[1];
                    var target = document.elementFromPoint(x, y) || page;
                    target.dispatchEvent(new PointerEvent(step[0], {
                        bubbles: true, cancelable: true, composed: true, pointerId: 1, pointerType: 'pen',
                        isPrimary: true, button: 0, buttons: step[0] === 'pointerup' ? 0 : 1, clientX: x, clientY: y,
                    }));
                });
            })()
            """)
    }

    func testTheTextTableToolsMakeATableAndAddARow() throws {
        editWithTheCaretInTheText()
        let rows = "document.querySelectorAll('tr:not([hidden] *)').length"

        controller.editToolBar.onChoice?(.table, .table(.add))
        waitForPage(where: "\(rows) === 3")
        waitUntil { self.controller.editToolBar.shows(EditToolBar.Group.table) }
        controller.editToolBar.onChoice?(.rows, .structure(.insertRowsBelow))
        waitForPage(where: "\(rows) === 4")
        controller.editToolBar.onChoice?(.columns, .structure(.deleteColumns))
        waitForPage(where: "document.querySelectorAll('td:not([hidden] *)').length === 8")

        save()
        XCTAssertEqual(try reopenedText().components(separatedBy: "<td").count, 9)

        controller.editToolBar.onChoice?(.table, .table(.delete))
        waitForPage(where: "\(rows) === 0")
    }

    /// The page says nothing where both sides look the same.
    func testTheTableToolsFollowTheCaret() throws {
        editWithTheCaretInTheText()
        controller.editToolBar.onChoice?(.table, .table(.add))
        waitUntil { self.controller.editToolBar.shows(EditToolBar.Group.table) }

        let cells = "document.querySelectorAll('.odr-pagination-body td')"
        XCTAssertGreaterThan(evaluate("\(cells).length") as? Int ?? 0, 0)
        _ = evaluate(
            "getSelection().collapse(Array.from(document.querySelectorAll('.odr-pagination-body x-p')).filter(function (p) { return !p.closest('table'); })[0], 0)"
        )
        waitUntil { !self.controller.editToolBar.shows(EditToolBar.Group.table) }

        _ = evaluate("getSelection().collapse(\(cells)[0].querySelector('x-p'), 0)")
        waitUntil { self.controller.editToolBar.shows(EditToolBar.Group.table) }

        // the edit starts with the caret in the table
        controller.editToolBar.isInTable = false
        controller.document?.endEdit(renderingAgain: false)
        waitUntil { !self.document.edit }
        _ = evaluate("getSelection().collapse(\(cells)[1].querySelector('x-p'), 0)")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.editToolBar.shows(EditToolBar.Group.table) }
    }

    /// The page puts its tool down when an edit ends, and the strip shows it.
    func testAPenIsNotShownArmedInTheNextEdit() throws {
        editWithTheCaretInTheText()
        controller.editToolBar.open(.insert)
        controller.editToolBar.onTap?(.draw)
        waitUntil { self.controller.editToolBar.isPressed(.draw) }

        controller.leaveEdit()
        waitUntil { !self.document.edit }

        controller.toggleEdit(controller.editButton)
        waitForTools()
        controller.editToolBar.open(.insert)
        XCTAssertFalse(controller.editToolBar.isPressed(.draw))
    }

    /// Rendering again after the save drops the tool in the page.
    func testAMarkerIsNotShownArmedAfterTheSaveOfAPdf() throws {
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        controller.editToolBar.onTap?(.markDraw)
        waitUntil { self.controller.editToolBar.isPressed(.markDraw) }
        _ = evaluate("odr.annotation.rotatePage(0)")
        waitUntil { self.controller.bar.saveButton.isEnabled }

        saveAndStay()
        waitUntil { self.controller.isEditSessionReady && !self.controller.bar.saveButton.isEnabled }
        XCTAssertNil(evaluate("odr.annotation.getTool()") as? String)
        XCTAssertFalse(controller.editToolBar.isPressed(.markDraw))
    }

    func testAPictureAndACommentGoIntoTheText() throws {
        editWithTheCaretInTheText()
        let picture = try XCTUnwrap(InsertedPicture(data: Self.picture(width: 300, height: 100).pngData() ?? Data()))

        defer { UserDefaults.standard.removeObject(forKey: "comment_author") }
        // a comment on a selection leaves the selected text alone
        let run = "document.querySelectorAll('\(Self.shownRun)')[2]"
        let word = try XCTUnwrap(evaluate("\(run).textContent.slice(0, 5)") as? String)
        _ = evaluate("getSelection().setBaseAndExtent(\(run).firstChild, 0, \(run).firstChild, 5)")
        controller.tools.insertComment("Please check\nthis", author: "Ada")
        waitForPage(where: "document.querySelectorAll('.odr-pagination-body x-annotation').length === 1")
        controller.tools.insertPicture(picture)
        waitForPage(where: "document.querySelectorAll('.odr-pagination-body img').length === 1")

        save()
        let text = try reopenedText()
        XCTAssertTrue(text.contains("<img"))
        XCTAssertTrue(text.contains("Please check this"))
        XCTAssertTrue(text.contains("Ada"))
        XCTAssertTrue(text.contains(word))
    }

    /// Before the comment is typed, not after.
    func testACommentAsksForTheCaretFirst() {
        editWithTheCaretInTheText()
        // a phone's strip has the pen in this group
        controller.editToolBar.open(.insert)
        controller.editToolBar.onTap?(.draw)
        waitUntil { self.controller.editToolBar.isPressed(.draw) }
        _ = evaluate("getSelection().removeAllRanges()")

        controller.editToolBar.onTap?(.comment)
        waitUntil {
            (self.controller.presentedViewController as? UIAlertController)?.message
                == NSLocalizedString("insert_needs_cursor", comment: "")
        }
        XCTAssertFalse(controller.editToolBar.isPressed(.draw))
        XCTAssertNil(evaluate("odr.editing.getTool()") as? String)
        waitUntil { self.controller.presentedViewController == nil }
    }

    func testAPictureGoesOntoTheSlide() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        let pictures = "document.querySelectorAll('.odr-pages > [data-odr-page] img').length"
        let before = try XCTUnwrap(evaluate(pictures) as? Int)

        controller.tools.insertPicture(
            try XCTUnwrap(InsertedPicture(data: Self.picture(width: 300, height: 100).pngData() ?? Data())))

        waitForPage(where: "\(pictures) === \(before + 1)")
        save()
    }

    /// The new box has the caret, so what is typed next goes into it.
    func testATextBoxGoesOntoTheSlideAndTakesText() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        controller.editToolBar.onChoice?(.slides, .slide(.textBox))
        waitForPage(where: "odr.editing.getOperations().indexOf('insertTextBox') >= 0")
        input("insertText", Self.editedText)
        save()

        XCTAssertTrue(try reopenedText().contains(Self.editedText))
    }

    /// Markdown keeps bold, italic, strikethrough and lists, so the strip offers no more.
    func testMarkdownOffersOnlyWhatItKeeps() throws {
        documentURL = documentURL.deletingPathExtension().appendingPathExtension("md")
        try Data("# Title\n\nSome text\n".utf8).write(to: documentURL)
        defer { try? FileManager.default.removeItem(at: documentURL) }
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        XCTAssertEqual(controller.editToolBar.layout, .markdown)
        XCTAssertTrue(controller.editToolBar.shows(.bullets))
        XCTAssertFalse(controller.editToolBar.shows(.textColor))

        typeIntoTheFirstRun()
        save()
        XCTAssertTrue(try String(contentsOf: documentURL, encoding: .utf8).contains(Self.editedText))
    }

    private static func picture(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1

        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// PNG stays as it is; a photo is written anew, smaller, and fits on the page.
    func testAPictureIsMadeReadyForTheDocument() throws {
        let png = try XCTUnwrap(Self.picture(width: 40, height: 20).pngData())
        let kept = try XCTUnwrap(InsertedPicture(data: png))
        XCTAssertEqual(kept.data, png)
        XCTAssertEqual(kept.type, "image/png")
        XCTAssertEqual(kept.size(on: nil), CGSize(width: 30, height: 15))

        let photo = try XCTUnwrap(Self.picture(width: 4000, height: 3000).jpegData(compressionQuality: 0.9))
        let small = try XCTUnwrap(InsertedPicture(data: photo))
        XCTAssertEqual(small.type, "image/jpeg")
        XCTAssertEqual(small.pixels, CGSize(width: 2400, height: 1800))
        XCTAssertLessThanOrEqual(small.size(on: CGSize(width: 500, height: 800)).width, 300)

        XCTAssertNil(InsertedPicture(data: Data("no picture".utf8)))
    }

    // MARK: - signing a pdf, and its pages

    func testASignatureIsDrawnOnceAndPlacedWithATap() throws {
        forgetTheSignature()
        defer { forgetTheSignature() }
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }

        controller.editToolBar.onTap?(.sign)
        waitUntil { self.controller.presentedViewController is UINavigationController }
        let sheet = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let drawing = try XCTUnwrap(sheet.viewControllers.first as? SignatureViewController)
        drawing.loadViewIfNeeded()
        let pad = drawing.pad
        XCTAssertEqual(drawing.navigationItem.rightBarButtonItems?.first?.isEnabled, false)
        pad.begin(at: CGPoint(x: 10, y: 40))
        pad.move(to: CGPoint(x: 90, y: 10))
        XCTAssertEqual(drawing.navigationItem.rightBarButtonItems?.first?.isEnabled, true)

        controller.tools.signed(pad.strokes)
        waitUntil { self.controller.editToolBar.isPressed(.sign) }
        XCTAssertEqual(Signature.load(), pad.strokes)

        _ = evaluate(
            """
            (function () {
                var page = document.querySelector('[data-odr-space]');
                page.setPointerCapture = function () {};
                var box = page.getBoundingClientRect();
                ['pointerdown', 'pointerup'].forEach(function (type) {
                    page.dispatchEvent(new PointerEvent(type, {
                        pointerId: 1, isPrimary: true, bubbles: true, cancelable: true,
                        clientX: box.left + 100, clientY: box.top + 100
                    }));
                });
            })()
            """)
        waitForPage(where: "odr.annotation.list().length === 1")
        // placed once, it is put down again
        waitUntil { !self.controller.editToolBar.isPressed(.sign) && self.controller.bar.saveButton.isEnabled }

        waitUntil { self.controller.presentedViewController == nil }
        save()
        XCTAssertEqual(PDFDocument(url: documentURL)?.page(at: 0)?.annotations.count, 1)
    }

    /// The corner button opens the pad full screen with the drawing, and takes it back to the sheet.
    func testASignatureMovesBetweenTheSheetAndTheFullScreen() throws {
        forgetTheSignature()
        defer { forgetTheSignature() }
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }

        controller.editToolBar.onTap?(.sign)
        waitUntil { self.controller.presentedViewController is UINavigationController }
        let sheet = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let drawing = try XCTUnwrap(sheet.viewControllers.first as? SignatureViewController)
        // a sheet still on its way up cannot open another
        waitUntil { drawing.viewIfLoaded?.window != nil && sheet.transitionCoordinator == nil }
        drawing.pad.begin(at: CGPoint(x: 40, y: 60))
        drawing.pad.move(to: CGPoint(x: 120, y: 40))
        let drawn = drawing.pad.strokes

        drawing.openFullScreen(byTurning: false)
        waitUntil { (drawing.presentedViewController as? UINavigationController)?.viewControllers.first != nil }
        let full = try XCTUnwrap(
            (drawing.presentedViewController as? UINavigationController)?.viewControllers.first
                as? SignatureViewController)
        XCTAssertTrue(full.isFullScreen)
        // a full-screen cover comes up on the main run loop's own turns
        let deadline = Date().addingTimeInterval(Self.patience)
        let cover = try XCTUnwrap(full.navigationController)
        while cover.viewIfLoaded?.window == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertNotNil(cover.viewIfLoaded?.window)
        cover.view.layoutIfNeeded()
        XCTAssertGreaterThan(full.pad.bounds.height, drawing.pad.bounds.height)
        XCTAssertEqual(full.pad.strokes.count, 1)
        XCTAssertNotEqual(full.pad.strokes, drawn)

        full.backToSheet()
        waitUntil { drawing.presentedViewController == nil }
        // there and back, the drawing is as it was
        for (point, before) in zip(drawing.pad.strokes[0], drawn[0]) {
            XCTAssertEqual(point, before, accuracy: 0.01)
        }
        drawing.dismiss(animated: false)
    }

    func testASignatureIsKeptAsChosen() throws {
        forgetTheSignature()
        defer { forgetTheSignature() }
        let strokes = [[10.0, 40, 90, 10]]
        func isExcludedFromBackup() throws -> Bool? {
            try Signature.file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        }

        // on this device alone, before anything is chosen, and after a second write too
        try Signature.save(strokes)
        try Signature.save(strokes)
        XCTAssertEqual(Signature.load(), strokes)
        XCTAssertEqual(try isExcludedFromBackup(), true)

        Signature.keeping = .backups
        try Signature.save(strokes)
        XCTAssertEqual(try isExcludedFromBackup(), false)

        Signature.keeping = .documentOnly
        try Signature.save(strokes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Signature.file.path))
    }

    func testASignatureThatIsNotKeptIsStillPlaced() throws {
        forgetTheSignature()
        defer { forgetTheSignature() }
        Signature.keeping = .documentOnly
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }

        let strokes = [[10.0, 40, 90, 10]]
        controller.tools.signed(strokes)
        waitUntil { self.controller.editToolBar.isPressed(.sign) }
        XCTAssertNil(Signature.load())

        // a new choice counts for the signature in use, without drawing it again
        // the hint where to tap is up for a moment, and nothing opens over it
        waitUntil {
            self.controller.editToolBar.onPalette?(.sign, self.controller.editToolBar)
            return self.controller.presentedViewController is UINavigationController
        }
        let sheet = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let drawing = try XCTUnwrap(sheet.viewControllers.first as? SignatureViewController)
        drawing.choose(.device)
        XCTAssertEqual(Signature.load(), strokes)
        drawing.choose(.documentOnly)
        XCTAssertNil(Signature.load())
    }

    /// A folder in the file's place makes the write fail, as a full disk does.
    func testASignatureThatCannotBeSavedIsStillPlaced() throws {
        forgetTheSignature()
        defer { forgetTheSignature() }
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }
        try FileManager.default.createDirectory(
            at: Signature.file.appendingPathComponent("full"), withIntermediateDirectories: true)

        controller.tools.signed([[10.0, 40, 90, 10]])
        waitUntil { self.controller.editToolBar.isPressed(.sign) }
        // the hint where to tap may be up, but no empty pad
        XCTAssertFalse(controller.presentedViewController is UINavigationController)
        XCTAssertNil(Signature.load())
    }

    private func forgetTheSignature() {
        try? FileManager.default.removeItem(at: Signature.file)
        UserDefaults.standard.removeObject(forKey: Signature.keepingKey)
    }

    /// Opens the overview of what is on screen, with its pages read.
    private func openOverview() throws -> OverviewViewController {
        controller.openOverview()
        let overview = try XCTUnwrap(controller.overview)
        waitUntil { !overview.entries.isEmpty }

        return overview
    }

    func testTheOverviewChangesThePdfsPages() throws {
        try openTheLongPdf()
        let before = try XCTUnwrap(PDFDocument(url: documentURL)).pageCount
        controller.toggleEdit(controller.editButton)
        waitForTools()
        let overview = try openOverview()
        XCTAssertEqual(overview.entries.count, before)
        XCTAssertTrue(overview.canChange)

        overview.onEdit?(.turn, 0)
        waitUntil { overview.entries[0].turn == 90 }
        overview.onEdit?(.later, 0)
        waitUntil { overview.entries[1].key == "0" && overview.current == 1 }
        XCTAssertEqual(overview.entries[1].turn, 90)
        overview.onEdit?(.add, 1)
        waitUntil { overview.entries.count == before + 1 && overview.current == 2 }
        XCTAssertNil(overview.entries[2].key)
        overview.onEdit?(.delete, 2)
        waitUntil { overview.entries.count == before }
        overview.onMove?(0, 3)
        waitUntil { overview.entries[3].key == "1" && overview.current == 3 }
        // each change is one step back
        overview.onUndo?()
        waitUntil { overview.entries[0].key == "1" }
        overview.onEdit?(.delete, 0)
        waitUntil { overview.entries.count == before - 1 && overview.entries[0].key == "0" }

        save()
        let saved = try XCTUnwrap(PDFDocument(url: documentURL))
        XCTAssertEqual(saved.pageCount, before - 1)
        XCTAssertEqual(saved.page(at: 0)?.rotation, 90)
    }

    /// Reading, a phone goes back to the page tapped, and nothing changes the pages.
    func testTheOverviewJumpsWhileReading() throws {
        try openTheLongPdf()
        try putTheWindowOnScreen()
        let overview = try openOverview()
        XCTAssertFalse(overview.canChange)
        XCTAssertFalse(overview.offers(.delete, at: 0))
        waitUntil { overview.pictures?.picture(of: "0") != nil }

        overview.onJump?(5)
        waitForPage(where: "odr.getPage() === 5")
        XCTAssertNil(controller.overview)
        XCTAssertTrue(overview.view.superview == nil)
    }

    /// While editing, the first tap picks a page for the tools and the next one goes to it.
    func testATapInTheOverviewPicksAndASecondOneGoesThere() throws {
        try openTheLongPdf()
        try putTheWindowOnScreen()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        let overview = try openOverview()
        let tap = { (index: Int) in
            overview.collectionView(overview.collectionView, didSelectItemAt: IndexPath(item: index, section: 0))
        }

        tap(3)
        XCTAssertEqual(overview.current, 3)
        waitForPage(where: "odr.getPage() === 3")
        XCTAssertNotNil(controller.overview)
        tap(3)
        XCTAssertNil(controller.overview)
    }

    /// The overview's button ends the strip of slides, as it does a pdf's.
    func testTheStripOfSlidesOpensTheOverview() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        XCTAssertTrue(controller.editToolBar.shows(.slideOverview))
        controller.editToolBar.onTap?(.slideOverview)
        XCTAssertEqual(controller.overview?.kind, .slides)
    }

    func testTheOverviewStandsBesideThePageInAWideWindow() throws {
        try openTheLongPdf()
        window.frame.size.width = 1194
        window.layoutIfNeeded()
        let overview = try openOverview()
        window.layoutIfNeeded()
        XCTAssertEqual(controller.webview.frame.minX, overview.view.frame.maxX, accuracy: 0.5)

        overview.onJump?(3)
        waitForPage(where: "odr.getPage() === 3")
        XCTAssertNotNil(controller.overview)

        controller.closeOverview()
        window.layoutIfNeeded()
        XCTAssertEqual(controller.webview.frame.minX, 0, accuracy: 0.5)
    }

    func testTheOverviewMovesAddsAndDeletesSlides() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        let overview = try openOverview()
        let first = overview.entries.compactMap(\.key)
        XCTAssertEqual(first.count, 2)

        overview.onEdit?(.later, 0)
        waitUntil { overview.entries.compactMap(\.key) == first.reversed() && overview.current == 1 }
        controller.page.changeSlide(.add)
        waitUntil { overview.entries.count == 3 }
        let new = try XCTUnwrap(overview.entries.firstIndex { !first.contains($0.key ?? "") })
        overview.onEdit?(.delete, new)
        waitUntil { overview.entries.compactMap(\.key) == first.reversed() }

        save()
        XCTAssertFalse(controller.bar.saveButton.isEnabled)
        XCTAssertEqual(overview.entries.compactMap(\.key), first.reversed())
    }

    /// Also after a save, which the file's own names of the slides do not outlive.
    func testThePicturesShowTheEditsOfASlide() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        try putTheWindowOnScreen()
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        let overview = try openOverview()
        let first = try XCTUnwrap(overview.entries.first?.key)
        waitUntil { overview.pictures?.picture(of: first) != nil }
        let before = overview.pictures?.picture(of: first)?.pngData()

        controller.page.changeSlide(.add)
        waitUntil { overview.entries.count == 3 }
        let new = try XCTUnwrap(overview.entries[1].key)
        waitUntil { overview.pictures?.picture(of: new) != nil }

        save()
        _ = evaluate("getSelection().selectAllChildren(document.querySelector('.odr-page x-s'))")
        input("insertText", "MMMMMMMMMMMM")
        waitUntil { overview.pictures?.picture(of: first)?.pngData() != before }
    }

    /// The view of the whole file is told by its kind, because a slide can have its name.
    func testASlideNamedDocumentHasItsPicture() throws {
        let url = try copyFixture(named: "test-slide-names", ofType: "odp")
        try present(url)
        try putTheWindowOnScreen()
        let pictures = PagePictures(file: OpenedFile(reading: url, password: nil))
        window.insertSubview(pictures.webView, at: 0)
        pictures.render()
        pictures.want(["0", "1"])

        waitUntil { pictures.picture(of: "0") != nil && pictures.picture(of: "1") != nil }
    }

    /// WebKit takes a picture only of what is in a scene.
    private func putTheWindowOnScreen() throws {
        window.windowScene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.layoutIfNeeded()
    }

    /// Nothing the document names is fetched, and nothing leads out of the picture's page.
    func testThePicturesFetchNothingAndFollowNoLink() throws {
        let pictures = PagePictures(file: OpenedFile(reading: documentURL, password: nil))
        let decided = expectation(description: "decided")
        decided.expectedFulfillmentCount = 2
        for (address, policy) in [("https://example.com/", WKNavigationActionPolicy.cancel), ("about:blank", .allow)] {
            pictures.webView(
                pictures.webView, decidePolicyFor: NavigationTo(URL(string: address)!)
            ) {
                XCTAssertEqual($0, policy, address)
                decided.fulfill()
            }
        }
        wait(for: [decided], timeout: Self.patience)
    }

    private final class NavigationTo: WKNavigationAction {
        private let url: URL
        init(_ url: URL) { self.url = url }
        override var request: URLRequest { URLRequest(url: url) }
        override var navigationType: WKNavigationType { .other }
    }

    /// The system ends a page's process when memory is short.
    func testThePicturesComeAfterTheirProcessEnded() throws {
        try openTheLongPdf()
        try putTheWindowOnScreen()
        let overview = try openOverview()
        let pictures = try XCTUnwrap(overview.pictures)
        for _ in 0..<2 { pictures.webViewWebContentProcessDidTerminate(pictures.webView) }

        waitUntil { pictures.picture(of: "0") != nil && pictures.picture(of: "1") != nil }
    }

    /// A phone lists the sheets, and a tap shows one.
    func testTheOverviewListsTheSheets() throws {
        try openSheetForEditing()
        let overview = try openOverview()
        XCTAssertEqual(overview.kind, .sheets)
        let names = overview.entries.compactMap(\.name)
        XCTAssertEqual(names, document.pageNames)

        overview.onEdit?(.later, 0)
        waitUntil { overview.entries.first?.name == names[1] }
        overview.onJump?(2)
        waitUntil { self.document.page == 2 }
    }

    /// A mark made and taken away leaves nothing to save, and both steps can still be undone.
    func testUndoFollowsThePageAndNotTheChangesToSave() throws {
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        waitForPage(where: "document.querySelectorAll('[data-odr-space]').length > 0")
        _ = evaluate(
            """
            getSelection().selectAllChildren(document.querySelector('[data-odr-space]'));
            odr.annotation.setTool('highlight');
            odr.annotation.mark();
            odr.annotation.setTool(null);
            """)
        waitUntil { self.controller.bar.saveButton.isEnabled && self.controller.bar.undoButton.isEnabled }
        _ = evaluate("odr.annotation.list().forEach(function (mark) { odr.annotation.remove(mark.id); })")
        waitUntil { !self.controller.bar.saveButton.isEnabled }
        XCTAssertTrue(controller.bar.undoButton.isEnabled)

        _ = evaluate("odr.annotation.undo(); odr.annotation.undo()")
        waitUntil { !self.controller.bar.undoButton.isEnabled && self.controller.bar.redoButton.isEnabled }
    }

    /// A last strip of the page before is still the current one to odrcore.
    func testTheOverviewStartsAtThePageInView() throws {
        try openTheLongPdf()
        _ = evaluate("scrollBy(0, document.getElementsByClassName('odr-page')[1].getBoundingClientRect().top - 30)")
        aMenuLater()
        XCTAssertEqual(evaluate("odr.getPage()") as? Int, 0)

        XCTAssertEqual(try openOverview().current, 1)
    }

    func testASwipeTurnsThePageOfAPdfInAnEditUnlessItMarksOrSelects() throws {
        ReadingSettings.pdfPageByPage = true
        defer { ReadingSettings.pdfPageByPage = false }
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }

        let gestures = controller.webview.gestureRecognizers ?? []
        let swipe = try XCTUnwrap(
            gestures.first { $0 is UISwipeGestureRecognizer && $0.delegate === self.controller.pageTurning })
        XCTAssertTrue(controller.pageTurning.gestureRecognizerShouldBegin(swipe))
        controller.pageTurning.swipe(by: 1)
        waitForPage(where: "odr.getPage() === 1")

        _ = evaluate("odr.annotation.setTool('ink')")
        controller.pageTurning.swipe(by: 1)
        XCTAssertEqual(evaluate("odr.getPage()") as? Int, 1)
        _ = evaluate("odr.annotation.setTool(null)")

        _ = evaluate("getSelection().selectAllChildren(document.getElementsByClassName('odr-page')[1])")
        XCTAssertEqual(evaluate("getSelection().isCollapsed") as? Bool, false)
        controller.pageTurning.swipe(by: 1)
        XCTAssertEqual(evaluate("odr.getPage()") as? Int, 1)

        _ = evaluate("getSelection().removeAllRanges()")
        controller.pageTurning.swipe(by: -1)
        waitForPage(where: "odr.getPage() === 0")
    }

    func testTheStrokeOfThePenDoesNotTurnThePage() throws {
        ReadingSettings.textPageByPage = true
        defer { ReadingSettings.textPageByPage = false }
        documentURL = try copyFixture(named: "test-long", ofType: "odt")
        try present(documentURL)
        openDocument()
        waitForPage(where: "document.querySelector('.odr-page-current') !== null")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        controller.editToolBar.onTap?(.draw)
        waitForPage(where: "odr.editing.getTool() === 'pen'")

        controller.pageTurning.swipe(by: 1)
        XCTAssertEqual(evaluate("odr.getPage()") as? Int, 0)

        controller.editToolBar.onTap?(.draw)
        waitForPage(where: "odr.editing.getTool() === null")
        controller.pageTurning.swipe(by: 1)
        waitForPage(where: "odr.getPage() === 1")
    }

    /// The message of a refused edit, until it goes.
    private func waitForTheToast(_ key: String) {
        let message = NSLocalizedString(key, comment: "")
        waitUntil { (self.controller.presentedViewController as? UIAlertController)?.message == message }
        waitUntil { self.controller.presentedViewController == nil }
    }

    func testTheOnlyPageOfAPdfCannotBeDeleted() throws {
        documentURL = try copyFixture(ofType: "pdf")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        waitUntil { self.controller.presentedViewController == nil }
        while evaluate("odr.annotation.getPages().length") as? Int ?? 0 > 1 {
            _ = evaluate("odr.annotation.removePage(0)")
        }

        let overview = try openOverview()
        waitUntil { overview.entries.count == 1 }
        XCTAssertFalse(overview.offers(.delete, at: 0))
        overview.onEdit?(.delete, 0)
        waitForTheToast("edit_refused_last_page")
        // the next change does not go by the page this one would have left
        XCTAssertNil(controller.overviewTarget)
    }

    /// No one opens the menu again sooner. odrcore holds the page where it was for half a second
    /// after a change of zoom, as when a page turns.
    private func aMenuLater() {
        RunLoop.current.run(until: Date() + 0.8)
    }

    // MARK: - the save

    func testSavingWritesTheEditToTheFile() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        typeIntoTheFirstRun()

        let saved = expectation(description: "saved")
        controller.saveContent { success in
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

    func testASheetSavesTwice() throws {
        try openSheetForEditing()
        _ = evaluate("window.samePage = true")

        type("First save", intoColumn: 0, row: 1)
        waitUntil { self.controller.bar.saveButton.isEnabled }
        _ = evaluate("odr.editing.insertRows('above')")
        saveAndStay()
        waitUntil { !self.controller.bar.saveButton.isEnabled }

        XCTAssertEqual(evaluate("window.samePage") as? Bool, true)

        // the sheet is shown as saved after a look at another one
        for page in [1, 0] {
            controller.pageTabBar.selectedIndex = page
            controller.pageSelected(sender: controller.pageTabBar)
            waitUntil { self.controller.isEditSessionReady }
        }
        waitForPage(where: "document.body.textContent.indexOf('First save') >= 0")

        type("Second save", intoColumn: 0, row: 0)
        waitUntil { self.controller.bar.saveButton.isEnabled }
        saveAndStay()

        let text = try reopenedText()
        XCTAssertTrue(text.contains("First save"))
        XCTAssertTrue(text.contains("Second save"))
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

    /// A marker tapped with text selected marks it once and leaves no tool
    /// armed.
    func testAMarkerMarksASelectionOnceAndArmsNothing() throws {
        documentURL = try copyFixture(ofType: "pdf")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")

        controller.toggleEdit(controller.editButton)
        waitForTools()

        _ = evaluate(
            """
            (function () {
                var range = document.createRange();
                range.selectNodeContents(document.querySelector('[data-odr-space]'));
                var selection = window.getSelection();
                selection.removeAllRanges();
                selection.addRange(range);
            })()
            """)

        controller.editToolBar.onTap?(.markUnderline)
        waitForPage(where: "odr.annotation.list().length > 0")

        XCTAssertEqual(evaluate("odr.annotation.getTool() === null") as? Bool, true)
        XCTAssertFalse(controller.editToolBar.isPressed(.markUnderline))
        waitUntil { self.controller.bar.saveButton.isEnabled }
    }

    /// The way back to reading without saving, and the only one besides leaving
    /// the document altogether.
    func testDiscardingChangesLeavesEditModeAndTheFileAlone() throws {
        openDocument()

        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        typeIntoTheFirstRun()

        controller.discardChanges()
        waitForPage(where: "document.querySelectorAll('x-s').length > 0")

        XCTAssertFalse(document.edit)
        XCTAssertEqual(controller.editButton.image, UIImage(systemName: "pencil"))
        XCTAssertFalse(try reopenedText().contains(Self.editedText))
    }

    // MARK: - where the reader left it

    func testAReopenedPdfOpensAtThePageItWasLeftAt() throws {
        try openTheLongPdf()
        _ = evaluate("odr.setPage(2)")
        waitUntil { self.place()?.page == 2 }
        remember()

        try reopen(where: "document.querySelectorAll('[data-odr-space]').length > 0")

        XCTAssertEqual(controller.webview.url?.fragment, "page=3")
        waitForPage(where: "odr.getPage() === 2")
    }

    func testUnlockingProKeepsThePageInView() throws {
        try openTheLongPdf()
        _ = evaluate("odr.setPage(2)")
        waitUntil { self.place()?.page == 2 }
        let oldPage = document.result

        NotificationCenter.default.post(name: Pass.didUnlock, object: nil)

        waitUntil { self.document.result != oldPage && self.controller.webview.url?.fragment == "page=3" }
        waitForPage(where: "odr.getPage() === 2")
    }

    func testAReopenedDocumentScrollsBackWithinItsFirstPage() throws {
        try openTheLongPdf()
        waitForTheHeightToSettle()
        let scrollView = controller.webview.scrollView
        let top = -scrollView.adjustedContentInset.top
        scrollView.setContentOffset(CGPoint(x: 0, y: top + 200), animated: false)
        waitUntil { (self.place()?.y ?? 0) > 0.05 }
        remember()

        let saved = try XCTUnwrap(ReadingPositions.position(of: documentURL)).place
        XCTAssertEqual(saved.page, 0)

        try reopen(where: "document.querySelectorAll('[data-odr-space]').length > 0")

        waitForTheHeightToSettle()
        XCTAssertEqual(try XCTUnwrap(place()?.y), try XCTUnwrap(saved.y), accuracy: 0.01)
        XCTAssertEqual(scrolledDown(), 200, accuracy: 20)
    }

    func testThePlaceStaysAfterThePagesProcessDied() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "odt")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-pagination-body').length > 0")
        waitForTheHeightToSettle()
        scrollHalfway()
        waitUntil { (self.place()?.text ?? 0) > 0 }
        controller.scrollViewDidEndDecelerating(controller.webview.scrollView)
        _ = evaluate("window.isOldPage = true")
        let before = try XCTUnwrap(place()?.text)

        endPageProcess(of: controller.webview)
        waitForPage(
            where: "window.odr && !window.isOldPage && document.querySelector('.odr-pagination-shown') !== null")
        waitForTheHeightToSettle()

        XCTAssertEqual(try XCTUnwrap(place()?.text), before, accuracy: 1000)
    }

    func testAReopenedSpreadsheetOpensAtTheSheetItWasLeftAt() throws {
        documentURL = try copyFixture(ofType: "ods")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")
        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)
        waitForPage(where: "document.querySelectorAll('td').length > 0 && odr.getPosition() !== null")
        waitUntil { self.controller.webview.url == self.document.result }
        remember()
        XCTAssertEqual(ReadingPositions.position(of: documentURL)?.tab, 1)

        try reopen(where: "document.querySelectorAll('td').length > 0")

        XCTAssertEqual(document.page, 1)
        XCTAssertEqual(controller.pageTabBar.selectedIndex, 1)
    }

    /// Where the page says the reader is.
    private func place() -> ReadingPosition.Place? {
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
    private func remember() {
        controller.rememberPosition()
        evaluate("0")
    }

    /// How far down the page is scrolled.
    private func scrolledDown() -> CGFloat {
        let scrollView = controller.webview.scrollView

        return scrollView.contentOffset.y + scrollView.adjustedContentInset.top
    }

    private func scrollHalfway() {
        let scrollView = controller.webview.scrollView
        let insets = scrollView.adjustedContentInset
        let scrollable = scrollView.contentSize.height + insets.top + insets.bottom - scrollView.bounds.height
        scrollView.setContentOffset(CGPoint(x: 0, y: scrollable / 2 - insets.top), animated: false)
    }

    /// The page lays itself out in parts after it loads.
    private func waitForTheHeightToSettle() {
        var height: CGFloat = -1
        waitUntil {
            let now = self.controller.webview.scrollView.contentSize.height
            defer { height = now }
            _ = XCTWaiter.wait(for: [self.expectation(description: "a moment")], timeout: 0.5)

            return now == height && now > 0
        }
    }

    // MARK: - one page at a time

    func testPresentShowsOneSlideAtATimeAndEndsAtTheSlideShown() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        let present = NSLocalizedString("menu_present", comment: "")
        XCTAssertTrue(menuTitles().contains(present))

        // black until the first slide is drawn, not the column in the wrong shape
        controller.startPresenting()
        XCTAssertTrue(controller.cover.isUp)
        XCTAssertEqual(controller.cover.color, .black)
        waitForPage(where: "odr.presentation.state() !== null && odr.presentation.state().slide === 0")
        waitUntil { !self.controller.cover.isUp }
        XCTAssertTrue(controller.barStack.isHidden)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .landscape)
        waitForPage(where: Self.slideFitsTheView)

        _ = evaluate("while (odr.presentation.state().slide === 0 && odr.presentation.next()) {}")
        _ = evaluate("odr.presentation.next()")
        waitForPage(where: "odr.presentation.state().slide === 1")

        controller.stopPresenting()
        waitForPage(where: "odr.presentation.state() === null")
        waitUntil { !self.controller.cover.isUp }
        XCTAssertFalse(controller.barStack.isHidden)
        XCTAssertNotEqual(controller.view.backgroundColor, .black)
    }

    /// The view turns on its side for the show and back after it.
    func testPresentEndsAtTheSlideShownInALongDeck() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        controller.toggleEdit(controller.editButton)
        waitForTools()
        for count in 3...10 {
            controller.page.changeSlide(.add)
            waitForPage(where: "document.querySelectorAll('.odr-page').length === \(count)")
        }
        save()
        controller.leaveEdit()
        _ = evaluate("odr.setPage(5)")
        waitForPage(where: "odr.getPage() === 5")

        let upright = window.frame
        controller.startPresenting()
        window.frame = CGRect(x: 0, y: 0, width: upright.height, height: upright.width)
        waitForPage(where: "odr.presentation.state() !== null && odr.presentation.state().slide === 5")
        _ = evaluate("odr.presentation.next()")
        waitForPage(where: "odr.presentation.state().slide === 6")
        controller.stopPresenting()
        window.frame = upright
        waitForPage(where: "odr.presentation.state() === null && innerWidth < innerHeight && odr.getPage() === 6")
    }

    /// A text column lays its pages out as it scrolls, so it opens by how far down, not by page.
    func testALongTextOpensWhereItWasLeft() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "odt")
        try present(documentURL)
        openDocument()
        waitForTheHeightToSettle()
        scrollHalfway()
        waitForTheHeightToSettle()
        waitUntil { (self.place()?.text ?? 0) > 1000 }
        let left = try XCTUnwrap(place()?.text)
        remember()

        try reopen(where: "document.querySelectorAll('x-s').length > 0")
        waitUntil { self.scrolledDown() > 500 }
        waitForTheHeightToSettle()
        // a few lines apart where the pages break elsewhere this time
        XCTAssertEqual(try XCTUnwrap(place()?.text), left, accuracy: 1000)
    }

    /// A place kept by 1.55, which was a page or how far down.
    func testAPlaceKeptByAnOlderVersionStillOpens() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "pdf")
        let path =
            "~/"
            + documentURL.resolvingSymlinksInPath().path.dropFirst(
                URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path.count + 1)
        let old = [["path": path, "position": ["tab": 0, "page": 2, "fraction": 0.4]]]
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: old), forKey: "reading_positions")

        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")
        waitForPage(where: "odr.getPage() === 2")
    }

    /// The shown slide reaches two sides of the window and leaves none of itself out.
    private static let slideFitsTheView =
        "(function(){var r = document.querySelector('.odr-presentation').firstChild.getBoundingClientRect();"
        + "return r.width > 1 && r.width < innerWidth + 1 && r.height < innerHeight + 1"
        + " && (Math.abs(r.width - innerWidth) < 1 || Math.abs(r.height - innerHeight) < 1)})()"

    /// Escape ends the show in the page, and the reader with it.
    func testTheShowEndedInThePageBringsTheReaderBack() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")

        controller.startPresenting()
        waitForPage(where: "odr.presentation.state() !== null")
        _ = evaluate("odr.presentation.stop()")

        waitUntil { !self.controller.isPresenting && !self.controller.barStack.isHidden }
    }

    /// Present while the page is rendered again: the show starts in the new page, black until then.
    func testPresentingWhileRenderingAgainStartsInTheNewPage() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        defer { UserDefaults.standard.removeObject(forKey: "page_borders") }

        ReadingSettings.pageBorders.toggle()
        XCTAssertTrue(controller.cover.isUp)
        XCTAssertNil(controller.cover.color)

        controller.startPresenting()
        XCTAssertEqual(controller.cover.color, .black)
        waitForPage(where: "odr.presentation.state() !== null")
        waitUntil { !self.controller.cover.isUp }
        XCTAssertTrue(controller.isPresenting)

        controller.stopPresenting()
        waitUntil { !self.controller.cover.isUp }
    }

    func testASlideShowGoesOnAfterThePagesProcessDied() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('.odr-page').length > 1")
        controller.startPresenting()
        waitForPage(where: "odr.presentation.state() !== null")
        _ = evaluate("while (odr.presentation.state().slide === 0 && odr.presentation.next()) {}")
        waitForPage(where: "odr.presentation.state().slide === 1")
        // the app hears of the slide after the page
        _ = XCTWaiter.wait(for: [expectation(description: "a moment")], timeout: 0.5)

        endPageProcess(of: controller.webview)
        waitForPage(where: "window.odr && odr.presentation.state() !== null && odr.presentation.state().slide === 1")
        XCTAssertTrue(controller.isPresenting)
        waitUntil { !self.controller.cover.isUp }

        controller.stopPresenting()
        XCTAssertFalse(controller.barStack.isHidden)
    }

    /// A text document reads one page at a time too, apart from the setting for PDFs.
    func testATextDocumentReadsPageByPage() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "odt")
        try present(documentURL)
        openDocument()
        XCTAssertTrue(menuTitles().contains(NSLocalizedString("menu_page_by_page", comment: "")))

        controller.togglePageByPage()
        waitForPage(where: "document.body.getAttribute('data-odr-page-layout') === 'single'")
        waitForPage(where: "document.querySelector('.odr-page-current') !== null")
        XCTAssertFalse(menuTitles().contains(NSLocalizedString("menu_page_borders", comment: "")))
        XCTAssertFalse(ReadingSettings.pdfPageByPage)
        controller.page.turn(by: 1)
        waitForPage(where: "odr.getPage() === 1")

        let left = try XCTUnwrap(place()?.text)
        XCTAssertGreaterThan(left, 1000)

        controller.togglePageByPage()
        waitForPage(where: "document.body.getAttribute('data-odr-page-layout') !== 'single'")
        waitUntil { !self.controller.cover.isUp }
        // not the page's number: where the pages break moves a little as the fonts load
        XCTAssertEqual(try XCTUnwrap(place()?.text), left, accuracy: 1000)
        XCTAssertGreaterThan(scrolledDown(), 200)
    }

    /// The text grows in the page as it is, opens at that size again, and prints at its own.
    func testTheTextSizeIsKeptForTheNextDocumentButNotForPrint() throws {
        openDocument(where: "document.querySelectorAll('\(Self.shownRun)').length > 0")
        XCTAssertTrue(menuTitles().contains(NSLocalizedString("tool_size_larger", comment: "")))
        // the largest text, as WebKit draws none smaller than 9 px and the page is zoomed out
        let size = """
            Math.max.apply(null, [].map.call(document.querySelectorAll('\(Self.shownRun)'), function (run) {
                return parseFloat(getComputedStyle(run).fontSize);
            }))
            """
        let doubled = 14.0 * 4 / 3 * 2
        let pages = PDFDocument(data: printedPdf())?.pageCount

        while ReadingSettings.textScale < 2 { controller.changeTextScale(larger: true) }
        waitForPage(where: "Math.abs(\(size) - \(doubled)) < 0.1")
        // the menu says the size, and its button is where an open menu is updated from
        let titles = (controller.menuSections() as? [UIMenu] ?? []).map(\.title)
        XCTAssertTrue(titles.contains { $0.hasSuffix(ReadingSettings.percent(2)) }, "\(titles)")
        var views: [UIView] = [try XCTUnwrap(controller.toolBar)]
        var menus = 0
        while let view = views.popLast() {
            views += view.subviews
            menus += view.interactions.filter { $0 is UIContextMenuInteraction }.count
        }
        XCTAssertGreaterThan(menus, 0)
        XCTAssertEqual(PDFDocument(data: printedPdf())?.pageCount, pages)

        try reopen(where: "document.querySelectorAll('\(Self.shownRun)').length > 0")
        waitForPage(where: "odr.getTextScale() === 2 && Math.abs(\(size) - \(doubled)) < 0.1")
    }

    func testAPdfReadPageByPageTurnsItsPagesAndGoesBackToTheColumnThere() throws {
        try openTheLongPdf()
        XCTAssertTrue(menuTitles().contains(NSLocalizedString("menu_page_by_page", comment: "")))

        controller.togglePageByPage()
        waitForPage(where: "document.body.getAttribute('data-odr-page-layout') === 'single'")
        waitForPage(where: Self.pageSpansTheView)
        waitUntil { !self.controller.cover.isUp }
        XCTAssertFalse(controller.webview.allowsBackForwardNavigationGestures)
        controller.page.turn(by: 1)
        waitForPage(where: "odr.getPage() === 1")

        controller.togglePageByPage()
        waitForPage(where: "document.body.getAttribute('data-odr-page-layout') !== 'single' && odr.getPage() === 1")
        XCTAssertFalse(ReadingSettings.pdfPageByPage)
    }

    /// Edge to edge, without the column's gutter.
    private static let pageSpansTheView =
        "(function(){var r = document.querySelector('.odr-page').getBoundingClientRect();"
        + "return Math.abs(r.left) < 1 && Math.abs(r.width - innerWidth) < 1})()"

    func testOnlyAPresentationOffersPresent() throws {
        openDocument()

        XCTAssertFalse(menuTitles().contains(NSLocalizedString("menu_present", comment: "")))
    }

    private func menuTitles() -> [String] {
        (controller.menuSections() as? [UIMenu] ?? []).flatMap { $0.children.map(\.title) }
    }

    /// Closes the document and opens the same file in a new reader.
    private func reopen(where condition: String) throws {
        let closed = expectation(description: "closed")
        document.close { _ in closed.fulfill() }
        wait(for: [closed], timeout: Self.patience)

        try present(documentURL)
        openDocument(where: condition)
    }

    /// After an update, a document from another app points at What's new, and only once.
    func testADocumentFromAnotherAppPointsAtWhatsNew() throws {
        let seen = UserDefaults.standard.object(forKey: "whats_new_seen")
        let deferred = StoreReviewHelper.deferredThisLaunch
        defer {
            UserDefaults.standard.set(seen, forKey: "whats_new_seen")
            UserDefaults.standard.removeObject(forKey: "whats_new_hinted")
            StoreReviewHelper.deferredThisLaunch = deferred
        }
        UserDefaults.standard.set(0, forKey: "whats_new_seen")

        controller.openedFromAnotherApp = true
        openDocument()
        waitUntil { self.controller.whatsNewHint != nil }
        XCTAssertFalse(WhatsNew.isHintDue())

        controller.whatsNewHint?.sendActions(for: .primaryActionTriggered)
        waitUntil { self.controller.presentedViewController is UINavigationController }
        XCTAssertNil(controller.whatsNewHint?.superview)
    }

    // MARK: - helpers

    private func openTheLongPdf() throws {
        documentURL = try copyFixture(named: "test-long", ofType: "pdf")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('[data-odr-space]').length > 0")
    }

    /// What a print of the web view puts on A4.
    private func printedPdf() -> Data {
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(controller.webview.viewPrintFormatter(), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 595, height: 842)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(paper.insetBy(dx: 36, dy: 36), forKey: "printableRect")

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()

        return data as Data
    }

    private func barContains(_ item: UIBarButtonItem) -> Bool {
        (controller.toolBar.items ?? []).contains { $0 === item }
    }

    private func openDocument(where condition: String = "document.querySelectorAll('x-s').length > 0") {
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

    private func openSheetForEditing() throws {
        documentURL = try copyFixture(ofType: "ods")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")

        controller.toggleEdit(controller.editButton)
        waitForTools()
    }

    private func openTheFormulaSheetForEditing() throws {
        documentURL = try copyFixture(named: "test-formula", ofType: "ods")
        try present(documentURL)
        openDocument(where: "document.querySelectorAll('td').length > 0")

        controller.toggleEdit(controller.editButton)
        waitForTools()

        // The toolbar is ready before the formula module finishes loading.
        let loaded = expectation(description: "formula module loaded")
        controller.webview.callAsyncJavaScript(
            "return await odr.editing.loadFormulas();", arguments: [:], in: nil, in: .page
        ) { result in
            switch result {
            case .success(let value):
                XCTAssertEqual(value as? Bool, true)
            case .failure(let error):
                XCTFail("loading formulas failed: \(error)")
            }
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: Self.patience)
    }

    /// By the key, which also opens it past the content, where a sheet has no cells to click.
    private func openTheEditor(column: Int, row: Int) {
        _ = evaluate(
            """
            odr.goToCell(\(column), \(row));
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'F2', bubbles: true }));
            """)
    }

    /// Opens the cell editor, types `text` and presses Enter, as the reader does.
    private func type(_ text: String, intoColumn column: Int, row: Int) {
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
    private func waitForTools(file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(file: file, line: line) { self.controller.isEditSessionReady }
    }

    /// A message from the page lands on a later turn of the run loop.
    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(Self.patience)

        while Date() < deadline {
            if condition() { return }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        XCTFail("timed out waiting for the controller", file: file, line: line)
    }

    private func fileSize() throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: documentURL.path)

        return attributes[.size] as? Int ?? 0
    }

    private func waitForEditablePage() {
        waitForPage(where: "document.querySelectorAll('[contenteditable=\"true\"]').length > 0")
    }

    private func waitForPage(
        where condition: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(Self.patience)

        while Date() < deadline {
            if evaluate(condition) as? Bool == true { return }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        XCTFail("timed out waiting for \(condition)", file: file, line: line)
    }

    private func selectTheFirstRun() {
        // the pages have no text for a moment while they are laid out again
        waitForPage(
            where:
                """
                (function () {
                    var run = document.querySelector('\(Self.shownRun)');
                    var range = document.createRange();
                    range.selectNodeContents(run);
                    var selection = window.getSelection();
                    selection.removeAllRanges();
                    selection.addRange(range);
                    return true;
                })()
                """)
    }

    private func saveAndStay() {
        let saved = expectation(description: "saved")
        controller.saveAndStay { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
    }

    /// An input at the caret, as the keyboard makes it.
    private func input(_ type: String, _ data: String = "") {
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
    private func typeIntoTheFirstRun() {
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

    /// Errors are swallowed: a page that is not there yet is what the polling
    /// above is waiting for.
    @discardableResult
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

    /// The file as it now stands on disk, translated afresh.
    private func reopenedText() throws -> String {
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
