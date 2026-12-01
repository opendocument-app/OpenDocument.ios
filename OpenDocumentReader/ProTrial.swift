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

    /// What the device keeps. `startedAt` is nil before the trial has started.
    struct Stored: Equatable {
        var startedAt: TimeInterval?
        var settled: Bool
        var introShown: Bool

        static let nothing = Stored(startedAt: nil, settled: false, introShown: false)
    }

    /// Where the trial stands in this session.
    struct State: Equatable {
        var stored: Stored
        var phase: Phase
        var holdsPro: Bool
        var adFree: Bool
        /// Whether the App Store has answered, or was waited for long enough.
        var billingAnswered: Bool
        /// Whether this launch started the trial.
        var startedNow: Bool

        /// No banner and no call to Google.
        var adsHeld: Bool { phase != .none }

        var unlocked: Bool { holdsPro || phase == .running }

        /// Not before the App Store answered: a reinstall by a buyer would see it for nothing.
        var introDue: Bool { phase == .running && !holdsPro && !stored.introShown && billingAnswered }

        var endDue: Bool { phase == .ended && !holdsPro }

        /// An ad-free purchase has no ads to choose, and closes the end screen instead.
        var endShowsAdsButton: Bool { !adFree }

        /// Pro answers the end screen too; the phase stays for the session.
        func billingAnswered(holdsPro: Bool, adFree: Bool) -> State {
            var next = self
            if holdsPro {
                next.stored.settled = true
            }
            next.holdsPro = holdsPro
            next.adFree = adFree
            next.billingAnswered = true

            return next
        }

        /// The App Store did not answer in time. Only the intro waits for it.
        func billingTimedOut() -> State {
            var next = self
            next.billingAnswered = true

            return next
        }

        func introShown() -> State {
            var next = self
            next.stored.introShown = true

            return next
        }

        /// The end screen is answered: ads, or close.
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

    /// Starts the trial at the first eligible launch. A clock set back before the start moves the
    /// start to now, so the trial cannot run longer than seven days from the correction.
    func atLaunch(_ stored: Stored, sellsPass: Bool, holdsPro: Bool, adFree: Bool) -> State {
        let now = clock()

        var next = stored
        if holdsPro {
            next.settled = true
        }
        var startedNow = false

        if let startedAt = next.startedAt {
            if now < startedAt {
                next.startedAt = now
            }
        } else if !next.settled, Self.isEligible(sellsPass: sellsPass, holdsPro: holdsPro) {
            next.startedAt = now
            startedNow = true
        }

        return State(
            stored: next, phase: phase(of: next, at: now), holdsPro: holdsPro, adFree: adFree, billingAnswered: false,
            startedNow: startedNow)
    }

    /// The days left, rounded up: 7 at the start and 1 during the last day, and after it.
    func daysLeft(startedAt: TimeInterval) -> Int {
        let left = startedAt + Self.length - clock()

        return min(max(Int((left / Self.day).rounded(.up)), 1), Self.days)
    }

    private func phase(of stored: Stored, at now: TimeInterval) -> Phase {
        guard let startedAt = stored.startedAt, !stored.settled else { return .none }

        return now - startedAt < Self.length ? .running : .ended
    }
}
