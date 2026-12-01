import XCTest

@testable import OpenDocumentReader

final class HouseAdTurnTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()

        suiteName = "HouseAdTurnTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)

        super.tearDown()
    }

    func testEveryFifthDocumentStartsATurn() {
        let turn = HouseAdTurn(defaults: defaults)

        let starts = (1...15).filter { _ in turn.documentOpened() }.count
        XCTAssertEqual(starts, 3)

        let pattern = (1...5).map { _ in HouseAdTurn(defaults: defaults).documentOpened() }
        XCTAssertEqual(pattern, [false, false, false, false, true])
    }

    func testTheCountOutlivesTheLaunch() {
        for _ in 1...4 {
            _ = HouseAdTurn(defaults: defaults).documentOpened()
        }

        XCTAssertTrue(HouseAdTurn(defaults: defaults).documentOpened())
    }

    func testOnlyDocumentsWithABannerAllowedCount() {
        XCTAssertTrue(HouseAdTurn.counts(bannerAllowed: true))
        XCTAssertFalse(HouseAdTurn.counts(bannerAllowed: false))
    }
}
