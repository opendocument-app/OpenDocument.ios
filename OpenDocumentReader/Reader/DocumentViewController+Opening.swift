import UIKit

/// A document on its way to the screen: its password, and what keeps it from opening.
extension DocumentViewController {

    func documentLoadingStarted(_ doc: Document) {
        progressBar.isHidden = false
        progressBar.observedProgress = doc.loadProgress
        session.isReady = false
        isEditingDocument = doc.edit

        // neither is known until the page it produces is loaded
        canEdit = false
        bar.state.canMark = false
        canSearch = false
    }

    func documentLoadingCompleted(_ doc: Document) {
        AnalyticsManager.shared.report("load_odf_success")

        progressBar.isHidden = true

        let fileType = doc.fileURL.pathExtension.lowercased()

        AnalyticsManager.shared.report(
            "load_success",
            parameters: [
                AnalyticsConstants.paramItemName: doc.shortenedDocumentUrl,
                AnalyticsConstants.paramContentType: fileType,
            ])
    }

    /// The question went away with what came over it.
    func askAgainForThePassword() {
        if waitsForThePassword, presentedViewController == nil, let document { documentEncrypted(document) }
    }

    func documentEncrypted(_ doc: Document) {
        // asked once it is in front
        waitsForThePassword = true
        guard isInFront else { return }

        // the document is opened before the reader is on screen, which then asks
        guard viewIfLoaded?.window != nil else { return }

        let alert = UIAlertController(
            title: NSLocalizedString("toast_error_password_protected", comment: ""), message: "", preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.isSecureTextEntry = true
            textField.textContentType = .password
        }
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("cancel", comment: ""), style: .cancel,
                handler: { [weak self] _ in
                    // nothing was opened, so there is nothing to ask about
                    self.map { $0.closeCurrentDocument(goesHome: !$0.openedOverOthers) }
                }))
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("ok", comment: ""), style: .default,
                handler: { [weak self, weak alert] _ in
                    self?.waitsForThePassword = false
                    self?.document?.password = alert?.textFields?.first?.text ?? ""
                }))

        self.present(alert, animated: true, completion: nil)
    }

    func documentLoadingError(_ doc: Document, error: Error) {
        let code = (error as NSError).code
        let outcome: FailedToOpen
        switch error {
        case CoreWrapperError.unsupportedFileType:
            outcome = .unsupported
        case CoreWrapperError.undecryptable:
            // no password opens one of these, so asking for one would only ask again
            outcome = .locked
        default:
            outcome = .broken
        }

        giveUp(on: doc, with: outcome, code: code)
    }

    /// Nothing left to try: close the reader and say why. Runs once, so a page
    /// failing afterwards cannot dismiss a reader that has gone.
    func giveUp(on doc: Document, with outcome: FailedToOpen, code: Int) {
        guard !hasGivenUp else { return }
        hasGivenUp = true

        progressBar.isHidden = true
        documentNavigation = nil
        cover.fade()

        AnalyticsManager.shared.report(
            "load_error",
            parameters: [
                "code": code,
                AnalyticsConstants.paramItemName: doc.shortenedDocumentUrl,
                // attention: wrong for extensions like ".pages.zip"
                AnalyticsConstants.paramContentType: doc.fileURL.pathExtension.lowercased(),
            ])

        close(with: outcome)
    }

    /// Dismisses the reader and shows the message over the browser. A file that
    /// fails before this controller is on screen waits for the screen.
    func close(with outcome: FailedToOpen) {
        guard viewIfLoaded?.window != nil else {
            failureAwaitingTheScreen = outcome

            return
        }

        // taken before the dismiss, which is what takes this controller off it
        let host = presentingViewController
        let documents = documents

        closeCurrentDocument(goesHome: !openedOverOthers) {
            (documents?.failureHost ?? host ?? self).presentFailure(outcome)
        }
    }

    // MARK: - closing

    @IBAction func returnToDocuments(_ sender: Any) {
        requestClose()
    }

    /// Back and opening another document share the same choice. Cancel or a failed save
    /// keeps this document open and never starts the next one.
    /// `goesHome`: Back leaves the other open documents behind, and a tab's cross shows the next.
    func requestClose(goesHome: Bool = true, then finish: (() -> Void)? = nil) {
        if let sheet = presentedViewController {
            sheet.dismiss(animated: false) { [weak self] in self?.requestClose(goesHome: goesHome, then: finish) }

            return
        }

        guard session.holdsUnsavedEdits else {
            closeCurrentDocument(goesHome: goesHome, then: finish)

            return
        }

        session.confirmLeavingEdits(
            save: {
                self.session.afterRestoring {
                    self.session.saveContent { success in
                        guard success else { return }
                        // typed while the save ran
                        guard !self.session.hasUnsavedEdits else {
                            return self.requestClose(goesHome: goesHome, then: finish)
                        }
                        self.closeCurrentDocument(goesHome: goesHome, then: finish)
                    }
                }
            },
            discard: {
                self.session.dropChanges()
                self.closeCurrentDocument(goesHome: goesHome, then: finish)
            })
    }

    /// Close and release the document before dismissing the reader, so
    /// viewDidDisappear does not close it a second time.
    func closeCurrentDocument(goesHome: Bool = true, then finish: (() -> Void)? = nil) {
        rememberPosition()
        // a restored document that never got to its edit keeps its changes, as does one that failed
        if !hasGivenUp, document?.restored == nil || document?.edit == true { session.autosave?.settled() }
        session.releaseChanges()
        session.whenReady = nil
        document?.close()
        document = nil

        let browser = presentingViewController as? DocumentBrowserViewController
        // a file that never showed, or would not open, is no moment to ask for a rating
        let wasRead = hasRenderedDocument && !hasGivenUp
        let closed = { (isHome: Bool) in
            finish?()
            guard isHome else { return }

            // what waited for the document to close; the trial may end here too
            Trial.shared.refresh()
            browser?.showTrialScreenIfDue()
            if wasRead {
                StoreReviewHelper.noteDocumentRead()
                browser?.askForReviewIfEarned()
            }
        }
        if let documents {
            documents.closed(self, goesHome: goesHome, then: closed)
        } else {
            dismiss(animated: true) { closed(true) }
        }
    }
}
