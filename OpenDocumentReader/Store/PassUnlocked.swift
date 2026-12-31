import Foundation

/// The pass came, bought just now or restored: what ``Pass/didUnlock`` says, and what to tell.
struct PassUnlocked {

    private let isPurchase: Bool

    init(_ notification: Notification) {
        isPurchase = notification.userInfo?["purchased"] as? Bool ?? false
    }

    /// Says thank you, or that it is restored; in an edit, that the tools come after it.
    func message(whileEditing: Bool) -> String {
        switch (isPurchase, whileEditing) {
        case (true, true): return NSLocalizedString("pass_unlocked_editing", comment: "")
        case (true, false): return NSLocalizedString("pass_unlocked", comment: "")
        case (false, true): return NSLocalizedString("pass_restored_editing", comment: "")
        case (false, false): return NSLocalizedString("pass_restored", comment: "")
        }
    }

    func report() {
        AnalyticsManager.shared.report(isPurchase ? "pass_unlocked" : "pass_restored")
    }
}
