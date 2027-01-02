import XCTest

@testable import OpenDocumentReader

/// What the tools do to a text and to slides.
class EditToolsTests: TextReaderTestCase {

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

        controller.session.discardChanges()
        waitForPage(where: "document.querySelectorAll('x-s').length > 0")

        XCTAssertNil(controller.editToolBar.layout)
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

    /// WebKit answers with an old offset now and then while the page scrolls.
    func testASlideIsAddedWhileThePageStillScrolls() throws {
        documentURL = try copyFixture(ofType: "odp")
        try present(documentURL)
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForTools()

        let count = "document.querySelectorAll('.odr-pages > [data-odr-page]').length"
        let slides = try XCTUnwrap(evaluate(count) as? Int)
        _ = evaluate("Object.defineProperty(visualViewport, 'offsetTop', { get: () => -5000 }); 0")
        controller.page.changeSlide(.add)
        XCTAssertEqual(evaluate(count) as? Int, slides + 1)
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

        // the caret may be on the paragraph itself, or in a text in it
        _ = evaluate(
            """
            (() => {
                const node = getSelection().anchorNode;
                getSelection().selectAllChildren((node.closest ? node : node.parentElement).closest('x-p'));
            })()
            """)
        waitForPage(where: "getSelection().toString().trim() !== ''")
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

        controller.session.leaveEdit()
        waitUntil { !self.document.edit }

        controller.toggleEdit(controller.editButton)
        waitForTools()
        controller.editToolBar.open(.insert)
        XCTAssertFalse(controller.editToolBar.isPressed(.draw))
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
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        armThePen()

        controller.editToolBar.onTap?(.comment)
        waitForTheToast("insert_needs_cursor")
        waitUntil { !self.controller.editToolBar.isPressed(.draw) }
        XCTAssertNil(evaluate("odr.editing.getTool()") as? String)
    }

    /// The pen takes the caret away, and a comment goes to where it was.
    func testACommentGoesToTheCaretFromBeforeThePen() {
        editWithTheCaretInTheText()
        armThePen()
        waitForPage(where: "getSelection().rangeCount === 0")

        controller.editToolBar.onTap?(.comment)
        XCTAssertNotNil(waitForAlert())
        XCTAssertNil(evaluate("odr.editing.getTool()") as? String)
        controller.dismiss(animated: false)

        defer { UserDefaults.standard.removeObject(forKey: "comment_author") }
        controller.tools.insertComment("Here", author: "")
        waitForPage(where: "document.querySelectorAll('.odr-pagination-body x-annotation').length === 1")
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

    // MARK: - helpers

    private func armThePen() {
        // a phone's strip has the pen in this group
        controller.editToolBar.open(.insert)
        controller.editToolBar.onTap?(.draw)
        waitUntil { self.controller.editToolBar.isPressed(.draw) }
    }

    /// Opens the fixture for editing with the caret in its first paragraph.
    private func editWithTheCaretInTheText() {
        openDocument()
        controller.toggleEdit(controller.editButton)
        waitForEditablePage()
        waitForTools()
        selectTheFirstRun()
        _ = evaluate("getSelection().collapseToStart()")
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
}
