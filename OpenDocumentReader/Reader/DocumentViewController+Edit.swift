import UIKit
import WebKit

/// The buttons and the tools of an edit, which ``EditSession`` runs.
extension DocumentViewController {

    /// Toggle editing, confirming unsaved changes before leaving.
    @IBAction func toggleEdit(_ sender: UIBarButtonItem) {
        if isEditingDocument {
            session.leaveEdit()
        } else {
            editDocument()
        }
    }

    func editDocument() {
        guard document?.isLockedByPassword != true else {
            AnalyticsManager.shared.report("menu_edit_encrypted")
            showToast("edit_refused_encrypted", seconds: 2.5)

            return
        }

        // still on its way to the screen
        guard document?.result != nil else { return }

        AnalyticsManager.shared.report("menu_edit")

        document?.edit = true
    }

    @objc func undoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_undo")

        document.map { page.undo($0.pageEdits) }
    }

    @objc func redoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_redo")

        document.map { page.redo($0.pageEdits) }
    }

    @objc func saveTapped(_ sender: UIBarButtonItem) {
        session.saveAndStay()
    }

    func showHistory(_ history: PageMessage.History) {
        bar.undoButton.isEnabled = history.canUndo
        bar.redoButton.isEnabled = history.canRedo
        editToolBar.setHistory(canUndo: history.canUndo, canRedo: history.canRedo)
    }

    func unsavedEditsChanged() {
        documents?.changed()
    }

    /// Nothing can be asked of the page until it is rendered again.
    func pageDied() {
        session.isReady = false
        readAloud.stop()
    }

    // MARK: - the file

    @objc func keepBeforeLeaving() {
        session.autosave?.keepBeforeLeaving()
    }

    func documentCouldNotRestore(_ doc: Document) {
        session.couldNotRestore(doc)
    }

    func documentMoved(_ doc: Document) {
        session.autosave?.moved(to: doc.fileURL)
        updateDocumentTitle()
        documents?.changed()
    }

    func documentChangedOutside(_ doc: Document) {
        session.changedOutside(doc)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard document?.edit == true else { return showPageAgain() }

        readAloud.stop()
        session.pageEnded()
    }

    // MARK: - sheets

    /// The names and the sheet shown, as the page has them after an edit.
    func readSheetNames() {
        guard takesSheets, let document else { return }

        page.readSheets { [weak self, weak document] names, shown in
            guard let self, let document, document === self.document, document.sheetsShareOnePage else { return }

            let sheet = shown ?? document.page
            if names != document.pageNames || sheet != document.page {
                document.sheetsChanged(names, page: sheet)
            }
        }
    }

    /// A new sheet behind the one shown, or that one moved or gone. Undo takes it back.
    func editSheet(_ edit: SheetTools.Edit) {
        guard unlocks(.sheet), let document else { return }

        AnalyticsManager.shared.report("edit_sheet_\(edit)")

        let sheet = document.page
        switch edit {
        case .add: page.change(.addSheet(at: sheet + 1))
        case .left: page.change(.moveSheet(from: sheet, to: sheet - 1))
        case .right: page.change(.moveSheet(from: sheet, to: sheet + 1))
        case .delete: page.change(.removeSheet(sheet))
        }
    }
}
