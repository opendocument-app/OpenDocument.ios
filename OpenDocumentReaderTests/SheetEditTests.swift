import XCTest

@testable import OpenDocumentReader

/// A workbook: its cells, formulas and sheets.
class SheetEditTests: TextReaderTestCase {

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
        try openTheFormulaSheetForEditing("test-formula-sheets")
        type("9", intoColumn: 0, row: 1)
        waitUntil { self.controller.session.staleCells[1] == 1 }
        controller.pageTabBar.selectedIndex = 1
        controller.pageSelected(sender: controller.pageTabBar)
        waitForPage(where: "odr.getPage() === 1")

        saveAndStay()
        waitForPage(where: "window.odr && odr.getPage && odr.getPage() === 1 && \(Self.total) === '11'")
        waitForTools()
        XCTAssertEqual(document.page, 1)
        XCTAssertEqual(controller.pageTabBar.selectedIndex, 1)
    }

    /// Also from a cell that is still open as the save begins.
    func testAnOpenCellIsReadAcrossSheetsToo() throws {
        try openTheFormulaSheetForEditing("test-formula-sheets")
        openTheEditor(column: 0, row: 1)
        waitForPage(where: "document.querySelector('.odr-sheet-editor') !== null")
        _ = evaluate("document.querySelector('.odr-sheet-editor').value = '9'")

        saveAndStay()
        waitForPage(where: "\(Self.total) === '11'")
    }

    /// The page counts no old results any more once a copy took the edits.
    func testASaveAfterACopyShowsTheNewResults() throws {
        try openTheFormulaSheetForEditing("test-formula-sheets")
        type("9", intoColumn: 0, row: 1)
        waitUntil { self.controller.session.staleCells[1] == 1 }

        let copied = expectation(description: "copied")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).ods")
        defer { try? FileManager.default.removeItem(at: copy) }
        document.writeCopy(to: copy) { success in
            XCTAssertTrue(success)
            copied.fulfill()
        }
        wait(for: [copied], timeout: Self.patience)
        waitUntil { self.controller.session.staleCells[1] == 0 }

        saveAndStay()
        waitForPage(where: "\(Self.total) === '11'")
    }

    func testASaveLeavesAHalfTypedFormulaOpen() throws {
        try openTheFormulaSheetForEditing("test-formula-sheets")
        type("9", intoColumn: 0, row: 1)
        waitUntil { self.controller.session.staleCells[1] == 1 }
        openTheEditor(column: 0, row: 0)
        waitForPage(where: "document.querySelector('.odr-sheet-editor') !== null")
        _ = evaluate("document.querySelector('.odr-sheet-editor').value = '=SUM(A2'")

        let saved = expectation(description: "saved")
        controller.session.saveAndStay { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)
        pause(1)
        XCTAssertEqual(evaluate("document.querySelector('.odr-sheet-editor')?.value") as? String, "=SUM(A2")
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

        waitForTheToast("edit_refused_formula_invalid")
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
            waitUntil { self.controller.session.isReady }
        }
        waitForPage(where: "document.body.textContent.indexOf('First save') >= 0")

        type("Second save", intoColumn: 0, row: 0)
        waitUntil { self.controller.bar.saveButton.isEnabled }
        saveAndStay()

        let text = try reopenedText()
        XCTAssertTrue(text.contains("First save"))
        XCTAssertTrue(text.contains("Second save"))
    }

    // MARK: - helpers

    /// The sum on the second sheet of `test-formula-sheets`.
    private static let total = "document.querySelector('[data-odr-formula]')?.textContent.trim()"

    private func openTheFormulaSheetForEditing(_ name: String = "test-formula") throws {
        documentURL = try copyFixture(named: name, ofType: "ods")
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
}
