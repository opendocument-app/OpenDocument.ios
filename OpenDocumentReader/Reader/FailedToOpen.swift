import UIKit

/// What to say about a file that did not open.
enum FailedToOpen {
    /// odrcore does not read this format at all.
    case unsupported
    /// A locked file that no password opens.
    case locked
    /// odrcore took it and it still did not appear.
    case broken
    /// Only its unsaved changes were left, and they cannot be read.
    case notRestored

    var message: String {
        switch self {
        case .unsupported: return NSLocalizedString("toast_error_illegal_file_reopen", comment: "")
        case .locked: return NSLocalizedString("toast_error_password_protected", comment: "")
        case .broken: return NSLocalizedString("dialog_broken_file", comment: "")
        case .notRestored: return NSLocalizedString("checkpoint_gone", comment: "")
        }
    }

    var title: String? {
        self == .notRestored ? nil : NSLocalizedString("dialog_broken_file_title", comment: "")
    }

    /// Only a file odrcore accepted and then could not show is ours to hear about.
    var offersContact: Bool { self == .broken }
}

extension UIViewController {

    /// Says why a file did not open, and offers the way to tell us where that helps.
    func presentFailure(_ outcome: FailedToOpen) {
        let alert = UIAlertController(
            title: outcome.title,
            message: outcome.message,
            preferredStyle: .alert)

        if outcome.offersContact {
            alert.addAction(
                UIAlertAction(
                    title: NSLocalizedString("action_contact", comment: ""), style: .default,
                    handler: { [weak self] _ in
                        Self.contactSupport()
                        (self as? DocumentBrowserViewController)?.showTrialScreenIfDue()
                    }))
        }

        // the trial's screens waited for the message
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .cancel) { [weak self] _ in
                (self as? DocumentBrowserViewController)?.showTrialScreenIfDue()
            })

        present(alert, animated: true)

        if outcome.offersContact {
            AnalyticsManager.shared.report("contact_offer")
        }
    }

    private static func contactSupport() {
        AnalyticsManager.shared.report("contact_tapped")

        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = Constants.supportEmail
        mail.queryItems = [URLQueryItem(name: "subject", value: "OpenDocument Reader")]

        guard let url = mail.url else { return }

        UIApplication.shared.open(url)
    }
}
