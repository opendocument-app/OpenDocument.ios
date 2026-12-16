/*
See LICENSE folder for this sample’s licensing information.

Abstract:
Gathers advertising consent through Google's User Messaging Platform.
*/

import AppTrackingTransparency
import UIKit
import UserMessagingPlatform

/// Gathers Lite ad consent through UMP using AdMob region settings. One consent request or form at a
/// time: the others wait their turn.
final class ConsentManager {

    static let manager = ConsentManager()

    /// One step with Google: it calls its argument once it is done.
    private typealias Step = (@escaping () -> Void) -> Void

    private var steps: [Step] = []
    private var running = false
    private var idleWaiters: [() -> Void] = []

    private init() {}

    /// Whether a consent request, a form or the tracking prompt is underway or waiting.
    var isBusy: Bool { running || !steps.isEmpty }

    /// Runs `block` on main once nothing is underway: at once if nothing is.
    func whenIdle(_ block: @escaping () -> Void) {
        guard isBusy else {
            block()
            return
        }

        idleWaiters.append(block)
    }

    private func enqueue(_ step: @escaping Step) {
        steps.append(step)
        runNext()
    }

    private func runNext() {
        guard !running else { return }

        guard !steps.isEmpty else {
            let waiters = idleWaiters
            idleWaiters = []
            waiters.forEach { $0() }
            return
        }

        running = true
        let step = steps.removeFirst()
        step {
            DispatchQueue.main.async {
                self.running = false
                self.runNext()
            }
        }
    }

    /// The consent form where one is required, then the iOS tracking prompt where the answer allows
    /// the advertising identifier. Reports canRequestAds on main.
    func gatherConsentAndTracking(from viewController: UIViewController, completion: @escaping (Bool) -> Void) {
        enqueue { done in
            self.gatherConsent(from: viewController) { canRequestAds in
                // no answer on file - the form failed, or a first launch offline. Not refusal: "do
                // not consent" is an answer and leaves this true. Without the identifier, limited
                // ads, which Google selects server-side, leave nothing for ATT to govern
                guard canRequestAds, self.adsMayUseAdvertisingIdentifier else {
                    completion(canRequestAds)
                    done()
                    return
                }

                // ATT is no substitute for consent under the EU rules, so it follows the form
                if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
                    self.askedThisLaunch = true
                }
                ATTrackingManager.requestTrackingAuthorization { _ in
                    DispatchQueue.main.async {
                        completion(true)
                        done()
                    }
                }
            }
        }
    }

    /// Refresh the session consent cache without presenting a form. Reports on main whether Google
    /// answered.
    func refresh(completion: @escaping (Bool) -> Void) {
        enqueue { done in
            self.requestUpdate { updated in
                DispatchQueue.main.async {
                    completion(updated)
                    done()
                }
            }
        }
    }

    /// Refresh consent and present a form when required.
    /// Reports canRequestAds on main; cached consent survives refresh failures.
    private func gatherConsent(from viewController: UIViewController, completion: @escaping (Bool) -> Void) {
        requestUpdate { updated in
            guard updated else {
                self.finish(completion)
                return
            }

            if ConsentInformation.shared.consentStatus == .required {
                self.askedThisLaunch = true
            }

            ConsentForm.loadAndPresentIfRequired(from: viewController) { formError in
                if let formError = formError {
                    CrashManager.shared.log("consent form failed: \(formError.localizedDescription)")
                }

                self.finish(completion)
            }
        }
    }

    /// Whether the consent form or the tracking prompt was put in front of the user at this launch.
    private(set) var askedThisLaunch = false

    /// Whether TCF purpose 1 (device storage) allows the advertising identifier.
    /// True when no TCF consent is stored.
    var adsMayUseAdvertisingIdentifier: Bool {
        guard let purposeConsents = UserDefaults.standard.string(forKey: "IABTCF_PurposeConsents") else {
            return true
        }

        return purposeConsents.first == "1"
    }

    /// Whether this user has a consent choice worth reopening. False where no message is
    /// configured: nothing to show, so no entry point either.
    var privacyOptionsRequired: Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    /// Present privacy choices on user request. Reports on main whether the form showed.
    func presentPrivacyOptions(from viewController: UIViewController, completion: @escaping (Bool) -> Void) {
        enqueue { done in
            ConsentForm.presentPrivacyOptionsForm(from: viewController) { formError in
                if let formError = formError {
                    CrashManager.shared.log("privacy options form failed: \(formError.localizedDescription)")
                }

                DispatchQueue.main.async {
                    if formError == nil { self.askedThisLaunch = true }
                    completion(formError == nil)
                    done()
                }
            }
        }
    }

    /// Reports whether the update succeeded; a failure is logged, never treated as a refusal.
    private func requestUpdate(_ completion: @escaping (Bool) -> Void) {
        let parameters = RequestParameters()
        parameters.isTaggedForUnderAgeOfConsent = false

        ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { requestError in
            if let requestError = requestError {
                // offline is the mundane case, timing out against fundingchoicesmessages.google.com
                CrashManager.shared.log("consent info update failed: \(requestError.localizedDescription)")

                completion(false)
                return
            }

            completion(true)
        }
    }

    private func finish(_ completion: @escaping (Bool) -> Void) {
        let canRequestAds = ConsentInformation.shared.canRequestAds

        if !canRequestAds {
            CrashManager.shared.log("no consent gathered; not requesting an ad")
        }

        DispatchQueue.main.async {
            completion(canRequestAds)
        }
    }
}
