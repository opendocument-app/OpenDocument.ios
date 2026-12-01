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
        var turn = HouseAdTurn(defaults: defaults)

        let starts = (1...15).filter { _ in turn.documentOpened() }.count
        XCTAssertEqual(starts, 3)

        let pattern = (1...5).map { _ in
            var next = HouseAdTurn(defaults: defaults)
            return next.documentOpened()
        }
        XCTAssertEqual(pattern, [false, false, false, false, true])
    }

    func testTheCountOutlivesTheLaunch() {
        for _ in 1...4 {
            var turn = HouseAdTurn(defaults: defaults)
            _ = turn.documentOpened()
        }

        var next = HouseAdTurn(defaults: defaults)
        XCTAssertTrue(next.documentOpened())
    }

    func testBackgroundTimeDoesNotUseTheHouseBanner() {
        var now: TimeInterval = 100
        var turn = HouseAdTurn(defaults: defaults, clock: { now })
        for _ in 1...5 { _ = turn.documentOpened() }

        now += 20
        turn.pause()
        now += 600
        XCTAssertEqual(turn.resume(), 40)
        XCTAssertNil(turn.resume())

        now += 10
        turn.pause()
        XCTAssertEqual(turn.resume(), 30)
        turn.end()
        turn.pause()
        XCTAssertNil(turn.resume())
    }

    func testOnlyDocumentsWithABannerAllowedCount() {
        XCTAssertTrue(HouseAdTurn.counts(bannerAllowed: true))
        XCTAssertFalse(HouseAdTurn.counts(bannerAllowed: false))
    }
}
