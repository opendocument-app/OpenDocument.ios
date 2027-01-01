import PDFKit
import WebKit
import XCTest

@testable import OpenDocumentReader

/// The overview of pages, slides and sheets.
class OverviewTests: TextReaderTestCase {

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

    /// The overview opens beside the page, which gets narrower while it goes there.
    func testAJumpSticksWhileThePageChangesItsWidth() throws {
        try openTheLongPdf()
        window.frame.size.width = 1194
        window.layoutIfNeeded()
        controller.openOverview()
        window.layoutIfNeeded()

        controller.overview?.onJump?(3)
        pause(2)
        XCTAssertEqual(evaluate("odr.getPage()") as? Int, 3)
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

    // MARK: - helpers

    /// Opens the overview of what is on screen, with its pages read.
    private func openOverview() throws -> OverviewViewController {
        controller.openOverview()
        let overview = try XCTUnwrap(controller.overview)
        waitUntil { !overview.entries.isEmpty }

        return overview
    }

    /// WebKit takes a picture only of what is in a scene.
    private func putTheWindowOnScreen() throws {
        window.windowScene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.layoutIfNeeded()
    }

    private final class NavigationTo: WKNavigationAction {
        private let url: URL
        init(_ url: URL) { self.url = url }
        override var request: URLRequest { URLRequest(url: url) }
        override var navigationType: WKNavigationType { .other }
    }

    /// No one opens the menu again sooner. odrcore holds the page where it was for half a second
    /// after a change of zoom, as when a page turns.
    private func aMenuLater() {
        RunLoop.current.run(until: Date() + 0.8)
    }
}
