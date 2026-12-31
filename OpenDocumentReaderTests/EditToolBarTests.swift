import XCTest

@testable import OpenDocumentReader

/// What the strip shows, and for whom.
class EditToolBarTests: TextReaderTestCase {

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
}
