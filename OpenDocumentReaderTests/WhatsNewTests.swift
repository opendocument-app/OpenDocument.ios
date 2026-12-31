import XCTest

@testable import OpenDocumentReader

final class WhatsNewTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "WhatsNewTests")
        defaults.removePersistentDomain(forName: "WhatsNewTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "WhatsNewTests")
    }

    /// A new install has nothing to catch up on.
    func testANewInstallSeesNothing() {
        defaults.set(1, forKey: StoreReviewHelper.UserDefaultsKeys.APP_OPENED_COUNT)
        WhatsNew.noteLaunch(defaults: defaults)

        // nor at the next launch, whatever kept the pages from the first
        defaults.set(2, forKey: StoreReviewHelper.UserDefaultsKeys.APP_OPENED_COUNT)
        WhatsNew.noteLaunch(defaults: defaults)
        XCTAssertFalse(WhatsNew.isDue(defaults: defaults))
    }

    /// An update from before the screen stored nothing, and sees the pages until they are done.
    func testAnUpdateSeesThePagesOnce() {
        defaults.set(12, forKey: StoreReviewHelper.UserDefaultsKeys.APP_OPENED_COUNT)
        WhatsNew.noteLaunch(defaults: defaults)

        XCTAssertTrue(WhatsNew.isDue(defaults: defaults))
        XCTAssertTrue(WhatsNew.isDue(defaults: defaults))

        WhatsNew.markSeen(defaults: defaults)
        XCTAssertFalse(WhatsNew.isDue(defaults: defaults))
    }

    /// The hint over a document comes once per release, and leaves the pages due.
    func testTheHintComesOnceAndLeavesThePagesDue() {
        defaults.set(12, forKey: StoreReviewHelper.UserDefaultsKeys.APP_OPENED_COUNT)
        WhatsNew.noteLaunch(defaults: defaults)
        XCTAssertTrue(WhatsNew.isHintDue(defaults: defaults))

        WhatsNew.markHinted(defaults: defaults)
        XCTAssertFalse(WhatsNew.isHintDue(defaults: defaults))
        XCTAssertTrue(WhatsNew.isDue(defaults: defaults))

        // seen without the hint: nothing to point at
        defaults.removeObject(forKey: "whats_new_hinted")
        WhatsNew.markSeen(defaults: defaults)
        XCTAssertFalse(WhatsNew.isHintDue(defaults: defaults))
    }

    /// Next walks the pages, and the last one says Done.
    func testNextWalksToDone() {
        let pages = WhatsNewViewController(onRequest: true)
        pages.loadViewIfNeeded()

        XCTAssertEqual(pages.page, 0)
        XCTAssertEqual(pages.nextButton.configuration?.title, NSLocalizedString("whats_new_next", comment: ""))

        pages.nextTapped()
        pages.nextTapped()

        XCTAssertEqual(pages.page, 2)
        XCTAssertEqual(pages.titleLabel.text, NSLocalizedString("menu_read_aloud", comment: ""))
        XCTAssertEqual(pages.nextButton.configuration?.title, NSLocalizedString("whats_new_done", comment: ""))
    }
}
