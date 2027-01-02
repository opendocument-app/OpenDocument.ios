import UIKit

/// Checkpoints of the open document, and what they kept from a session that ended early.
extension EditSession {

    /// An edit began: from now on its changes are kept.
    func startAutosave() {
        guard autosave == nil, let document else { return }

        let autosave = Autosave(of: document.fileURL, kind: document.kind, continuing: document.restored)
        autosave.openedFile = { [weak document] in document?.openedFile }
        autosave.original = { [weak document] in document?.original }
        autosave.position = { [weak self] then in
            guard let host = self?.host else { return then(nil) }
            host.readPosition(then)
        }
        autosave.ask = { [weak self] insisting, then in
            guard let self, let host = self.host, let document = host.document, document.edit, self.isReady else {
                return then(.busy)
            }

            host.page.readInAPause(document.pageEdits, insisting: insisting) { answer in
                switch answer {
                case .success(let payload?): then(.changes(payload))
                case .success(nil): then(.busy)
                case .failure: then(.failed)
                }
            }
        }
        autosave.onFailure = { [weak self] since in self?.sayChangesAreNotKept(since: since) }
        autosave.onRecovery = { [weak self] in self?.sayWhatIsUnsaved() }
        self.autosave = autosave
    }

    /// What there is to say while editing: the file is another one by now, or nothing.
    func sayWhatIsUnsaved() {
        if let restoredNotice {
            self.restoredNotice = nil
            noticeBar.show(restoredNotice, actions: [])
        } else if let document, document.needsNewPlace, FileStamp(of: document.fileURL) != nil {
            noticeBar.show(
                String(
                    format: NSLocalizedString("original_changed", comment: ""), document.fileURL.lastPathComponent),
                actions: [(NSLocalizedString("save_copy", comment: ""), { [weak self] in self?.saveAndStay() })])
        } else {
            noticeBar.hide()
        }
    }

    /// The changes are gone on purpose, and with them what was restored.
    func dropChanges() {
        whenReady = nil
        if let autosave {
            autosave.settled()
        } else if let restored = document?.restored {
            Checkpoints.shared.remove(restored.id)
        }
        document?.restored = nil
        host?.unsavedEditsChanged()
    }

    /// Whether closing would lose something, also while restored changes are still on their way to
    /// the edit.
    var holdsUnsavedEdits: Bool {
        document?.restored != nil || (document?.edit == true && hasUnsavedEdits)
    }

    /// The document goes, and what was kept of it is offered again.
    func releaseChanges() {
        autosave?.end()
        autosave = nil
        document?.restored = nil
    }

    /// Runs `then` once restored changes are in the page, or now where there are none to wait for.
    func afterRestoring(_ then: @escaping () -> Void) {
        guard document?.restored != nil, !isReady else { return then() }

        whenReady = then
        host?.askAgainForThePassword()
    }

    // MARK: - changes that cannot be kept

    private func sayChangesAreNotKept(since: Date) {
        noticeBar.show(
            String(format: NSLocalizedString("changes_not_kept", comment: ""), Checkpoint.text(for: since)),
            actions: [(NSLocalizedString("save_copy", comment: ""), { [weak self] in self?.saveCopy() })])
    }

    // MARK: - changes kept from before

    /// Offers what an earlier session of this file left.
    func offerKeptChanges() {
        if restoreFailed {
            restoreFailed = false
            noticeBar.show(NSLocalizedString("checkpoint_gone", comment: ""), actions: [])

            return
        }
        guard let document, document.restored == nil, !document.edit, ScreenshotMode.screen == nil,
            let kept = Checkpoints.shared.left(of: document.fileURL).first
        else { return }

        noticeBar.show(
            kept.keptNotice,
            actions: [
                (NSLocalizedString("changes_restore", comment: ""), { [weak self] in self?.restore(kept) }),
                (
                    NSLocalizedString("changes_discard", comment: ""),
                    { [weak self] in
                        AnalyticsManager.shared.report("checkpoint_discard")
                        Checkpoints.shared.discard(kept)
                        self?.offerKeptChanges()
                    }
                ),
            ])
    }

    private func restore(_ kept: Checkpoint) {
        // the notice may be older than what became of the changes
        guard let document, Checkpoints.shared.left().contains(kept) else { return offerKeptChanges() }

        AnalyticsManager.shared.report("checkpoint_restore")
        open(kept, in: document)
        document.reload()
    }

    /// Makes `document` open with the changes, in the edit and at the place they were made.
    func open(_ kept: Checkpoint, in document: Document) {
        autosave?.end()
        autosave = nil
        document.restored = kept
        if let position = kept.position { host?.returnTo(position, in: document) }
        startsWhenShown = true
    }

    // MARK: - when something goes wrong

    /// The unsaved changes cannot be read, and the file is shown without them.
    func couldNotRestore(_ doc: Document) {
        startsWhenShown = false
        whenReady = nil
        guard FileStamp(of: doc.fileURL) != nil else {
            host?.giveUp(on: doc, with: .notRestored, code: 0)

            return
        }

        restoreFailed = true
    }

    /// Another app changed the file.
    func changedOutside(_ doc: Document) {
        // with unsaved edits the edit goes on
        doc.pageHoldsEdits(stopping: !hasUnsavedEdits) { [weak self, weak doc] holds in
            guard let self, let doc, doc === self.document else { return }

            if holds || self.hasUnsavedEdits {
                doc.keepEdits()
                self.sayWhatIsUnsaved()
            } else {
                self.renderAgainInTheEdit()
            }
        }
    }

    /// The system ended the page's process, and with it went what the page held. A checkpoint
    /// brings it back.
    func pageEnded() {
        guard let document else { return }

        isReady = false
        guard let autosave else { return renderAgainInTheEdit() }

        // what is being written still counts
        autosave.whenIdle { [weak self] in
            guard let self, self.document === document else { return }

            if let kept = Checkpoints.shared.kept(autosave.id) {
                self.open(kept, in: document)
                self.startsWhenShown = false
                self.restoredNotice = kept.keptNotice
            } else if self.hasUnsavedEdits {
                self.restoredNotice = NSLocalizedString("checkpoint_gone", comment: "")
            }
            self.renderAgainInTheEdit()
        }
    }
}
