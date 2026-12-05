import UIKit

/// The way back to the consent choice, which GDPR Art. 7(3) and the TCF require.
enum AdPrivacy {

    /// Brings consent up to date so ``optionsAvailable`` can answer. Reports on the main queue
    /// whether Google answered.
    static func refresh(completion: @escaping (Bool) -> Void) {
        ConsentManager.manager.refresh(completion: completion)
    }

    /// False where no message is configured: nothing to show, so no entry point either.
    static var optionsAvailable: Bool {
        ConsentManager.manager.privacyOptionsRequired
    }

    /// Reports whether the form showed.
    static func presentOptions(from viewController: UIViewController, completion: @escaping (Bool) -> Void) {
        ConsentManager.manager.presentPrivacyOptions(from: viewController, completion: completion)
    }

    /// The consent form if no answer is on file, then the iOS tracking prompt as before a banner.
    /// For a user who picked ads with no document open.
    static func gatherConsent(from viewController: UIViewController, completion: @escaping () -> Void) {
        ConsentManager.manager.gatherConsentAndTracking(from: viewController) { _ in completion() }
    }

    /// Whether a consent request, a form or the tracking prompt is underway: a form may be up.
    static var isBusy: Bool {
        ConsentManager.manager.isBusy
    }

    /// Whether the consent form or the tracking prompt was in front of the user at this launch.
    static var askedThisLaunch: Bool {
        ConsentManager.manager.askedThisLaunch
    }

    /// Runs `block` once nothing is underway.
    static func whenIdle(_ block: @escaping () -> Void) {
        ConsentManager.manager.whenIdle(block)
    }
}
