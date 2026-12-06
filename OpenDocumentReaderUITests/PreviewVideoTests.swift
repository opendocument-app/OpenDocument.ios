import XCTest

/// Walk the app through the store video's scenes while the simulator's screen
/// is recorded from outside (`xcrun simctl io recordVideo`, see
/// `scripts/store_video.py`). The test notes the time of each step, and the
/// script cuts the recording around those times, so the waits in here never
/// reach the video.
///
/// English only for now, with the screenshot samples (`-ODRScreenshot browser`).
final class PreviewVideoTests: XCTestCase {

    /// Where the steps are written: a folder on the Mac, handed in by the script
    /// as `TEST_RUNNER_ODR_PREVIEW_DIR`. The simulator shares the Mac's clock,
    /// so the times line up with the recording.
    private var steps: [[String: Any]] = []

    private let app = XCUIApplication()

    /// The folder the script hands in; without it the walk is not being filmed.
    private let folder = ProcessInfo.processInfo.environment["ODR_PREVIEW_DIR"]

    override func setUpWithError() throws {
        // the screenshot lane runs every test in the scheme: this one only for the video
        try XCTSkipIf(folder == nil, "only run by scripts/store_video.py record")
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    @MainActor
    func testWalksThroughTheStoreVideo() throws {
        app.launchArguments += [
            "-ODRScreenshot", "browser",
            "-ODRSheetTotals", "YES",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-DidShowContinuousPathIntroduction", "1",
        ]
        app.launch()

        wait(app.descendants(matching: .any)["odr-screenshot-ready"], 180, "the browser never came up")
        waitForTheFolderToFill()
        settle(1)

        // 0-3 s: the file browser, then the report opens. Scrolled to it first, off the film
        let report = file("Quarterly report.odt")
        settle(1)
        step("browser")
        settle(1)
        open(report, "the report")
        let page = app.webViews.firstMatch
        settle(2)
        step("opened")

        // 3-8 s: a line selected, highlighted, then bold. The film zooms in 2x onto
        // the line, as the Android one does, from the frame noted here. Not in the app:
        // the page cannot be pinched larger while it is edited
        tap(app.buttons["Edit document"], "the pencil")
        wait(app.buttons["edit-tool-bold"], 30, "the edit strip never came")
        settle(1.5)
        let line = page.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Support answered'")).firstMatch
        wait(line, 10, "no line to select")
        step("select", frame: line.frame)
        // the caret before the line's first letter, then a selection to its end: a drag
        // runs off the zoomed page
        let top = line.frame.minY + min(line.frame.height, 24) / 2
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: line.frame.minX - 2, dy: top))
            .tap()
        step("tapped")
        settle(0.8)
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.shift, .command])
        settle(1)
        // the keyboard has zoomed the page in, and the line with it
        step("selected", frame: line.frame)
        tap(app.buttons["edit-tool-highlighter"], "the highlighter")
        settle(1)
        step("highlighted")
        tap(app.buttons["edit-tool-bold"], "bold")
        settle(1)
        step("bold")

        // 8-12 s: Aa opens strikethrough, size and alignment; Center
        // an iPad has room for every tool, so no Aa to open
        tapIfThere(app.buttons["edit-tool-group-text"])
        settle(1)
        step("aa")
        step("centering", frame: line.frame)
        tap(app.buttons["edit-tool-text.aligncenter"], "Center")
        settle(1.2)
        step("after-centering", frame: line.frame)
        // on the zoomed page a centered line runs past the edge: bring it back, as a reader would
        let overhang = line.frame.maxX - (app.frame.maxX - 12)
        if overhang > 0 {
            step("following")
            let from = page.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3))
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -overhang, dy: 0)),
                withVelocity: 400, thenHoldForDuration: 0.4)
            settle(1)
        }
        step("centered", frame: line.frame)

        // keep the edit, and leave editing for the reading
        tap(app.buttons["Save"], "save")
        settle(1.5)
        tap(app.buttons["Edit document"], "the pencil, to stop editing")
        settle(1.5)
        // the keyboard zoomed the page in; read it whole
        page.pinch(withScale: 0.4, velocity: -2)
        settle(1.5)

        // 12-16 s: read aloud, the spoken word moving along
        step("menu")
        // the reader's, not the browser's overflow; on an iPad it sits outside a navigation bar
        let more = NSPredicate(format: "label == 'More' AND identifier != 'OverflowBarButtonItem'")
        tap(app.buttons.matching(more).firstMatch, "the menu")
        tap(app.buttons["Read aloud"], "Read aloud")
        step("reading")
        settle(4)
        step("read")
        tap(app.buttons["Done"], "Done on the reading strip", required: false)
        settle(1)

        // 16-19 s: the budget, a number typed and its total following it live (Pro)
        tap(app.buttons["Back to documents"], "back")
        settle(1.5)
        open(file("Budget.ods"), "the budget")
        settle(2)
        tap(app.buttons["Edit document"], "the pencil")
        wait(app.buttons["edit-tool-bold"], 30, "the sheet never took the edit")
        settle(1)
        // the Design row's January, just above the month's total, which follows it live
        let sheet = app.webViews.firstMatch
        // the row's label in column A, not the Total column far to the right
        wait(sheet.staticTexts["Total"].firstMatch, 10, "no Total row in the budget")
        let total = sheet.staticTexts.matching(NSPredicate(format: "label == 'Total'"))
            .allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }!
        // a web view calls every cell hittable, so look at where it is, and drag it up
        // to 60% down the sheet; held at the end, the drag does not glide on
        let goal = sheet.frame.minY + sheet.frame.height * 0.6
        if total.frame.midY > goal {
            let from = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: goal - total.frame.midY)),
                withVelocity: 600, thenHoldForDuration: 0.5)
            settle(1.5)
        }
        let row = total.frame
        let column = sheet.staticTexts["B"].firstMatch.frame
        step("sheet")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: column.midX, dy: row.midY - row.height - 2))
            .doubleTap()
        settle(1)
        step("cell")
        // a digit at a time, as a person types
        for key in "1740" {
            app.typeText(String(key))
            settle(0.25)
        }
        app.typeText("\n")
        settle(1.5)
        step("summed")
        // the total moved without a save; leave without one, so the sample stays as it was
        tap(app.buttons["Back to documents"], "back")
        tapIfThere(app.alerts.buttons["No"])
        settle(1.5)

        // 19-22 s: Create Document, then Presentation
        step("create")
        tap(app.buttons["Create Document"], "Create Document")
        settle(1)
        step("new")
        tap(app.buttons["new-play.rectangle"], "Presentation")
        wait(app.webViews.firstMatch, 60, "the new presentation never opened")
        settle(2.5)
        step("created")
    }

    override func tearDownWithError() throws {
        // also after a failure, to see in the recording where it went wrong
        try write()
    }

    // MARK: - steps

    /// Notes a step's time, and where something is on screen, in points.
    private func step(_ name: String, frame: CGRect? = nil) {
        var noted: [String: Any] = ["name": name, "time": Date().timeIntervalSince1970]
        if let frame {
            noted["frame"] = [frame.minX, frame.minY, frame.width, frame.height]
        }
        steps.append(noted)
    }

    /// Writes the steps for the script, with the screen's size in points.
    private func write() throws {
        guard let folder, !steps.isEmpty else { return }

        let screen = app.frame
        let data = try JSONSerialization.data(
            withJSONObject: ["steps": steps, "screen": [screen.width, screen.height]], options: [.prettyPrinted])
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("steps.json"))
    }

    // MARK: - helpers

    /// Lets an animation finish, so the video shows it whole.
    private func settle(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ what: String, required: Bool = true) {
        guard element.waitForExistence(timeout: 30) else {
            if required {
                XCTFail("no \(what) to tap\n\(app.debugDescription)")
            }
            return
        }
        element.tap()
    }

    /// A file's cell in the browser, scrolled into view. The browser sorts by
    /// name, so a file late in the alphabet starts out below the screen.
    @MainActor
    private func file(_ name: String) -> XCUIElement {
        let cell = app.cells[name + ", " + (name as NSString).pathExtension]
        let grid = app.collectionViews.firstMatch
        // down to the top first: coming back from a file, the grid is where it was left
        for down in [true, true, true, false, false, false, false, false, false]
        where !(cell.exists && cell.isHittable) {
            if down { grid.swipeDown(velocity: .slow) } else { grid.swipeUp(velocity: .slow) }
            // a tap on a grid still gliding stops it rather than opening the file
            settle(1)
        }
        // nothing to scroll back for: tapping opens the file
        return cell
    }

    /// Wait until the Recents file count stabilizes: on an iPad the browser lists
    /// the files a few at a time. As ScreenshotTests does.
    @MainActor
    private func waitForTheFolderToFill() {
        let cells = app.collectionViews.cells
        wait(cells.firstMatch, 60, "the browser never listed the documents")

        let deadline = Date().addingTimeInterval(60)
        var listed = 0
        var stillFor = 0
        while stillFor < 6, Date() < deadline {
            settle(0.5)
            let count = cells.count
            stillFor = count == listed ? stillFor + 1 : 0
            listed = count
        }
    }

    /// Opens a file from the browser. A tap the browser takes for the end of a
    /// scroll opens nothing, so a file that does not open is tapped again.
    @MainActor
    private func open(_ cell: XCUIElement, _ what: String) {
        let page = app.webViews.firstMatch
        for _ in 0..<3 {
            tap(cell, what)
            if page.waitForExistence(timeout: 10) {
                return
            }
        }
        wait(page, 50, "\(what) never opened")
    }

    /// Waits for an element, and on a timeout says what is on screen instead.
    @MainActor
    private func wait(_ element: XCUIElement, _ timeout: TimeInterval, _ failure: String) {
        guard element.waitForExistence(timeout: timeout) else {
            XCTFail("\(failure)\n\(app.debugDescription)")
            return
        }
    }

    @MainActor
    private func tapIfThere(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 2) {
            element.tap()
        }
    }
}
