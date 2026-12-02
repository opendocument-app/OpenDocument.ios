import XCTest

@testable import OpenDocumentReader

/// The trial's session: what it keeps on the device, and how it hears from the App Store.
final class TrialTests: XCTestCase {

    private static let start: TimeInterval = 1_800_000_000

    private var now = TrialTests.start
    private var holdsPass = false
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()

        suiteName = "TrialTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)

        super.tearDown()
    }

    private func makeTrial(billingTimeout: TimeInterval = 60) -> Trial {
        Trial(
            defaults: defaults, clock: { [unowned self] in self.now }, offered: true,
            holdsPass: { [unowned self] in self.holdsPass }, billingTimeout: billingTimeout)
    }

    private func answerFromTheAppStore() {
        NotificationCenter.default.post(name: Pass.didRefresh, object: nil)
    }

    func testStartingStoresTheStart() {
        let trial = makeTrial()
        trial.start()

        XCTAssertEqual(defaults.double(forKey: "trialStartedAt"), Self.start)
        XCTAssertTrue(trial.unlocksPro)
        XCTAssertTrue(trial.holdsAds)
        XCTAssertEqual(trial.daysLeft, 7)
    }

    func testNotOfferedDoesNothing() {
        let trial = Trial(defaults: defaults, clock: { Self.start }, offered: false, holdsPass: { false })
        trial.start()

        XCTAssertNil(defaults.object(forKey: "trialStartedAt"))
        XCTAssertFalse(trial.unlocksPro)
        XCTAssertFalse(trial.holdsAds)
        XCTAssertNil(trial.daysLeft)
    }

    func testTheIntroIsDueOnceTheAppStoreTakesTooLong() {
        let trial = makeTrial(billingTimeout: 0.05)
        trial.start()

        XCTAssertFalse(trial.isIntroDue)

        expectation(forNotification: Trial.didChange, object: trial)
        waitForExpectations(timeout: 2)

        XCTAssertTrue(trial.isIntroDue)
    }

    func testTheIntroIsDueOnceTheAppStoreAnswers() {
        let trial = makeTrial()
        trial.start()

        answerFromTheAppStore()

        XCTAssertTrue(trial.isIntroDue)

        trial.setIntroShown()
        XCTAssertFalse(trial.isIntroDue)
        XCTAssertTrue(defaults.bool(forKey: "trialIntroShown"))
    }

    func testThePassFromTheAppStoreSettlesIt() {
        let trial = makeTrial()
        trial.start()

        holdsPass = true
        answerFromTheAppStore()

        XCTAssertFalse(trial.isIntroDue)
        XCTAssertTrue(defaults.bool(forKey: "trialSettled"))
    }

    func testRefreshKeepsTheAppStoresAnswer() {
        let trial = makeTrial()
        trial.start()
        answerFromTheAppStore()

        now += ProTrial.day
        trial.refresh()

        XCTAssertTrue(trial.isIntroDue)
        XCTAssertEqual(trial.daysLeft, 6)
    }

    func testRefreshEndsTheTrialAfterSevenDays() {
        let trial = makeTrial()
        trial.start()

        now += ProTrial.length
        trial.refresh()

        XCTAssertTrue(trial.isEndDue)
        XCTAssertFalse(trial.unlocksPro)
        XCTAssertTrue(trial.holdsAds)
        XCTAssertNil(trial.daysLeft)
    }

    func testThePurchaseInFlightHoldsTheEndScreen() {
        let trial = makeTrial()
        trial.start()
        now += ProTrial.length
        trial.refresh()

        trial.purchaseStarted()
        XCTAssertFalse(trial.isEndDue)

        // the end screen goes for a moment, and comes back
        now += 60
        trial.refresh()
        XCTAssertFalse(trial.isEndDue)

        expectation(forNotification: Trial.didChange, object: trial)
        trial.purchaseEnded()
        waitForExpectations(timeout: 1)

        XCTAssertTrue(trial.isEndDue)
    }

    func testAPendingPassIsKeptForTheNextLaunch() {
        let trial = makeTrial()
        trial.start()
        now += ProTrial.length
        trial.refresh()

        trial.purchaseStarted()
        trial.purchasePending()
        XCTAssertFalse(trial.isEndDue)

        now += 60
        let next = makeTrial()
        next.start()
        XCTAssertFalse(next.isEndDue)

        now += ProTrial.day
        let later = makeTrial()
        later.start()
        XCTAssertTrue(later.isEndDue)
    }

    func testRefreshExpiresAPendingApprovalWithoutRestarting() {
        let trial = makeTrial()
        trial.start()
        now += ProTrial.length
        trial.refresh()
        trial.purchasePending()

        now += 60
        trial.refresh()
        XCTAssertFalse(trial.isEndDue)

        now += ProTrial.pendingLength
        trial.refresh()
        XCTAssertTrue(trial.isEndDue)
        XCTAssertFalse(trial.purchaseInFlight)
        XCTAssertNil(defaults.object(forKey: "trialPassPendingSince"))

        // A later refresh must not restore the expired wait.
        trial.refresh()
        XCTAssertTrue(trial.isEndDue)
    }

    func testRefreshClearsAPurchaseWhenThePassArrives() {
        let trial = makeTrial()
        trial.start()
        trial.purchaseStarted()

        holdsPass = true
        trial.refresh()

        XCTAssertFalse(trial.purchaseInFlight)
        XCTAssertFalse(trial.isScreenPending)
    }

    func testTheEndIsStoredSoASetBackClockKeepsIt() {
        let trial = makeTrial()
        trial.start()
        now += ProTrial.length
        trial.refresh()
        XCTAssertTrue(defaults.bool(forKey: "trialEnded"))

        now = Self.start - ProTrial.day
        let next = makeTrial()
        next.start()
        XCTAssertTrue(next.isEndDue)
        XCTAssertNil(next.daysLeft)
    }

    func testAScreenIsPendingUntilTheIntroIsSeen() {
        let trial = makeTrial()
        trial.start()
        XCTAssertTrue(trial.isScreenPending)

        trial.setIntroShown()
        XCTAssertFalse(trial.isScreenPending)

        now += ProTrial.length
        trial.refresh()
        XCTAssertTrue(trial.isScreenPending)
    }

    func testChoosingAdsPersists() {
        let trial = makeTrial()
        trial.start()
        now += ProTrial.length
        trial.refresh()

        trial.settle()

        XCTAssertFalse(trial.isEndDue)
        XCTAssertFalse(trial.holdsAds)
        XCTAssertTrue(defaults.bool(forKey: "trialSettled"))

        // the next launch
        now += ProTrial.day
        let next = makeTrial()
        next.start()

        XCTAssertFalse(next.isEndDue)
        XCTAssertFalse(next.holdsAds)
        XCTAssertFalse(next.unlocksPro)
    }

    func testTheCounterTakesThePluralRules() {
        XCTAssertEqual(Trial.counter(days: 1), "Pro trial: 1 day left")
        XCTAssertEqual(Trial.counter(days: 5), "Pro trial: 5 days left")
        XCTAssertEqual(Trial.badge(days: 1), "Pro · 1 day")
        XCTAssertEqual(Trial.badge(days: 7), "Pro · 7 days")
    }
}
