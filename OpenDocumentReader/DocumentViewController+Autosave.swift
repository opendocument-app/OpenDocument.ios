import UIKit
import WebKit

/// Checkpoints of the open document, and what they kept from a session that ended early.
extension DocumentViewController {

    /// Whether something is typed with an input method, or a finger or pencil is down.
    private static let watchScript = """
        if (!window.odrAppBusy) {
            const busy = window.odrAppBusy = { composing: false, down: false };
            const on = (names, what, value) => names.forEach(name =>
                window.addEventListener(name, event => { busy[what] = value(event); }, { capture: true, passive: true }));
            on(['compositionstart'], 'composing', () => true);
            on(['compositionend'], 'composing', () => false);
            on(['pointerdown'], 'down', () => true);
            on(['pointerup', 'pointercancel'], 'down', () => false);
            on(['touchend', 'touchcancel'], 'down', event => event.touches.length > 0);
        }
        """

    /// An edit began: from now on its changes are kept.
    func startAutosave() {
        run(Self.watchScript)
        guard autosave == nil, let document else { return }

        let autosave = Autosave(of: document.fileURL, kind: document.kind, continuing: document.restored)
        autosave.openedFile = { [weak document] in document?.openedFile }
        autosave.original = { [weak document] in document?.original }
        autosave.position = { [weak self] then in
            guard let self else { return then(nil) }
            self.readPosition(then)
        }
        autosave.ask = { [weak self] insisting, then in
            guard let self, let document = self.document, document.edit, self.isEditSessionReady else {
                return then(.busy)
            }

            let script =
                "!\(insisting) && window.odrAppBusy && (odrAppBusy.composing || odrAppBusy.down)"
                + " ? null : \(document.editPayloadScript)"
            self.webview.evaluateJavaScript(script) { payload, error in
                if let payload = payload as? String {
                    then(.changes(payload))
                } else {
                    then(error == nil ? .busy : .failed)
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

    @objc func keepBeforeLeaving() {
        autosave?.keepBeforeLeaving()
    }

    /// The changes are gone on purpose, and with them what was restored.
    func dropChanges() {
        whenEditIsReady = nil
        if let autosave {
            autosave.settled()
        } else if let restored = document?.restored {
            Checkpoints.shared.remove(restored.id)
        }
        document?.restored = nil
        documents?.changed()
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
        guard document?.restored != nil, !isEditSessionReady else { return then() }

        whenEditIsReady = then
        askAgainForThePassword()
    }

    // MARK: - changes that cannot be kept

    private func sayChangesAreNotKept(since: Date) {
        noticeBar.show(
            String(format: NSLocalizedString("changes_not_kept", comment: ""), Checkpoint.text(for: since)),
            actions: [(NSLocalizedString("save_copy", comment: ""), { [weak self] in self?.saveCopy() })])
    }

    private func saveCopy() {
        exportCopy { [weak self] place in
            guard let self, place != nil, self.document?.hasDroppedEdits == true else { return }
            self.showToast(
                controller: self, message: NSLocalizedString("edits_dropped", comment: ""), seconds: 4, color: .orange)
        }
    }

    /// Asks for a place, writes the document there with its edits, and answers where that is.
    func exportCopy(then: @escaping (URL?) -> Void) {
        guard let document else { return then(nil) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "copy-\(UUID().uuidString)", isDirectory: true)
        let copy = folder.appendingPathComponent(document.fileURL.lastPathComponent)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        document.writeCopy(to: copy) { [weak self] success in
            guard let self else { return }
            guard success else {
                try? FileManager.default.removeItem(at: folder)
                self.showToast(
                    controller: self, message: NSLocalizedString("toast_error_save_failed", comment: ""), seconds: 1.5,
                    color: .red
                ) { then(nil) }

                return
            }

            CopyExport.present(copy, from: self) { place in
                try? FileManager.default.removeItem(at: folder)
                then(place)
            }
        }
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
            String(format: NSLocalizedString("changes_kept", comment: ""), kept.timeText),
            actions: [
                (NSLocalizedString("changes_restore", comment: ""), { [weak self] in self?.restore(kept) }),
                (
                    NSLocalizedString("changes_discard", comment: ""),
                    { [weak self] in
                        Checkpoints.shared.discard(kept)
                        self?.offerKeptChanges()
                    }
                ),
            ])
    }

    private func restore(_ kept: Checkpoint) {
        // another window may have it open, or have discarded it
        guard let document, Checkpoints.shared.left().contains(kept) else { return offerKeptChanges() }

        open(kept, in: document)
        document.reload()
    }

    /// Makes `document` open with the changes, in the edit and at the place they were made.
    func open(_ kept: Checkpoint, in document: Document) {
        autosave?.end()
        autosave = nil
        document.restored = kept
        if let position = kept.position { returnTo(position, in: document) }
        editsWhenShown = true
    }

    // MARK: - when something goes wrong

    /// The unsaved changes cannot be read, and the file is shown without them.
    func documentCouldNotRestore(_ doc: Document) {
        editsWhenShown = false
        whenEditIsReady = nil
        guard FileStamp(of: doc.fileURL) != nil else {
            giveUp(on: doc, with: .notRestored, code: 0)

            return
        }

        restoreFailed = true
    }

    func documentMoved(_ doc: Document) {
        autosave?.moved(to: doc.fileURL)
        updateDocumentTitle()
        documents?.changed()
    }

    func documentChangedOutside(_ doc: Document) {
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
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let document, document.edit else {
            webView.reload()

            return
        }

        pageDied()
        guard let autosave else { return renderAgainInTheEdit() }

        // what is being written still counts
        autosave.whenIdle { [weak self] in
            guard let self, self.document === document else { return }

            if let kept = Checkpoints.shared.kept(autosave.id) {
                self.open(kept, in: document)
                self.editsWhenShown = false
                self.restoredNotice = String(
                    format: NSLocalizedString("changes_kept", comment: ""), kept.timeText)
            } else if self.hasUnsavedEdits {
                self.restoredNotice = NSLocalizedString("checkpoint_gone", comment: "")
            }
            self.renderAgainInTheEdit()
        }
    }
}

/// The system's sheet that saves a copy, and its answer.
final class CopyExport: NSObject, UIDocumentPickerDelegate {

    private(set) static var current: CopyExport?

    private let finish: (URL?) -> Void

    private init(_ finish: @escaping (URL?) -> Void) {
        self.finish = finish
    }

    static func present(_ file: URL, from host: UIViewController, then: @escaping (_ place: URL?) -> Void) {
        let export = CopyExport(then)
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = export
        // the picker holds its delegate weakly
        current = export
        host.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        end(urls.first)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        end(nil)
    }

    private func end(_ place: URL?) {
        Self.current = nil
        finish(place)
    }
}
