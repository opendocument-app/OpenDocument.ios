import XCTest

@testable import OpenDocumentReader

/// What the page posts, and the values the app writes into its scripts.
final class PageMessageTests: XCTestCase {

    func testAMessageTheReaderDoesNotKnowIsNothing() {
        XCTAssertNil(PageMessage(type: "somethingNew", detail: [:]))
    }

    func testTheSelectionReadsItsStyle() throws {
        guard
            case .selectionChanged(let selection) = PageMessage(
                type: "selectionChange",
                detail: [
                    "bold": true, "italic": false, "position": "super", "size": "12.5pt", "align": "center",
                    "list": "ordered", "level": 1, "listLabel": ["format": "roman_lower"], "listStart": NSNull(),
                    "fill": "#fff59d",
                ])
        else { return XCTFail("no selection") }

        XCTAssertEqual(selection.styles, [.bold, .raised, .numbering])
        XCTAssertEqual(selection.size, "12.5")
        XCTAssertEqual(selection.alignment, .center)
        XCTAssertEqual(selection.listLevel, 1)
        XCTAssertEqual(selection.listStyle?.title, "i, ii, iii")
        XCTAssertEqual(selection.restartsNumbering, false)
        XCTAssertEqual(selection.paint, "#fff59d")
        XCTAssertFalse(selection.isInTable)
    }

    func testTheSelectionSaysWhetherItIsInATable() {
        XCTAssertTrue(PageSelection(["table": true]).isInTable)
    }

    func testOldResultsAreCountedForTheirSheet() {
        guard
            case .cellsStale(let sheet, let count) = PageMessage(
                type: "cellsStale", detail: ["sheet": 2, "cells": [["column": 0, "row": 1]]])
        else { return XCTFail("no cells") }

        XCTAssertEqual(sheet, 2)
        XCTAssertEqual(count, 1)
    }

    /// A level without a list, and a start without the key, say nothing.
    func testOutsideAListThereIsNoLevelAndNoStart() {
        let selection = PageSelection(["level": 2])

        XCTAssertNil(selection.listLevel)
        XCTAssertNil(selection.restartsNumbering)
    }

    func testASearchWithoutASelectedHitHasNoCurrentOne() {
        guard
            case .searched(let result) = PageMessage(
                type: "searchChange", detail: ["count": 3, "current": -1, "complete": false])
        else { return XCTFail("no result") }

        XCTAssertEqual(result.count, 3)
        XCTAssertNil(result.current)
        XCTAssertFalse(result.isComplete)
    }

    func testAFinishedSlideShowHasNoSlide() {
        guard
            case .presenting(let slide) = PageMessage(
                type: "presentationChange", detail: ["running": false, "slide": 4])
        else { return XCTFail("no show") }

        XCTAssertNil(slide)
    }

    /// A font or a layout is named by the document, so its name can hold anything.
    func testANameCannotLeaveItsScript() {
        XCTAssertEqual(DocumentPage.literal(#"a"b\c"#), #""a\"b\\c""#)
        XCTAssertEqual(DocumentPage.literal(nil), "null")
    }
}
