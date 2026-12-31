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
        let message: String
        let color: UIColor
        var seconds = 1.5
        if success, document?.hasDroppedEdits == true {
            self.receivedAsCopy = false
            message = NSLocalizedString("edits_dropped", comment: "")
            color = .orange
            seconds = 4
        } else if success, self.receivedAsCopy {
            self.receivedAsCopy = false
            message = NSLocalizedString("toast_edit_status_saved_copy", comment: "")
            color = .green
            seconds = 4
        } else if success {
            message = NSLocalizedString("toast_edit_status_saved", comment: "")
            color = .green
        } else {
            message = NSLocalizedString("toast_error_save_failed", comment: "")
            color = .red
        }

        self.showToast(message: message, seconds: seconds, color: color) {
            completion?(success)
        }
    }
}
