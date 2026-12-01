import XCTest

@testable import OpenDocumentReader

final class ProTrialTests: XCTestCase {

    private static let start: TimeInterval = 1_800_000_000

    private var now = ProTrialTests.start

    private lazy var trial = ProTrial { [unowned self] in self.now }

    private func launch(
        _ stored: ProTrial.Stored = .nothing, holdsPro: Bool = false, adFree: Bool? = nil, sellsPass: Bool = true
    ) -> ProTrial.State {
        trial.atLaunch(stored, sellsPass: sellsPass, holdsPro: holdsPro, adFree: adFree ?? holdsPro)
    }

    func testTheFirstFreeLaunchStartsIt() {
        let state = launch()

        XCTAssertTrue(state.startedNow)
        XCTAssertEqual(state.stored.startedAt, Self.start)
        XCTAssertEqual(state.phase, .running)
        XCTAssertTrue(state.adsHeld)
        XCTAssertTrue(state.unlocked)
        XCTAssertFalse(state.endDue)
    }

    func testTheNextLaunchDoesNotStartItAgain() {
        let first = launch()

        now = Self.start + ProTrial.day
        let second = launch(first.stored)

        XCTAssertFalse(second.startedNow)
        XCTAssertEqual(second.stored.startedAt, Self.start)
        XCTAssertEqual(second.phase, .running)
    }

    func testABuildWithoutThePassHasNone() {
        let state = launch(sellsPass: false)

        XCTAssertNil(state.stored.startedAt)
        XCTAssertEqual(state.phase, .none)
        XCTAssertFalse(state.adsHeld)
        XCTAssertFalse(state.unlocked)
    }

    func testProAtLaunchSettlesItAndNeverStartsIt() {
        let state = launch(holdsPro: true)

        XCTAssertNil(state.stored.startedAt)
        XCTAssertTrue(state.stored.settled)
        XCTAssertEqual(state.phase, .none)

        // the pass lapses: today's app, not a trial
        let lapsed = launch(state.stored)
        XCTAssertEqual(lapsed.phase, .none)
        XCTAssertFalse(lapsed.startedNow)
    }

    func testTheIntroWaitsForTheAppStore() {
        let state = launch()

        XCTAssertFalse(state.introDue)
        XCTAssertTrue(state.billingAnswered(holdsPro: false, adFree: false).introDue)
        XCTAssertTrue(state.billingTimedOut().introDue)
        XCTAssertFalse(state.billingTimedOut().introShown().introDue)
    }

    func testAReinstallByABuyerSettlesBeforeTheIntro() {
        let state = launch().billingAnswered(holdsPro: true, adFree: true)

        XCTAssertFalse(state.introDue)
        XCTAssertTrue(state.stored.settled)

        now = Self.start + ProTrial.length
        let later = launch(state.stored)
        XCTAssertEqual(later.phase, .none)
        XCTAssertFalse(later.endDue)
    }

    func testRunsForSevenTimesTwentyFourHours() {
        let stored = launch().stored

        now = Self.start + ProTrial.length - 1
        XCTAssertEqual(launch(stored).phase, .running)

        now = Self.start + ProTrial.length
        let ended = launch(stored)
        XCTAssertEqual(ended.phase, .ended)
        XCTAssertTrue(ended.adsHeld)
        XCTAssertFalse(ended.unlocked)
        XCTAssertTrue(ended.endDue)
        XCTAssertTrue(ended.endShowsAdsButton)
    }

    func testTheEndStaysUntilAnswered() {
        let stored = launch().stored

        now = Self.start + 30 * ProTrial.day
        XCTAssertTrue(launch(stored).endDue)
        XCTAssertTrue(launch(stored).billingTimedOut().endDue)
    }

    func testChoosingAdsEndsItForGood() {
        let stored = launch().stored

        now = Self.start + ProTrial.length
        let chosen = launch(stored).settled()

        XCTAssertEqual(chosen.phase, .none)
        XCTAssertFalse(chosen.adsHeld)
        XCTAssertFalse(chosen.endDue)
        XCTAssertFalse(chosen.unlocked)

        now += ProTrial.day
        let next = launch(chosen.stored)
        XCTAssertEqual(next.phase, .none)
        XCTAssertFalse(next.endDue)
    }

    func testAnAdFreeUserGetsTheTrialAndAClose() {
        let first = launch(adFree: true)
        XCTAssertEqual(first.phase, .running)
        XCTAssertTrue(first.unlocked)

        now = Self.start + ProTrial.length
        let ended = launch(first.stored, adFree: true)
        XCTAssertTrue(ended.endDue)
        XCTAssertFalse(ended.endShowsAdsButton)
        XCTAssertFalse(ended.unlocked)
    }

    func testAnAdFreeAnswerThatComesLateTakesTheAdsButtonAway() {
        let stored = launch().stored

        now = Self.start + ProTrial.length
        let ended = launch(stored).billingAnswered(holdsPro: false, adFree: true)

        XCTAssertTrue(ended.endDue)
        XCTAssertFalse(ended.endShowsAdsButton)
    }

    func testThePassDuringTheTrialSettlesIt() {
        let running = launch().billingAnswered(holdsPro: true, adFree: true)

        XCTAssertTrue(running.stored.settled)
        XCTAssertTrue(running.unlocked)
        // the session keeps its phase, like an ended pass
        XCTAssertEqual(running.phase, .running)

        now = Self.start + ProTrial.length
        let ended = launch(running.stored)
        XCTAssertEqual(ended.phase, .none)
        XCTAssertFalse(ended.endDue)
    }

    func testAClockSetBackStartsTheSevenDaysAtTheCorrection() {
        let stored = launch().stored

        now = Self.start - 3 * ProTrial.day
        let corrected = launch(stored)
        XCTAssertEqual(corrected.stored.startedAt, now)
        XCTAssertEqual(corrected.phase, .running)
        XCTAssertEqual(trial.daysLeft(startedAt: now), 7)

        now += ProTrial.length
        XCTAssertEqual(launch(corrected.stored).phase, .ended)
    }

    func testTheCounterRoundsUp() {
        XCTAssertEqual(trial.daysLeft(startedAt: Self.start), 7)

        now = Self.start + 1
        XCTAssertEqual(trial.daysLeft(startedAt: Self.start), 7)

        now = Self.start + ProTrial.day
        XCTAssertEqual(trial.daysLeft(startedAt: Self.start), 6)

        now = Self.start + 6 * ProTrial.day + 1
        XCTAssertEqual(trial.daysLeft(startedAt: Self.start), 1)
    }

    func testTheCounterStaysOnOneUntilTheNextLaunch() {
        now = Self.start + ProTrial.length + ProTrial.day
        XCTAssertEqual(trial.daysLeft(startedAt: Self.start), 1)
    }

    func testOnlyFreeUsersOfAnEditionWithThePassAreEligible() {
        XCTAssertTrue(ProTrial.isEligible(sellsPass: true, holdsPro: false))
        XCTAssertFalse(ProTrial.isEligible(sellsPass: true, holdsPro: true))
        XCTAssertFalse(ProTrial.isEligible(sellsPass: false, holdsPro: false))
    }
}
