import Foundation

/// The free app's Pro trial in this session: what ``ProTrial`` decides, kept on the device, and
/// the App Store's answer. Lite only. The phase is read at launch, when the app comes back with no
/// document open, and when a document opens or closes.
final class Trial {

    static let shared = Trial()

    /// Posted on the main thread when a trial screen may have become due or gone: the App Store
    /// answered or took long, a purchase ended, the end screen was answered, or the phase was read
    /// again.
    static let didChange = Notification.Name("TrialDidChange")

    private let trial: ProTrial
    private let defaults: UserDefaults

    /// Whether this build runs the trial: Lite, outside a screenshot run.
    private let offered: Bool

    /// Whether the yearly pass is active, as last reported.
    private let holdsPass: () -> Bool

    /// How long the intro waits for the App Store's answer on the pass.
    private let billingTimeout: TimeInterval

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

    private enum Key {
        static let startedAt = "trialStartedAt"
        static let settled = "trialSettled"
        static let introShown = "trialIntroShown"
        static let ended = "trialEnded"
        static let pendingSince = "trialPassPendingSince"
    }

    init(
        defaults: UserDefaults = .standard, clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        offered: Bool = Features.withAds && ScreenshotMode.screen == nil,
        holdsPass: @escaping () -> Bool = { Pass.shared.isActive }, billingTimeout: TimeInterval = 3
    ) {
        self.defaults = defaults
        self.trial = ProTrial(clock: clock)
        self.offered = offered
        self.holdsPass = holdsPass
        self.billingTimeout = billingTimeout
    }

    deinit {
        timeout?.cancel()

        if let passObserver {
            NotificationCenter.default.removeObserver(passObserver)
        }
    }

    /// At launch, before anything reads `Features`, and before ``Pass/start()`` answers.
    func start() {
        guard offered, state == nil else { return }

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
        DispatchQueue.main.asyncAfter(deadline: .now() + billingTimeout, execute: work)
    }

    /// Reads the phase again. Only where no document is open: the trial never ends under one.
    func refresh(notifying: Bool = true) {
        guard let previous = state else { return }

        read()

        if previous.hasBillingAnswer {
            update(notifying: false) { $0.billingAnswered(holdsPro: self.holdsPass()) }
        }
        // Preserve only an open purchase sheet. A pending approval was rechecked by read(),
        // and may have expired or been granted since the previous state.
        if previous.purchaseInFlight, previous.stored.pendingSince == nil, !holdsPass() {
            update(notifying: false) { $0.purchaseStarted() }
        }

        if notifying {
            changed()
        }
    }

    private func read() {
        let stored = ProTrial.Stored(
            startedAt: defaults.object(forKey: Key.startedAt) == nil ? nil : defaults.double(forKey: Key.startedAt),
            settled: defaults.bool(forKey: Key.settled),
            introShown: defaults.bool(forKey: Key.introShown), ended: defaults.bool(forKey: Key.ended),
            pendingSince: defaults.object(forKey: Key.pendingSince) == nil
                ? nil : defaults.double(forKey: Key.pendingSince))

        // the pass is the one purchase Lite sells: it never sold an ad removal of its own
        let next = trial.atLaunch(stored, sellsPass: offered, holdsPro: holdsPass())

        save(next.stored)
        state = next

        if next.startedNow {
            AnalyticsManager.shared.report("trial_started")
        }
    }

    private func save(_ stored: ProTrial.Stored) {
        if let startedAt = stored.startedAt {
            defaults.set(startedAt, forKey: Key.startedAt)
        } else {
            defaults.removeObject(forKey: Key.startedAt)
        }
        defaults.set(stored.settled, forKey: Key.settled)
        defaults.set(stored.introShown, forKey: Key.introShown)
        defaults.set(stored.ended, forKey: Key.ended)
        if let pendingSince = stored.pendingSince {
            defaults.set(pendingSince, forKey: Key.pendingSince)
        } else {
            defaults.removeObject(forKey: Key.pendingSince)
        }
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

        let active = holdsPass()
        update { $0.billingAnswered(holdsPro: active) }
    }

    // MARK: - what the app asks

    /// Pro tools on: the trial runs in this session.
    var unlocksPro: Bool { state?.unlocked ?? false }

    /// The trial, or its end screen unanswered: no banner and no call to Google.
    var holdsAds: Bool { state?.adsHeld ?? false }

    /// The days left while the trial runs, rounded up; nil otherwise or with the pass.
    var daysLeft: Int? {
        guard let state, state.phase == .running, !holdsPass(), let startedAt = state.stored.startedAt else {
            return nil
        }

        return trial.daysLeft(startedAt: startedAt)
    }

    /// Whether the start screen is due: the trial runs, the App Store answered, and it was never
    /// closed.
    var isIntroDue: Bool { state?.introDue == true && !holdsPass() }

    func setIntroShown() {
        update { $0.introShown() }
    }

    /// Whether the end screen is due: the trial is over and the user has not chosen yet.
    var isEndDue: Bool { state?.endDue == true && !holdsPass() }

    /// Whether one of the trial's screens is due or about to be: nothing else should ask then.
    var isScreenPending: Bool {
        guard let state, !holdsPass() else { return false }

        return (state.phase == .running && !state.stored.introShown) || state.endDue
    }

    /// From the tap on subscribe until the App Store answers on it. The end screen waits meanwhile,
    /// so a purchase in progress does not bring it back.
    var purchaseInFlight: Bool { state?.purchaseInFlight ?? false }

    func purchaseStarted() {
        update(notifying: false) { $0.purchaseStarted() }
    }

    /// Cancelled or failed: the end screen may come back.
    func purchaseEnded() {
        update { $0.purchaseEnded() }
    }

    /// Waiting for approval, as Ask to Buy does: the end screen stays away until the pass arrives,
    /// or for a day.
    func purchasePending() {
        update { self.trial.purchasePending($0) }
    }

    /// Counts the end screen once per launch.
    func reportEndShown() {
        guard !endReported else { return }
        endReported = true

        AnalyticsManager.shared.report("trial_end_shown")
    }

    /// The end screen is answered with ads, and the app is what the entitlement says from now on.
    func settle() {
        update { $0.settled() }
    }

    // MARK: - the counter's words

    /// "Pro trial: 5 days left", in the reader's menu, on the purchase sheet and for VoiceOver.
    static func counter(days: Int) -> String {
        plural("trial_counter", fallback: "Pro trial: %d days left", days)
    }

    /// "Pro · 5 days", the edit strip's capsule.
    static func badge(days: Int) -> String {
        plural("tool_pro_badge_trial", fallback: "Pro · %d days", days)
    }

    /// Plural rules from Localizable.stringsdict, English where the reader's language has none yet:
    /// a missing key would show as the key itself.
    private static func plural(_ key: String, fallback: String, _ count: Int) -> String {
        let missing = "\u{0}"
        var format = NSLocalizedString(key, value: missing, comment: "")

        if format == missing {
            let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
            format = english?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
        }

        return String.localizedStringWithFormat(format, count)
    }
}
