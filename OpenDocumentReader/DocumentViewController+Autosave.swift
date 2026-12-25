import UIKit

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
        autosave.ask = { [weak self] leaving, then in
            guard let self, let document = self.document, document.edit, self.isEditSessionReady else {
                return then(.failed)
            }

            let script =
                "!\(leaving) && window.odrAppBusy && (odrAppBusy.composing || odrAppBusy.down)"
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
        self.autosave = autosave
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
            Checkpoints.shared.setOpen(restored.id, false)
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
        if let autosave {
            autosave.end()
        } else if let restored = document?.restored {
            Checkpoints.shared.setOpen(restored.id, false)
        }
        autosave = nil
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
        guard let document else { return }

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
                    color: .red)

                return
            }

            CopyExport.present(copy, from: self) { _ in try? FileManager.default.removeItem(at: folder) }
        }
    }

    // MARK: - changes kept from before

    /// Offers what an earlier session of this file left.
    func offerKeptChanges() {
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
                        Checkpoints.shared.remove(kept.id)
                        self?.offerKeptChanges()
                    }
                ),
            ])
    }

    private func restore(_ kept: Checkpoint) {
        guard let document else { return }
        guard kept.original == FileStamp(of: document.fileURL) else {
            offerCopy(of: kept)

            return
        }

        open(kept, in: document)
        document.reload()
    }

    /// Makes `document` open with the changes, in the edit and at the place they were made.
    func open(_ kept: Checkpoint, in document: Document) {
        autosave?.end()
        autosave = nil
        document.restored = kept
        Checkpoints.shared.setOpen(kept.id, true)
        if let position = kept.position { returnTo(position, in: document) }
        editsWhenShown = true
    }
}

extension UIViewController {

    /// The original is another file by now, so the changes only go into a copy.
    func offerCopy(of kept: Checkpoint, then: @escaping () -> Void = {}) {
        let alert = UIAlertController(
            title: nil, message: String(format: NSLocalizedString("original_changed", comment: ""), kept.name),
            preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel) { _ in then() })
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("save_copy", comment: ""), style: .default) { [weak self] _ in
                self?.exportCopy(of: kept, then: then)
            })
        present(alert, animated: true)
    }

    private func exportCopy(of kept: Checkpoint, then: @escaping () -> Void) {
        guard let file = Checkpoints.shared.url(of: kept) else { return then() }

        // under the document's name
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "copy-\(UUID().uuidString)", isDirectory: true)
        let copy = folder.appendingPathComponent(kept.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: copy)
        } catch {
            CrashManager.shared.log(error)

            return then()
        }
        CopyExport.present(copy, from: self) { saved in
            try? FileManager.default.removeItem(at: folder)
            if saved { Checkpoints.shared.remove(kept.id) }
            then()
        }
    }
}

/// The system's sheet that saves a copy, and its answer.
final class CopyExport: NSObject, UIDocumentPickerDelegate {

    private static var current: CopyExport?

    private let finish: (Bool) -> Void

    private init(_ finish: @escaping (Bool) -> Void) {
        self.finish = finish
    }

    static func present(_ file: URL, from host: UIViewController, then: @escaping (_ saved: Bool) -> Void) {
        let export = CopyExport(then)
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = export
        // the picker holds its delegate weakly
        current = export
        host.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        end(!urls.isEmpty)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        end(false)
    }

    private func end(_ saved: Bool) {
        Self.current = nil
        finish(saved)
    }
}
