import Foundation

/// Seven days of Pro for every free install, once, from the launch that starts them. Only the
/// decisions: ``Trial`` stores ``Stored`` and asks the App Store, and the clock is passed in. The
/// phase is read at launch and kept until the app comes back without a document, so the trial
/// never ends under an open document. The same rules as OpenDocument.droid's `ProTrial`.
struct ProTrial {

    enum Phase {
        /// Not started, or answered: the app is what the entitlement says.
        case none

        /// Pro tools on, no ads, no consent form.
        case running

        /// Over, and the end screen not answered yet: Pro tools locked, still no ads.
        case ended
    }

    /// What the device keeps. `startedAt` is nil before the trial has started. `ended` holds once
    /// the trial was seen over, so a clock set back cannot give it more days. `pendingSince` is
    /// when a purchase of the pass started waiting for approval, as Ask to Buy does.
    struct Stored: Equatable {
        var startedAt: TimeInterval?
        var settled: Bool
        var introShown: Bool
        var ended = false
        var pendingSince: TimeInterval?

        static let nothing = Stored(startedAt: nil, settled: false, introShown: false)
    }

    /// Where the trial stands in this session.
    struct State: Equatable {
        var stored: Stored
        var phase: Phase
        var holdsPro: Bool
        /// Whether the App Store has answered, or was waited for long enough.
        var hasBillingAnswer: Bool
        /// Whether this launch started the trial.
        var startedNow: Bool
        /// From the tap on subscribe until the App Store answers on it, and while the pass waits for
        /// approval: the end screen waits, so it does not come back to someone who paid.
        var purchaseInFlight = false

        /// No banner and no call to Google.
        var adsHeld: Bool { phase != .none }

        var unlocked: Bool { holdsPro || phase == .running }

        /// Not before the App Store answered: a reinstall by a buyer would see it for nothing.
        var introDue: Bool { phase == .running && !holdsPro && !stored.introShown && hasBillingAnswer }

        var endDue: Bool { phase == .ended && !holdsPro && !purchaseInFlight }

        /// Pro answers the end screen too; the phase stays for the session. The pass settles a
        /// pending purchase.
        func billingAnswered(holdsPro: Bool) -> State {
            var next = self
            if holdsPro {
                next.stored.settled = true
                next.stored.pendingSince = nil
                next.purchaseInFlight = false
            }
            next.holdsPro = holdsPro
            next.hasBillingAnswer = true

            return next
        }

        /// The App Store did not answer in time. Only the intro waits for it.
        func billingTimedOut() -> State {
            var next = self
            next.hasBillingAnswer = true

            return next
        }

        func purchaseStarted() -> State {
            var next = self
            next.purchaseInFlight = true

            return next
        }

        /// Cancelled or failed. A pending purchase keeps waiting.
        func purchaseEnded() -> State {
            var next = self
            next.purchaseInFlight = next.stored.pendingSince != nil

            return next
        }

        func introShown() -> State {
            var next = self
            next.stored.introShown = true

            return next
        }

        /// The end screen is answered with ads.
        func settled() -> State {
            var next = self
            next.stored.settled = true
            next.phase = .none

            return next
        }
    }

    static let days = 7
    static let day: TimeInterval = 24 * 60 * 60
    static let length: TimeInterval = TimeInterval(days) * day

    /// How long a purchase waiting for approval keeps the end screen away. Ask to Buy requests
    /// expire after a day, and a declined one is never reported.
    static let pendingLength: TimeInterval = day

    /// Seconds since 1970, now.
    let clock: () -> TimeInterval

    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.clock = clock
    }

    /// Who gets the trial: a build that sells the pass, to someone who does not hold Pro. Every
    /// country.
    static func isEligible(sellsPass: Bool, holdsPro: Bool) -> Bool {
        sellsPass && !holdsPro
    }

    /// Starts the trial at the first eligible launch. A clock set back before the start of a
    /// running trial moves the start to now, so it cannot run longer than seven days from the
    /// correction. An ended trial stays ended.
    func atLaunch(_ stored: Stored, sellsPass: Bool, holdsPro: Bool) -> State {
        let now = clock()

        var next = stored
        if holdsPro {
            next.settled = true
            next.pendingSince = nil
        }
        var startedNow = false

        if let startedAt = next.startedAt {
            if now < startedAt, !next.ended {
                next.startedAt = now
            }
        } else if !next.settled, Self.isEligible(sellsPass: sellsPass, holdsPro: holdsPro) {
            next.startedAt = now
            startedNow = true
        }

        let phase = phase(of: next, at: now)
        if phase == .ended {
            next.ended = true
        }

        // an approval that never came lets the end screen back
        if let pendingSince = next.pendingSince, !(pendingSince...pendingSince + Self.pendingLength).contains(now) {
            next.pendingSince = nil
        }

        return State(
            stored: next, phase: phase, holdsPro: holdsPro, hasBillingAnswer: false, startedNow: startedNow,
            purchaseInFlight: next.pendingSince != nil)
    }

    /// The purchase waits for approval: the end screen stays away until it completes, or a day.
    func purchasePending(_ state: State) -> State {
        var next = state
        next.stored.pendingSince = clock()
        next.purchaseInFlight = true

        return next
    }

    /// The days left, rounded up: 7 at the start and 1 during the last day, and after it.
    func daysLeft(startedAt: TimeInterval) -> Int {
        let left = startedAt + Self.length - clock()

        return min(max(Int((left / Self.day).rounded(.up)), 1), Self.days)
    }

    private func phase(of stored: Stored, at now: TimeInterval) -> Phase {
        guard let startedAt = stored.startedAt, !stored.settled else { return .none }

        if stored.ended {
            return .ended
        }

        return now - startedAt < Self.length ? .running : .ended
    }
}
