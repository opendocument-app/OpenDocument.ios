/*
 See LICENSE folder for this sample’s licensing information.

 Abstract:
 A document browser view controller subclass that implements methods for creating, opening, and importing documents.
 */

import StoreKit
import UIKit

class DocumentBrowserViewController: UIDocumentBrowserViewController, UIDocumentBrowserViewControllerDelegate,
    SKStoreProductViewControllerDelegate
{

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self

        // Apple's Create Document entry, which New's sheet answers
        allowsDocumentCreation = !NewDocumentSheet.kinds.isEmpty
        allowsPickingMultipleItems = false

        NotificationCenter.default.addObserver(
            self, selector: #selector(passUnlocked(_:)), name: Pass.didUnlock, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(trialChanged), name: Trial.didChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification,
            object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // before anything that depends on how often the app has been opened:
        // a screenshot run wants one screen and nothing over it
        if let screen = ScreenshotMode.screen {
            showForScreenshot(screen)

            return
        }

        updateBarButtons()
        refreshPrivacyButton()

        showTrialScreenIfDue()

        // one screen by itself per launch: a trial screen, else What's new, else the review request
        if !showWhatsNewIfDue(), !Trial.shared.isScreenPending {
            StoreReviewHelper.checkAndAskForReview()
        }
    }

    /// Whether What's new may still show at this launch, which it does only from the icon.
    private static var whatsNewWaiting = true

    /// What's new over the browser, at the first sight of it in a launch from the icon. A
    /// document, a consent form or a trial screen goes first, and the pages wait for the next
    /// launch.
    private func showWhatsNewIfDue() -> Bool {
        guard Self.whatsNewWaiting, ScreenshotMode.screen == nil else { return false }
        Self.whatsNewWaiting = false

        guard !isOpeningDocument, presentedViewController == nil, !AdPrivacy.isBusy,
            !Trial.shared.isScreenPending
        else { return false }

        return WhatsNewViewController.presentIfDue(from: self)
    }

    /// Stage each screenshot once, even if the browser reappears.
    private var isShowingScreenshot = false

    private func showForScreenshot(_ screen: ScreenshotMode.Screen) {
        guard !isShowingScreenshot else { return }
        isShowingScreenshot = true

        // Reveal the samples to populate Recents before capturing the browser.
        guard screen != .browser else {
            reveal(ScreenshotMode.browserDocuments) { [weak self] in
                guard let self else { return }

                ScreenshotMode.markReady(self.view)
            }

            return
        }

        // nothing on a missing sample, so the test fails waiting for a document
        // rather than photographing the browser
        guard let document = ScreenshotMode.document(for: screen) else { return }

        presentDocument(at: document)
    }

    /// Reveals each document in turn, one after the previous has landed, and
    /// then says so. One call per document because revealing takes one URL.
    private func reveal(_ documents: [URL], then finish: @escaping () -> Void) {
        guard let next = documents.first else {
            finish()

            return
        }

        revealDocument(at: next, importIfNeeded: false) { [weak self] _, _ in
            self?.reveal(Array(documents.dropFirst()), then: finish)
        }
    }

    // MARK: - Support

    /// Shown once consent has been refreshed. It stays after the pass: withdrawal outlives the ads.
    private var showsPrivacyButton = false

    /// "Support the app" in Lite until the pass is active, where it is seen without a menu, and
    /// the privacy options.
    private func updateBarButtons() {
        var items: [UIBarButtonItem] = []

        if Pass.shared.offersSupport {
            // a glyph: with a title, iOS 26 folds it into the overflow menu, where it is not seen
            let support = UIBarButtonItem(
                image: UIImage(systemName: "heart"), style: .plain, target: self,
                action: #selector(showSupport(_:)))
            support.accessibilityLabel = NSLocalizedString("menu_support", comment: "")

            // during the trial VoiceOver counts the days left. The browser's bar draws no badge,
            // so the reader's menu and the edit strip show the count
            if let days = Trial.shared.daysLeft {
                support.accessibilityLabel = Trial.counter(days: days)
            }

            items.append(support)
        }

        if showsPrivacyButton {
            items.append(
                UIBarButtonItem(
                    title: NSLocalizedString("privacy", value: "Privacy", comment: ""), style: .plain, target: self,
                    action: #selector(showPrivacyOptions(_:))))
        }

        additionalTrailingNavigationBarButtonItems = items
    }

    @objc private func showSupport(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("landing_support")

        PassViewController.present(from: self, feature: nil) { [weak self] in
            self?.openProOnAppStore()
        }
    }

    /// The Pro app's page, over the browser.
    private func openProOnAppStore() {
        AnalyticsManager.shared.report(AnalyticsConstants.eventAddToCart)

        let store = SKStoreProductViewController()
        store.delegate = self
        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: Constants.proAppStoreId]) {
            loaded, error in
            if let error {
                CrashManager.shared.log(error)
            }

            DispatchQueue.main.async {
                guard loaded else {
                    // the end screen was answered with nothing, so it comes back
                    self.showTrialScreenIfDue()

                    return
                }

                self.present(store, animated: true)
            }
        }
    }

    func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
        // "Pay once" on the end screen leaves it unanswered, so it comes back
        viewController.dismiss(animated: true) { [weak self] in
            self?.showTrialScreenIfDue()
        }
    }

    // MARK: - Pro trial

    /// Another app handed over a document, which has not reached ``presentDocument(at:)`` yet.
    static var documentRequested = false

    /// The reader on its way up: from ``presentDocument(at:)`` until it is presented, or failed.
    private var openingReader: DocumentViewController?

    /// The trial's screens wait for the reader instead.
    private var isOpeningDocument: Bool {
        Self.documentRequested || openingReader != nil
    }

    /// Whether ads were held when the trial was last heard of.
    private var heldAds = Trial.shared.holdsAds

    /// The App Store answered, the trial was read again, or a purchase ended.
    @objc private func trialChanged() {
        // the pass answers both screens, over the browser or over a document
        let top =
            (presentedViewController as? DocumentViewController)?.presentedViewController ?? presentedViewController
        if let sheet = top as? PassViewController, sheet.isTrialScreen, Pass.shared.isActive {
            sheet.dismiss(animated: true)
        }

        // ads are on now, and with them the consent update the trial held back. It waits for the
        // consent form the choice brings, if one is up
        if heldAds, !Trial.shared.holdsAds {
            refreshPrivacyButton()
        }
        heldAds = Trial.shared.holdsAds

        updateBarButtons()

        showTrialScreenIfDue()
    }

    /// The trial ends here rather than under an open document.
    @objc private func willEnterForeground() {
        if !(presentedViewController is DocumentViewController) {
            Trial.shared.refresh(notifying: false)
        }
    }

    /// Once a document handed over by another app has started opening, which the trial's screens
    /// then wait for. The counter moves on too.
    func sceneDidBecomeActive() {
        updateBarButtons()
        showTrialScreenIfDue()
    }

    /// The trial's start screen once, and its end screen until one of its answers is picked. Over
    /// the browser, or over a document once it has rendered and while it is not edited.
    func showTrialScreenIfDue() {
        guard Features.withAds, ScreenshotMode.screen == nil, !isOpeningDocument, view.window != nil,
            UIApplication.shared.applicationState != .background
        else { return }

        // a consent form or the tracking prompt may be up
        guard !AdPrivacy.isBusy else {
            AdPrivacy.whenIdle { [weak self] in
                self?.showTrialScreenIfDue()
            }

            return
        }

        let host: UIViewController
        if let reader = presentedViewController as? DocumentViewController {
            guard reader.isReadyForTrialScreen else { return }

            host = reader
        } else if presentedViewController == nil {
            host = self
        } else {
            return
        }

        let trial = Trial.shared
        if trial.isIntroDue {
            PassViewController.presentTrialStart(from: host)
        } else if trial.isEndDue {
            PassViewController.presentTrialEnd(from: host) { [weak self, weak host] in
                self?.chooseAds(on: host)
            }
        }
    }

    /// "Support us with ads": the consent form if no answer is on file, the tracking prompt, and
    /// the banner in its slot - at once in an open document, else with the next one.
    private func chooseAds(on host: UIViewController?) {
        Trial.shared.settle()

        if let reader = host as? DocumentViewController {
            reader.startAds()

            return
        }

        AdPrivacy.gatherConsent(from: self) {}
    }

    /// The button goes. The reader says thank you if one is open; otherwise the browser does.
    @objc private func passUnlocked(_ notification: Notification) {
        updateBarButtons()

        guard presentedViewController == nil || presentedViewController is PassViewController else { return }

        let purchased = notification.userInfo?["purchased"] as? Bool ?? false
        AnalyticsManager.shared.report(purchased ? "pass_unlocked" : "pass_restored")

        // the sheet goes away first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.presentedViewController == nil else { return }

            let alert = UIAlertController(
                title: nil, message: NSLocalizedString(purchased ? "pass_unlocked" : "pass_restored", comment: ""),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default))

            self.present(alert, animated: true)
        }
    }

    // MARK: - Privacy

    /// Refresh consent and expose privacy options in the browser toolbar.
    private func refreshPrivacyButton() {
        guard Features.withAds else { return }

        // the trial asks Google for nothing until the button is tapped
        if Trial.shared.holdsAds {
            showsPrivacyButton = true
            updateBarButtons()

            return
        }

        AdPrivacy.refresh { _ in
            self.showsPrivacyButton = true
            self.updateBarButtons()
        }
    }

    @objc private func showPrivacyOptions(_ sender: UIBarButtonItem) {
        let sheet = UIAlertController(
            title: NSLocalizedString("privacy", value: "Privacy", comment: ""), message: nil,
            preferredStyle: .actionSheet)

        // absent where UMP has no message configured, and so nothing to show. The trial has not
        // asked yet, so it asks on the tap
        if AdPrivacy.optionsAvailable || Trial.shared.holdsAds {
            sheet.addAction(
                UIAlertAction(
                    title: NSLocalizedString("privacy_ad_choices", value: "Ad privacy choices", comment: ""),
                    style: .default
                ) { _ in
                    self.showAdPrivacyChoices()
                })
        }

        sheet.addAction(
            UIAlertAction(
                title: NSLocalizedString("privacy_tracking", value: "Tracking permission", comment: ""), style: .default
            ) { _ in
                self.showTrackingPermissionHint()
            })

        sheet.addAction(
            UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel) { _ in
                self.showTrialScreenIfDue()
            })

        // an action sheet without this crashes on iPad, where it is a popover
        sheet.popoverPresentationController?.barButtonItem = sender

        present(sheet, animated: true)
    }

    /// The consent form's choices. During the trial Google is asked first, the tap being the reason.
    private func showAdPrivacyChoices() {
        let present = {
            AdPrivacy.presentOptions(from: self) { shown in
                if shown {
                    self.showTrialScreenIfDue()
                } else {
                    self.showAdPrivacyUnavailable(answered: true)
                }
            }
        }

        guard Trial.shared.holdsAds else {
            present()

            return
        }

        AdPrivacy.refresh { answered in
            if AdPrivacy.optionsAvailable {
                present()
            } else {
                self.showAdPrivacyUnavailable(answered: answered)
            }
        }
    }

    /// Says so, rather than a tap that does nothing. Where Google `answered`, there is no form to
    /// show here; otherwise it could not be asked.
    private func showAdPrivacyUnavailable(answered: Bool) {
        let message =
            answered
            ? NSLocalizedString(
                "privacy_options_none", value: "There are no ad privacy choices to make where you are.", comment: "")
            : NSLocalizedString(
                "privacy_options_unavailable",
                value: "Ad privacy choices are not available right now. Try again later.", comment: "")

        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default) { _ in
                self.showTrialScreenIfDue()
            })

        present(alert, animated: true)
    }

    /// ATT cannot be asked twice, so the only way back is the Settings app.
    private func showTrackingPermissionHint() {
        let alert = UIAlertController(
            title: NSLocalizedString("privacy_tracking", value: "Tracking permission", comment: ""),
            message: NSLocalizedString(
                "privacy_tracking_message",
                value:
                    "iOS asks for tracking permission once. You can change it any time in Settings, under Privacy & Security → Tracking. Changing it there closes the app.",
                comment: ""),
            preferredStyle: .alert
        )

        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("privacy_open_settings", value: "Open Settings", comment: ""), style: .default
            ) { _ in
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }

                UIApplication.shared.open(url)
            })

        alert.addAction(
            UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel) { _ in
                self.showTrialScreenIfDue()
            })

        present(alert, animated: true)
    }

    // MARK: - New

    /// The sheet that picks what to make. Locked, the entry offers Pro and makes nothing, as a
    /// locked edit tool does.
    func documentBrowser(
        _ controller: UIDocumentBrowserViewController,
        didRequestDocumentCreationWithHandler importHandler: @escaping (URL?, ImportMode) -> Void
    ) {
        guard Features.advancedEditing else {
            importHandler(nil, .none)
            PassViewController.present(
                from: self,
                feature: PassViewController.Feature(
                    name: "new_document", message: NSLocalizedString("pro_offer_new_document", comment: ""))
            ) { [weak self] in
                self?.openProOnAppStore()
            }

            return
        }

        let sheet = NewDocumentSheet { [weak self] kind, type in
            guard let kind, let type else {
                importHandler(nil, .none)

                return
            }

            AnalyticsManager.shared.report("new_document", parameters: ["type": "\(type.rawValue)"])
            do {
                importHandler(try NewDocumentSheet.create(type, named: kind.label), .move)
            } catch {
                CrashManager.shared.log(error)
                importHandler(nil, .none)
                self?.showError(NSLocalizedString("new_failed", comment: ""))
            }
        }
        present(sheet, animated: true)
    }

    /// A document New made, now filed in the open folder. It opens to be edited.
    func documentBrowser(
        _ controller: UIDocumentBrowserViewController, didImportDocumentAt sourceURL: URL,
        toDestinationURL destinationURL: URL
    ) {
        presentDocument(at: destinationURL, editing: true)
    }

    func documentBrowser(
        _ controller: UIDocumentBrowserViewController, failedToImportDocumentAt documentURL: URL, error: Error?
    ) {
        if let error {
            CrashManager.shared.log(error)
        }

        showGenericError()
    }

    func showGenericError() {
        showError(NSLocalizedString("toast_error_generic", comment: ""))
    }

    private func showError(_ message: String) {
        Self.documentRequested = false
        openingReader = nil

        let alert = UIAlertController(title: "", message: message, preferredStyle: .alert)

        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("ok", comment: ""),
                style: .cancel,
                handler: { [weak self] _ in
                    self?.showTrialScreenIfDue()
                }))

        present(alert, animated: true, completion: nil)
    }

    func documentBrowser(
        _ controller: UIDocumentBrowserViewController,
        didPickDocumentURLs documentURLs: [URL]
    ) {
        guard let url = documentURLs.first else { return }

        presentDocument(at: url)
    }

    /// Opens the reader on `documentURL`; `editing` starts the edit once the page is up.
    func presentDocument(at documentURL: URL, editing: Bool = false) {
        // a consent form or the tracking prompt is up: it is answered first, not dismissed
        guard !AdPrivacy.isBusy else {
            Self.documentRequested = true
            AdPrivacy.whenIdle { [weak self] in
                self?.presentDocument(at: documentURL, editing: editing)
            }

            return
        }

        CrashManager.shared.setCustomValue(documentURL.absoluteString, forKey: "documentUrl")

        // a new document starts with the trial as it stands now
        Self.documentRequested = false
        Trial.shared.refresh(notifying: false)

        let storyBoard = UIStoryboard(name: "Main", bundle: nil)

        presentedViewController?.dismiss(animated: false, completion: nil)

        guard
            let documentViewController =
                storyBoard
                .instantiateViewController(withIdentifier: "TextDocumentViewController") as? DocumentViewController
        else {
            CrashManager.shared.log("TextDocumentViewController missing from Main.storyboard")

            return
        }

        documentViewController.modalPresentationCapturesStatusBarAppearance = true
        documentViewController.loadViewIfNeeded()

        let doc = Document(fileURL: documentURL)

        let transitionController = self.transitionController(forDocumentAt: documentURL)
        transitionController.targetView = documentViewController.webview
        documentViewController.transitionController = transitionController
        transitionController.loadingProgress = doc.loadProgress

        documentViewController.document = doc
        documentViewController.editsWhenShown = editing
        openingReader = documentViewController

        AnalyticsManager.shared.report(
            AnalyticsConstants.eventViewItem,
            parameters: [
                AnalyticsConstants.paramItemName: doc.shortenedDocumentUrl
            ])

        doc.open { [weak self] success in
            transitionController.loadingProgress = nil

            guard let self else { return }
            guard success else {
                CrashManager.shared.log("opening \(doc.shortenedDocumentUrl) failed")
                self.showGenericError()

                return
            }

            // a document that rendered during the transition gets the trial's screens now
            self.present(documentViewController, animated: true) { [weak self] in
                self?.openingReader = nil
                self?.showTrialScreenIfDue()
            }

            // refused, with something else up: no reader to wait for
            if documentViewController.presentingViewController == nil {
                CrashManager.shared.log("the reader could not be presented")
                self.openingReader = nil
            }
        }
    }
}
