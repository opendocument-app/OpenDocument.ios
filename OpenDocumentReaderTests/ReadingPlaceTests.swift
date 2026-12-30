import XCTest

@testable import OpenDocumentReader

/// Where a document opens again.
class ReadingPlaceTests: TextReaderTestCase {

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
}
