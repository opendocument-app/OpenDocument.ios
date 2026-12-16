import XCTest

@testable import OpenDocumentReader

final class StoreReviewHelperTests: XCTestCase {
    private var defaults: UserDefaults!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    override func setUp() {
        defaults = UserDefaults(suiteName: "StoreReviewHelperTests")
        defaults.removePersistentDomain(forName: "StoreReviewHelperTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "StoreReviewHelperTests")
    }

    private func read(_ count: Int) {
        for _ in 0..<count { StoreReviewHelper.noteDocumentRead(defaults: defaults) }
    }

    private func earned(after days: Double = 0, version: String = "1.54") -> Bool {
        StoreReviewHelper.isEarned(defaults: defaults, now: start.addingTimeInterval(days * day), version: version)
    }

    func testTheTrialAndWhatsNewDeferReviewsForTheRestOfTheLaunch() {
        let before = StoreReviewHelper.deferredThisLaunch
        defer { StoreReviewHelper.deferredThisLaunch = before }

        let screens: [UIViewController] = [
            PassViewController(mode: .trialStart), PassViewController(mode: .trialEnd),
            WhatsNewViewController(onRequest: true), WhatsNewViewController(onRequest: false),
        ]
        for screen in screens {
            StoreReviewHelper.deferredThisLaunch = false
            screen.beginAppearanceTransition(true, animated: false)
            screen.endAppearanceTransition()
            screen.beginAppearanceTransition(false, animated: false)
            screen.endAppearanceTransition()
            XCTAssertTrue(StoreReviewHelper.deferredThisLaunch)
        }
    }

    func testTheThirdDocumentReadEarnsTheFirstAsk() {
        read(2)
        XCTAssertFalse(earned())

        read(1)
        XCTAssertTrue(earned())
    }

    /// Launches alone earn nothing.
    func testLaunchesDoNotCount() {
        for _ in 0..<20 { StoreReviewHelper.incrementAppOpenedCount(defaults: defaults) }

        XCTAssertFalse(earned())
    }

    func testOneAskPerVersion() {
        read(3)
        StoreReviewHelper.recordAsk(defaults: defaults, now: start, version: "1.54")
        read(10)

        XCTAssertFalse(earned(after: 365, version: "1.54"))
        XCTAssertTrue(earned(after: 365, version: "1.55"))
    }

    func testANewVersionWaitsThirtyDaysAndThreeMoreDocuments() {
        read(3)
        StoreReviewHelper.recordAsk(defaults: defaults, now: start, version: "1.54")

        read(2)
        XCTAssertFalse(earned(after: 40, version: "1.55"))

        read(1)
        XCTAssertFalse(earned(after: 29, version: "1.55"))
        XCTAssertTrue(earned(after: 30, version: "1.55"))
    }

    /// A clock set back reads as no time passed.
    func testAClockSetBackDelaysTheAsk() {
        read(3)
        StoreReviewHelper.recordAsk(defaults: defaults, now: start, version: "1.54")
        read(3)

        XCTAssertFalse(earned(after: -100, version: "1.55"))
    }
}
