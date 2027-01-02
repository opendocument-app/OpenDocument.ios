import PDFKit
import XCTest

@testable import OpenDocumentReader

/// Marks and signatures on a pdf.
class PdfEditTests: TextReaderTestCase {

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
        controller.session.saveContent { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        wait(for: [saved], timeout: Self.patience)

        // an incremental update: the marks are written after the file as it was
        XCTAssertGreaterThan(try fileSize(), sizeBefore)
        XCTAssertNoThrow(try reopenedText())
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
        waitUntil { self.controller.session.isReady && !self.controller.bar.saveButton.isEnabled }
        XCTAssertNil(evaluate("odr.annotation.getTool()") as? String)
        XCTAssertFalse(controller.editToolBar.isPressed(.markDraw))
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

    func testASwipeTurnsThePageOfAPdfInAnEditUnlessItMarksOrSelects() throws {
        ReadingSettings.pdfPageByPage = true
        defer { ReadingSettings.pdfPageByPage = false }
        try openTheLongPdf()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        let gestures = controller.webview.gestureRecognizers ?? []
        let swipe = try XCTUnwrap(
            gestures.first { $0 is UISwipeGestureRecognizer && $0.delegate === self.controller.pageTurning })
        // a page just opened may still be on its way to the size that fits
        waitUntil { self.controller.pageTurning.gestureRecognizerShouldBegin(swipe) }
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

    // MARK: - helpers

    private func forgetTheSignature() {
        try? FileManager.default.removeItem(at: Signature.file)
        UserDefaults.standard.removeObject(forKey: Signature.keepingKey)
    }

    private func fileSize() throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: documentURL.path)

        return attributes[.size] as? Int ?? 0
    }
}
