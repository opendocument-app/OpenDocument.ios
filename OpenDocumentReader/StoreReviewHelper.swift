import StoreKit
import UIKit

/// Asks for a rating at a quiet moment: back in the browser after reading, once three documents
/// were read since the last ask, at most once a version and 30 days apart. Whether the prompt shows
/// is the system's call (at most three times a year), and it never says; an ask it swallows still
/// counts. OpenDocument.droid asks at the same moment (ReviewInvitation).
enum StoreReviewHelper {

    enum UserDefaultsKeys {
        /// Launches; What's new tells an update from a new install by it.
        static let APP_OPENED_COUNT = "APP_OPENED_COUNT"
        static let documentsRead = "reviewDocumentsRead"
        static let askedAfterReading = "reviewAskedAfterReading"
        static let askedAt = "reviewAskedAt"
        static let askedVersion = "reviewAskedVersion"
    }

    static let documentsBeforeAsk = 3
    static let secondsBetweenAsks: TimeInterval = 30 * 24 * 60 * 60

    static func incrementAppOpenedCount(defaults: UserDefaults = .standard) {
        let key = UserDefaultsKeys.APP_OPENED_COUNT

        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
    }

    static func noteDocumentRead(defaults: UserDefaults = .standard) {
        let key = UserDefaultsKeys.documentsRead

        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
    }

    /// The decision alone, without asking.
    static func isEarned(
        defaults: UserDefaults = .standard, now: Date = Date(), version: String = currentVersion
    ) -> Bool {
        let read = defaults.integer(forKey: UserDefaultsKeys.documentsRead)
        guard read - defaults.integer(forKey: UserDefaultsKeys.askedAfterReading) >= documentsBeforeAsk else {
            return false
        }

        guard defaults.string(forKey: UserDefaultsKeys.askedVersion) != version else { return false }

        guard let askedAt = defaults.object(forKey: UserDefaultsKeys.askedAt) as? Date else { return true }

        // a clock set back reads as no time passed, which only delays the ask
        return now.timeIntervalSince(askedAt) >= secondsBetweenAsks
    }

    /// Written when the request goes to the system, not when it shows: a swallowed ask is the
    /// cheaper mistake.
    static func recordAsk(defaults: UserDefaults = .standard, now: Date = Date(), version: String = currentVersion) {
        defaults.set(
            defaults.integer(forKey: UserDefaultsKeys.documentsRead), forKey: UserDefaultsKeys.askedAfterReading)
        defaults.set(now, forKey: UserDefaultsKeys.askedAt)
        defaults.set(version, forKey: UserDefaultsKeys.askedVersion)
    }

    /// A trial screen or What's new already asked for attention, even if it has since closed.
    static var deferredThisLaunch = false

    /// The caller makes sure nothing else is on screen or due.
    static func askIfEarned() {
        guard !deferredThisLaunch, isEarned(),
            let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive })
                as? UIWindowScene
        else { return }

        recordAsk()
        // the names OpenDocument.droid uses for the same two moments
        AnalyticsManager.shared.report("in_app_review_eligible")
        AnalyticsManager.shared.report("in_app_review_start")

        SKStoreReviewController.requestReview(in: scene)
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
