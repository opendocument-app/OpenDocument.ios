import Foundation

/// The free app's Pro trial in this session: what ``ProTrial`` decides, kept on the device, and
/// the App Store's answer. Lite only. The phase is read at launch, and again when the app comes
/// back with no document open.
final class Trial {

    static let shared = Trial()

    /// Posted on the main thread when a trial screen may have become due or gone: the App Store
    /// answered or took long, a purchase ended, or the phase was read again.
    static let didChange = Notification.Name("TrialDidChange")

    /// How long the intro waits for the App Store's answer on the pass.
    private static let billingTimeout: TimeInterval = 3

    private let trial = ProTrial()

    private let lock = NSLock()
    private var current: ProTrial.State?

    /// Nil without a trial: the paid app, a screenshot run, or before ``start()``. Read from any
    /// thread, because `Features` is.
    private var state: ProTrial.State? {
        get {
            lock.lock()
            defer { lock.unlock() }

            return current
        }
        set {
            lock.lock()
            current = newValue
            lock.unlock()
        }
    }

    private var timeout: DispatchWorkItem?
    private var passObserver: NSObjectProtocol?

    /// Whether the end screen was counted in this launch.
    private var endReported = false

    /// From the tap on subscribe until the App Store answers on it. The end screen waits meanwhile,
    /// so a purchase in progress does not bring it back.
    var purchaseInFlight = false {
        didSet {
            if oldValue, !purchaseInFlight {
                changed()
            }
        }
    }

    private enum Key {
        static let startedAt = "trialStartedAt"
        static let settled = "trialSettled"
        static let introShown = "trialIntroShown"
    }

    private init() {}

    /// At launch, before anything reads `Features`, and before ``Pass/start()`` answers.
    func start() {
        guard Features.withAds, ScreenshotMode.screen == nil, state == nil else { return }

        read()

        passObserver = NotificationCenter.default.addObserver(
            forName: Pass.didRefresh, object: nil, queue: .main
        ) { [weak self] _ in
            self?.billingAnswered()
        }

        // the intro waits for the App Store, but not for ever
        let work = DispatchWorkItem { [weak self] in
            self?.update { $0.billingTimedOut() }
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.billingTimeout, execute: work)
    }

    /// Reads the phase again. Only where no document is open: the trial never ends under one.
    func refresh(notifying: Bool = true) {
        guard let previous = state else { return }

        read()

        if previous.billingAnswered {
            update(notifying: false) {
                $0.billingAnswered(holdsPro: Pass.shared.isActive, adFree: Pass.shared.isActive)
            }
        }

        if notifying {
            changed()
        }
    }

    private func read() {
        let defaults = UserDefaults.standard
        let stored = ProTrial.Stored(
            startedAt: defaults.object(forKey: Key.startedAt) == nil ? nil : defaults.double(forKey: Key.startedAt),
            settled: defaults.bool(forKey: Key.settled),
            introShown: defaults.bool(forKey: Key.introShown))

        // the pass is the one purchase Lite sells, and it takes the ads away too
        let holdsPro = Pass.shared.isActive
        let next = trial.atLaunch(stored, sellsPass: Features.withAds, holdsPro: holdsPro, adFree: holdsPro)

        save(next.stored)
        state = next

        if next.startedNow {
            AnalyticsManager.shared.report("trial_started")
        }
    }

    private func save(_ stored: ProTrial.Stored) {
        let defaults = UserDefaults.standard

        if let startedAt = stored.startedAt {
            defaults.set(startedAt, forKey: Key.startedAt)
        } else {
            defaults.removeObject(forKey: Key.startedAt)
        }
        defaults.set(stored.settled, forKey: Key.settled)
        defaults.set(stored.introShown, forKey: Key.introShown)
    }

    private func update(notifying: Bool = true, _ change: (ProTrial.State) -> ProTrial.State) {
        guard let state else { return }

        let next = change(state)
        save(next.stored)
        self.state = next

        if notifying {
            changed()
        }
    }

    private func changed() {
        NotificationCenter.default.post(name: Trial.didChange, object: self)
    }

    /// Pro answers the end screen too, and a pass that lapses later brings today's ads back.
    private func billingAnswered() {
        timeout?.cancel()

        let active = Pass.shared.isActive
        update { $0.billingAnswered(holdsPro: active, adFree: active) }
    }

    // MARK: - what the app asks

    /// Pro tools on: the trial runs in this session.
    var unlocksPro: Bool { state?.unlocked ?? false }

    /// The trial, or its end screen unanswered: no banner and no call to Google.
    var holdsAds: Bool { state?.adsHeld ?? false }

    /// The days left while the trial runs, rounded up; nil otherwise or with the pass.
    var daysLeft: Int? {
        guard let state, state.phase == .running, !Pass.shared.isActive,
            let startedAt = state.stored.startedAt
        else { return nil }

        return trial.daysLeft(startedAt: startedAt)
    }

    /// Whether the start screen is due: the trial runs, the App Store answered, and it was never
    /// closed.
    var isIntroDue: Bool { state?.introDue == true && !Pass.shared.isActive }

    func setIntroShown() {
        update { $0.introShown() }
    }

    /// Whether the end screen is due: the trial is over and the user has not chosen yet.
    var isEndDue: Bool { state?.endDue == true && !Pass.shared.isActive && !purchaseInFlight }

    /// Whether the end screen offers ads: not to an ad-free purchase, which closes it instead.
    var endOffersAds: Bool { state?.endShowsAdsButton ?? true }

    /// Counts the end screen once per launch.
    func reportEndShown() {
        guard !endReported else { return }
        endReported = true

        AnalyticsManager.shared.report("trial_end_shown")
    }

    /// The end screen is answered, and the app is what the entitlement says from now on.
    func settle() {
        update { $0.settled() }
    }

    // MARK: - the counter's words

    /// "Pro trial: 5 days left", in the reader's menu, on the purchase sheet and for VoiceOver.
    static func counter(days: Int) -> String {
        let format =
            days == 1
            ? NSLocalizedString("trial_counter_one", value: "Pro trial: %d day left", comment: "")
            : NSLocalizedString("trial_counter_other", value: "Pro trial: %d days left", comment: "")

        return String(format: format, days)
    }

    /// "Pro · 5 days", the edit strip's capsule.
    static func badge(days: Int) -> String {
        let format =
            days == 1
            ? NSLocalizedString("tool_pro_badge_trial_one", value: "Pro · %d day", comment: "")
            : NSLocalizedString("tool_pro_badge_trial_other", value: "Pro · %d days", comment: "")

        return String(format: format, days)
    }
}
