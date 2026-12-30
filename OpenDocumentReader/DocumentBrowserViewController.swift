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

    /// The open documents, also while none of them is on screen.
    lazy var documents: DocumentsViewController = {
        let documents = DocumentsViewController(store: ScreenshotMode.screen == nil ? Self.openDocumentsStore : nil)
        documents.browser = self

        return documents
    }()

    static var openDocumentsStore = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("open-documents.json")

    /// The reader on screen that has the bar.
    var reader: DocumentViewController? {
        if let documents = presentedViewController as? DocumentsViewController { return documents.front?.reader }

        return presentedViewController as? DocumentViewController
    }

    /// Offers what an app that was stopped left - see DocumentBrowserViewController+Autosave.
    let keptBar = NoticeBar()

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self

        // Apple's Create Document entry, which New's sheet answers
        allowsDocumentCreation = !NewDocumentSheet.kinds.isEmpty
        allowsPickingMultipleItems = false
        // a reader for many formats says which one a file is
        shouldShowFileExtensions = true

        NotificationCenter.default.addObserver(
            self, selector: #selector(passUnlocked(_:)), name: Pass.didUnlock, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(trialChanged), name: Trial.didChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification,
            object: nil)
    }

    /// The reader's custom presentation leaves the window asking this controller: a slide show turns
    /// the screen to landscape and hides the home indicator.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        presentedViewController?.supportedInterfaceOrientations ?? super.supportedInterfaceOrientations
    }

    override var childForHomeIndicatorAutoHidden: UIViewController? { presentedViewController }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // before anything that depends on how often the app has been opened:
        // a screenshot run wants one screen and nothing over it
        if let screen = ScreenshotMode.screen {
            showForScreenshot(screen)

            return
        }

        documents.closeUnseen()
        updateBarButtons()
        offerKeptChanges()
        refreshConsent()

        showTrialScreenIfDue()

        showWhatsNewIfDue()
    }

    /// Back from a document that was read: the moment to ask for a rating. One screen by itself
    /// per launch, so not after a consent form, a trial screen or What's new, nor while one is due.
    /// Never in a screenshot run, where the prompt would cover the browser.
    func askForReviewIfEarned() {
        guard ScreenshotMode.screen == nil, !whatsNewWaitsForConsent,
            !Trial.shared.isScreenPending,
            !AdPrivacy.askedThisLaunch, !AdPrivacy.isBusy, presentedViewController == nil, !isOpeningDocument
        else { return }

        StoreReviewHelper.askIfEarned()
    }

    /// Whether What's new may still show at this launch, which it does only from the icon.
    private static var whatsNewWaiting = true
    private var whatsNewWaitsForConsent = false

    /// What's new over the browser, at the first sight of it in a launch from the icon. A
    /// document, a consent form or a trial screen goes first, and the pages wait for the next
    /// launch.
    private func showWhatsNewIfDue() {
        guard Self.whatsNewWaiting, ScreenshotMode.screen == nil else { return }

        // the consent update runs at every launch with ads: after it, unless a form or the tracking
        // prompt came up, which is this launch's screen
        guard !AdPrivacy.isBusy else {
            if !whatsNewWaitsForConsent {
                whatsNewWaitsForConsent = true
                AdPrivacy.whenIdle { [weak self] in
                    guard let self else { return }
                    self.whatsNewWaitsForConsent = false
                    self.showWhatsNewIfDue()
                }
            }

            return
        }
        Self.whatsNewWaiting = false

        guard !isOpeningDocument, presentedViewController == nil, !AdPrivacy.askedThisLaunch,
            !Trial.shared.isScreenPending
        else { return }

        WhatsNewViewController.presentIfDue(from: self)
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

    /// The gear, and "Support the app" in Lite until the pass is active, where it is seen without
    /// a menu.
    func updateBarButtons() {
        // a glyph, as the heart: iOS 26 folds a button with a title into the overflow menu
        let settings = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"), style: .plain, target: self, action: #selector(showSettings))
        settings.accessibilityLabel = NSLocalizedString("landing_section_settings", comment: "")
        var items = [settings]

        if Pass.shared.offersSupport {
            // a glyph: with a title, iOS 26 folds it into the overflow menu, where it is not seen
            let support = UIBarButtonItem(
                image: UIImage(systemName: "heart"), style: .plain, target: self,
                action: #selector(showSupport))
            support.accessibilityLabel = NSLocalizedString("menu_support", comment: "")

            // during the trial VoiceOver counts the days left. The browser's bar draws no badge,
            // so the reader's menu, Settings and the edit strip show the count
            if let days = Trial.shared.daysLeft {
                support.accessibilityLabel = Trial.counter(days: days)
            }

            items.append(support)
        }

        // Apple's browser has no place for open documents, so their number stands in its bar
        if !documents.documents.isEmpty {
            // the bar draws no view of ours either, only a symbol
            let count = documents.documents.count
            let number = UIBarButtonItem(
                primaryAction: UIAction { [weak self] _ in self?.documents.presentList(from: nil) })
            number.image = UIImage(systemName: "\(count).square") ?? UIImage(systemName: "square.on.square")
            number.accessibilityLabel = NSLocalizedString("open_documents", comment: "")
            number.accessibilityValue = "\(count)"
            // a phone's bar has room for two, and folds the gear into its menu
            items = [number] + items.reversed()
            if #available(iOS 16.0, *) {
                settings.menuRepresentation = UIAction(
                    title: NSLocalizedString("landing_section_settings", comment: ""),
                    image: UIImage(systemName: "gearshape")
                ) { [weak self] _ in self?.showSettings() }
            }
        }

        additionalTrailingNavigationBarButtonItems = items
    }

    @objc private func showSettings() {
        AnalyticsManager.shared.report("landing_settings")

        let settings = SettingsViewController()
        settings.onAdPrivacy = { [weak self] host in self?.showAdPrivacyChoices(from: host) }
        settings.onTracking = { [weak self] host in self?.showTrackingPermissionHint(from: host) }
        settings.onSupport = { [weak self] in self?.showSupport() }
        present(settings.embedded(), animated: true)
    }

    @objc private func showSupport() {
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

    /// Whether ads were on when the trial or the pass was last heard of.
    private var showedAds = Features.showsAds

    /// The App Store answered, the trial was read again, or a purchase ended.
    @objc private func trialChanged() {
        // the pass answers both screens, over the browser or over a document
        let top =
            reader?.presentedViewController ?? presentedViewController
        if let sheet = top as? PassViewController, sheet.isTrialScreen, Pass.shared.isActive {
            sheet.dismiss(animated: true)
        }

        // ads are on now, and with them the consent update the trial or the pass held back. It
        // waits for the consent form the choice brings, if one is up
        if !showedAds {
            refreshConsent()
        }
        showedAds = Features.showsAds

        updateBarButtons()

        showTrialScreenIfDue()
    }

    /// The trial ends here rather than under an open document.
    @objc private func willEnterForeground() {
        if reader == nil {
            Trial.shared.refresh(notifying: false)
        }
        documents.closeUnseen()
        updateBarButtons()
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
        guard Features.withAds, ScreenshotMode.screen == nil, !isOpeningDocument,
            view.window != nil || documents.isOnScreen,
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
        if let reader {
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

        let purchased = notification.userInfo?["purchased"] as? Bool ?? false
        let thanks = { [weak self] in
            let alert = UIAlertController(
                title: nil, message: NSLocalizedString(purchased ? "pass_unlocked" : "pass_restored", comment: ""),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default))

            self?.present(alert, animated: true)
        }

        // Settings' restore row: the sheet goes, then the answer
        if let settings = presentedViewController as? UINavigationController,
            settings.viewControllers.first is SettingsViewController
        {
            AnalyticsManager.shared.report(purchased ? "pass_unlocked" : "pass_restored")
            settings.dismiss(animated: true, completion: thanks)

            return
        }

        guard presentedViewController == nil || presentedViewController is PassViewController else { return }

        AnalyticsManager.shared.report(purchased ? "pass_unlocked" : "pass_restored")

        // the sheet goes away first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard self?.presentedViewController == nil else { return }

            thanks()
        }
    }

    // MARK: - Privacy

    /// Asks Google whether consent is due. Without ads nothing is asked until Settings' row is
    /// tapped.
    private func refreshConsent() {
        guard Features.showsAds else { return }

        AdPrivacy.refresh { _ in }
    }

    /// The consent form's choices, from Settings. Without ads Google is asked first, the tap
    /// being the reason.
    private func showAdPrivacyChoices(from host: UIViewController) {
        let present = {
            AdPrivacy.presentOptions(from: host) { shown in
                if !shown {
                    self.showAdPrivacyUnavailable(answered: true, from: host)
                }
            }
        }

        if Features.showsAds {
            present()

            return
        }

        AdPrivacy.refresh { answered in
            if AdPrivacy.optionsAvailable {
                present()
            } else {
                self.showAdPrivacyUnavailable(answered: answered, from: host)
            }
        }
    }

    /// Says so, rather than a tap that does nothing. Where Google `answered`, there is no form to
    /// show here; otherwise it could not be asked.
    private func showAdPrivacyUnavailable(answered: Bool, from host: UIViewController) {
        let message =
            answered
            ? NSLocalizedString(
                "privacy_options_none", value: "There are no ad privacy choices to make where you are.", comment: "")
            : NSLocalizedString(
                "privacy_options_unavailable",
                value: "Ad privacy settings are not available right now. Try again later.", comment: "")

        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default))

        host.present(alert, animated: true)
    }

    /// ATT cannot be asked twice, so the only way back is the Settings app.
    private func showTrackingPermissionHint(from host: UIViewController) {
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

        alert.addAction(UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel))

        host.present(alert, animated: true)
    }

    // MARK: - New

    /// The document New made, until iOS has filed it.
    var pendingCreation: NewDocumentMove?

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
                let source = try NewDocumentSheet.create(type, named: kind.label)
                self?.pendingCreation = NewDocumentMove(source)
                importHandler(source, .move)
            } catch {
                CrashManager.shared.log(error)
                importHandler(nil, .none)
                self?.showError(NSLocalizedString("new_failed", comment: ""))
            }
        }
        present(sheet, animated: true)
    }

    /// A document New made opens to be edited. Any other file opens for reading, and one from
    /// another app is opened by ``SceneDelegate``, which hears of it before or after this call.
    func documentBrowser(
        _ controller: UIDocumentBrowserViewController, didImportDocumentAt sourceURL: URL,
        toDestinationURL destinationURL: URL
    ) {
        let isNew = pendingCreation != nil
        pendingCreation = nil
        guard isNew || (!isOpeningDocument && presentedViewController == nil) else { return }

        presentDocument(at: destinationURL, editing: isNew)
    }

    func documentBrowser(
        _ controller: UIDocumentBrowserViewController, failedToImportDocumentAt documentURL: URL, error: Error?
    ) {
        if let error {
            CrashManager.shared.log(error)
        }

        // iOS can lose track of a file it has just moved in, right after a save in the folder, and
        // call the move failed: the new document is there all the same
        let move = pendingCreation
        pendingCreation = nil
        if let created = move?.destination(from: documentURL) {
            presentDocument(at: created, editing: true)

            return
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

        documents.failureHost.present(alert, animated: true, completion: nil)
    }

    func documentBrowser(
        _ controller: UIDocumentBrowserViewController,
        didPickDocumentURLs documentURLs: [URL]
    ) {
        guard let url = documentURLs.first else { return }

        presentDocument(at: url)
    }

    /// Opens the reader on `documentURL`; `editing` starts the edit once the page is up.
    /// `receivedAsCopy`: another app handed over a copy, so saving cannot reach its file.
    /// `kept`: the unsaved changes to open it with.
    func presentDocument(
        at documentURL: URL, editing: Bool = false, fromAnotherApp: Bool? = nil, receivedAsCopy: Bool = false,
        restoring kept: Checkpoint? = nil
    ) {
        let fromAnotherApp = fromAnotherApp ?? Self.documentRequested

        // a consent form or the tracking prompt is up: it is answered first, not dismissed
        guard !AdPrivacy.isBusy else {
            Self.documentRequested = true
            AdPrivacy.whenIdle { [weak self] in
                self?.presentDocument(
                    at: documentURL, editing: editing, fromAnotherApp: fromAnotherApp, receivedAsCopy: receivedAsCopy,
                    restoring: kept)
            }

            return
        }

        Self.documentRequested = false
        // what is over the browser or the readers goes first
        if let over = documents.isOnScreen ? documents.presentedViewController : presentedViewController {
            over.dismiss(animated: false) { [weak self] in
                self?.presentDocument(
                    at: documentURL, editing: editing, fromAnotherApp: fromAnotherApp, receivedAsCopy: receivedAsCopy,
                    restoring: kept)
            }

            return
        }

        // open already: shown, not opened twice
        if let open = documents.document(at: documentURL) {
            if let kept, open.reader == nil { open.restoreNext(kept) }
            documents.pick(open)
            if let kept, let reader = open.reader, let document = reader.document, !document.edit,
                document.restored == nil
            {
                reader.open(kept, in: document)
                document.reload()
            } else {
                open.reader?.readFileAgain()
            }

            return
        }

        CrashManager.shared.setCustomValue(documentURL.absoluteString, forKey: "documentUrl")
        Trial.shared.refresh(notifying: false)

        let open = OpenDocument(url: documentURL)
        let bounds = documents.isOnScreen ? documents.view.bounds : view.window?.bounds ?? view.bounds
        guard let documentViewController = open.makeReader(in: bounds), let doc = documentViewController.document
        else { return }

        documentViewController.openedOverOthers = documents.isOnScreen

        documentViewController.modalPresentationCapturesStatusBarAppearance = true

        let transitionController = self.transitionController(forDocumentAt: documentURL)
        transitionController.targetView = documentViewController.webview
        documentViewController.transitionController = transitionController
        transitionController.loadingProgress = doc.loadProgress

        documentViewController.editsWhenShown = editing
        documentViewController.openedFromAnotherApp = fromAnotherApp
        documentViewController.receivedAsCopy = receivedAsCopy
        if let kept { documentViewController.open(kept, in: doc) }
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
                documentViewController.letGo()
                self.showGenericError()

                return
            }

            // tapped twice while it was opening
            if let first = self.documents.document(at: documentURL) {
                self.openingReader = nil
                open.reader?.letGo()
                self.documents.pick(first)

                return
            }

            self.documents.add(open)
            if self.documents.isOnScreen {
                self.documents.show(open)
                self.openingReader = nil

                return
            }

            // UIKit refuses the reader over another screen: no reader to wait for. Asked before
            // presenting, because the presentation itself may only start a moment later.
            if let other = self.presentedViewController {
                CrashManager.shared.log("the reader could not be presented over \(type(of: other))")
                self.openingReader = nil
                self.documents.closeUnshown(open)

                return
            }

            // a document that rendered during the transition gets the trial's screens now
            self.documents.show(open)
            self.present(self.documents, animated: true) { [weak self] in
                self?.openingReader = nil
                self?.showTrialScreenIfDue()
            }
        }
    }
}
