import PDFKit
import XCTest

@testable import OpenDocumentReader

/// Search, print, reading aloud and the look of the page.
class ReadingTests: TextReaderTestCase {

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

    /// The message shown meanwhile can finish after the page has begun to load.
    func testNoEditIsOfferedBeforeThePageReadAgainIsThere() throws {
        openDocument()
        waitUntil { self.controller.canEdit }

        document.reload()
        let limit = Date() + Self.patience
        while controller.documentNavigation == nil, Date() < limit { RunLoop.main.run(until: Date() + 0.001) }
        XCTAssertTrue(controller.webview.isLoading)
        controller.webView(controller.webview, didFinish: controller.messageNavigation)
        XCTAssertFalse(controller.canEdit)

        waitUntil { self.controller.canEdit }
        XCTAssertEqual(evaluate("typeof odr") as? String, "object")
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

    /// Edge to edge, without the column's gutter.
    private static let pageSpansTheView =
        "(function(){var r = document.querySelector('.odr-page').getBoundingClientRect();"
        + "return Math.abs(r.left) < 1 && Math.abs(r.width - innerWidth) < 1})()"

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
}
