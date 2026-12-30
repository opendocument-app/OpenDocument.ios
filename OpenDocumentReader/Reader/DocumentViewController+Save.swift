import UIKit

/// Saves, and says how it went.
extension DocumentViewController {

    /// Saves, and stays in the edit.
    @objc func saveTapped(_ sender: UIBarButtonItem) {
        saveAndStay()
    }

    func saveAndStay(completion: ((Bool) -> Void)? = nil) {
        // asked before the save, which resets the page's count of old formulas
        let rendersAgain = rendersAfterSave
        saveContent { success in
            guard success else {
                completion?(false)
                return
            }

            self.askWhetherToRender(rendersAgain) { rendersAgain in
                if rendersAgain {
                    // what came since the save stays in the page as it is
                    self.document?.pageHoldsEdits(stopping: true) { holds in
                        if !holds { self.renderAgainInTheEdit() }
                    }
                }

                completion?(true)
            }
        }
    }

    /// Whether the page differs from the file once it is saved: a pdf's marks
    /// go into the file, formulas are computed, and a pass bought during the
    /// edit unlocks its tools.
    var rendersAfterSave: Bool {
        bar.state.canMark || staleCells > 0 || renderWhenEditEnds
    }

    /// Whether to render again after a save: where `rendersAfterSave` said so
    /// before it, the page shows edits that were dropped, or a sheet can hold old results.
    func askWhetherToRender(_ rendersAfterSave: Bool, then: @escaping (Bool) -> Void) {
        let rendersAfterSave = rendersAfterSave || document?.hasDroppedEdits == true
        guard !rendersAfterSave, let document, document.sheetsShareOnePage, document.pageNames.count > 1 else {
            then(rendersAfterSave)
            return
        }

        page.readsAcrossSheets(then)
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
