import XCTest

@testable import OpenDocumentReader

/// The slide show.
class SlideShowTests: TextReaderTestCase {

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
            waitForTheScrollToRest()
        }
        save()
        controller.session.leaveEdit()
        _ = evaluate("odr.setPage(5)")
        waitForPage(where: "odr.getPage() === 5")
        waitForTheScrollToRest()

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

    func testOnlyAPresentationOffersPresent() throws {
        openDocument()

        XCTAssertFalse(menuTitles().contains(NSLocalizedString("menu_present", comment: "")))
    }

    // MARK: - helpers

    /// The shown slide reaches two sides of the window and leaves none of itself out.
    private static let slideFitsTheView =
        "(function(){var r = document.querySelector('.odr-presentation').firstChild.getBoundingClientRect();"
        + "return r.width > 1 && r.width < innerWidth + 1 && r.height < innerHeight + 1"
        + " && (Math.abs(r.width - innerWidth) < 1 || Math.abs(r.height - innerHeight) < 1)})()"

    /// Until the app and the page have the same place. While a new slide scrolls into view they differ,
    /// and the one that is behind takes the page back.
    private func waitForTheScrollToRest() {
        var last: CGFloat?
        waitUntil {
            let offset = self.controller.webview.scrollView.contentOffset.y
            defer { last = offset }

            return offset == last && abs((self.evaluate("scrollY") as? Double ?? -10) - offset) < 1
        }
    }
}
