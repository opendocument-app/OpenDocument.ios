import UIKit

/// The ads, the pass and the trial, and the hint at What's new that waits for them.
extension DocumentViewController {

    /// The banner. This runs again on every reappearance, and after "Support us with ads".
    func startAds() {
        // one banner per screen: it belongs to the reader in front
        guard Features.showsAds, isInFront, viewIfLoaded?.window != nil else { return }

        banner.start(from: self)
    }

    /// Gives the banner to the reader that comes in front.
    func handOverBanner(to other: DocumentViewController) {
        guard other !== self else { return }

        banner.handOver(to: other.banner, of: other)
    }

    /// The paid app and the pass have no ad.
    func removeBanner() {
        banner.remove()
        placeOverview()
    }

    /// Whether a trial screen may go over the document: it has rendered, is not edited, and nothing
    /// else is over it.
    var isReadyForTrialScreen: Bool {
        let outer = parent ?? self

        return hasRenderedDocument && !isEditingDocument && document?.edit != true && !isPresenting
            && presentedViewController == nil
            && !outer.isBeingPresented && !outer.isBeingDismissed && viewIfLoaded?.window != nil
    }

    func trialScreenMayBeDue() {
        (presentingViewController as? DocumentBrowserViewController)?.showTrialScreenIfDue()
        // a trial screen or a consent form goes first, and the hint waits for the next document
        showWhatsNewHintIfDue()
    }

    /// A hint over a document from another app points at What's new, once per release.
    func showWhatsNewHintIfDue() {
        guard openedFromAnotherApp, isReadyForTrialScreen, ScreenshotMode.screen == nil,
            !Trial.shared.isScreenPending, !AdPrivacy.isBusy, !AdPrivacy.askedThisLaunch, WhatsNew.isHintDue()
        else { return }

        WhatsNew.markHinted()
        AnalyticsManager.shared.report("whats_new_hint")

        let hint = WhatsNewHint { [weak self] in
            guard let self, self.presentedViewController == nil, !self.isEditingDocument else { return }

            AnalyticsManager.shared.report("whats_new_hint_open")
            WhatsNewViewController.presentOnRequest(from: self)
        }
        whatsNewHint = hint
        hint.show(in: view, at: pageArea)
    }

    /// The capsule counts the days, or goes with the pass, during an edit too.
    @objc func trialChanged() {
        editToolBar.trialDays = Trial.shared.daysLeft
    }

    // MARK: - what Pro is for

    /// Whether Pro's tools work in the page. Where not, says why: a pass bought during this edit
    /// unlocks them once the page is rendered again, and without one the gate comes.
    func unlocks(_ feature: ProFeature) -> Bool {
        if editToolBar.advancedEditing { return true }

        if Features.advancedEditing {
            showUnlockedEditing()
        } else {
            offerPro(feature)
        }

        return false
    }

    /// Says what Pro is for, and offers the yearly pass and the Pro app. The Lite app's one gate.
    func offerPro(_ feature: ProFeature) {
        offerPass(PassViewController.Feature(name: "\(feature)", message: feature.message))
    }

    /// The yearly pass, with the Pro app beside it. From the gate, `feature` says what the user
    /// just tried; nil from every other way in.
    func offerPass(_ feature: PassViewController.Feature?) {
        PassViewController.present(from: self, feature: feature) { [weak self] in
            self?.openProOnAppStore()
        }
    }

    func openProOnAppStore() {
        // "Pay once" on the end screen leaves it unanswered, so it comes back
        ProAppPage.present(from: self) { [weak self] in self?.trialScreenMayBeDue() }
    }

    /// The pass is active, but the page still has Lite's editing scope.
    func showUnlockedEditing() {
        renderWhenEditEnds = true

        showToast("pass_on_editing", seconds: 2.5)
    }

    /// Says thank you, or that a purchase is restored. Takes the ads away, and renders the
    /// document again for the Pro editing scope: at once while it is read, and after the edit
    /// otherwise, so that no edit is lost.
    @objc func passUnlocked(_ notification: Notification) {
        guard viewIfLoaded?.window != nil else { return }

        removeBanner()

        let editing = document?.edit ?? false
        if editing {
            renderWhenEditEnds = true
        } else {
            reloadWhileReading()
        }

        // every open document takes it, and one says so
        guard isInFront else { return }

        let purchased = notification.userInfo?["purchased"] as? Bool ?? false
        AnalyticsManager.shared.report(purchased ? "pass_unlocked" : "pass_restored")

        let key: String
        switch (purchased, editing) {
        case (true, true): key = "pass_unlocked_editing"
        case (true, false): key = "pass_unlocked"
        case (false, true): key = "pass_restored_editing"
        case (false, false): key = "pass_restored"
        }

        // a toast cannot go over the sheet
        PassViewController.close(over: self) { [weak self] in
            guard let self else { return }

            self.showToast(key, seconds: 2.5)
        }
    }
}
