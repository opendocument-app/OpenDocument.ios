import UIKit

/// Saves, and says how it went.
extension DocumentViewController {

    /// Saves, and stays in the edit.
    @objc func saveTapped(_ sender: UIBarButtonItem) {
        saveAndStay()
    }

    func saveAndStay(completion: ((Bool) -> Void)? = nil) {
        saveThePage { success, rendersAgain in
            if success, rendersAgain { self.renderAgainUnlessInUse() }

            completion?(success)
        }
    }

    /// What came since the save stays in the page as it is, also a formula half typed.
    private func renderAgainUnlessInUse() {
        let render: () -> Void = {
            self.document?.pageHoldsEdits(stopping: true) { holds in
                if !holds { self.renderAgainInTheEdit() }
            }
        }
        guard document?.kind == .sheet else {
            render()

            return
        }

        page.isTypingFormula { isTyping in if !isTyping { render() } }
    }

    /// Saves, and answers whether the page differs from the file since: a pdf's marks go into the
    /// file, formulas are computed, a pass bought during the edit unlocks its tools, and the page
    /// shows edits that were dropped.
    func saveThePage(completion: @escaping (_ success: Bool, _ rendersAgain: Bool) -> Void) {
        let save = {
            let rendersAgain = self.bar.state.canMark || self.hasOldResults || self.renderWhenEditEnds
            self.saveContent { success in
                completion(success, rendersAgain || self.document?.hasDroppedEdits == true)
            }
        }
        guard document?.kind == .sheet else { return save() }

        page.closeOpenCell { isTypingFormula in
            // the save takes a formula that is complete, and the page does not say what it changes
            if isTypingFormula { self.hasOldResults = true }
            save()
        }
    }

    func saveContent(completion: ((Bool) -> Void)?) {
        AnalyticsManager.shared.report("menu_edit_save")

        guard let doc = document else {
            completion?(false)

            return
        }

        guard !doc.needsNewPlace else {
            saveToNewPlace(completion: completion)

            return
        }

        doc.save(to: doc.fileURL, for: .forOverwriting) { success in
            guard success else { return self.saySaved(false, completion: completion) }

            // the page goes on taking edits while a save is written
            doc.pageHoldsEdits { holds in
                self.hasUnsavedEdits = holds || doc.hasUnwrittenEdits
                self.autosave?.settled()
                if self.hasUnsavedEdits { self.autosave?.changed(isDirty: true) }
                if doc.edit { self.sayWhatIsUnsaved() }
                self.saySaved(true, completion: completion)
            }
        }
    }

    /// The file is not the one the edits began with, so they go to a place the reader picks, and
    /// the document goes on there.
    func saveToNewPlace(completion: ((Bool) -> Void)?) {
        exportCopy { [weak self] place in
            guard let self, let document = self.document, let place else {
                completion?(false)

                return
            }

            document.move(to: place)
            self.receivedAsCopy = false
            self.saveContent(completion: completion)
        }
    }

    func saySaved(_ success: Bool, completion: ((Bool) -> Void)?) {
        if success, document?.hasDroppedEdits == true {
            showToast(message: NSLocalizedString("edits_dropped", comment: ""), seconds: 4, kind: .warning)
        } else if success, receivedAsCopy {
            showToast(
                message: NSLocalizedString("toast_edit_status_saved_copy", comment: ""), seconds: 4, kind: .success)
        } else if success {
            showToast(
                message: NSLocalizedString("toast_edit_status_saved", comment: ""), seconds: 1.5, kind: .success)
        } else {
            sayNotSaved()
        }
        if success { receivedAsCopy = false }

        completion?(success)
    }

    func sayNotSaved() {
        showToast(message: NSLocalizedString("toast_error_save_failed", comment: ""), seconds: 3, kind: .failure)
    }
}
