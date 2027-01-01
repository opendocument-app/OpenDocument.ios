import UIKit

/// An edit from its beginning to its end.
extension DocumentViewController {

    /// Toggle editing, confirming unsaved changes before leaving.
    @IBAction func toggleEdit(_ sender: UIBarButtonItem) {
        if isEditingDocument {
            leaveEdit()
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

    /// Turns the mode on in the page already on screen and shows its tools. A
    /// plain text file takes no formatting, so it gets no strip. A csv states
    /// that its cells take no style, so it gets only the row and column tools.
    func beginEditSession() {
        tools.begin()
        hasOfferedProForThisEdit = false
        hasUnsavedEdits = document?.hasUnwrittenEdits == true
        startAutosave()
        sayWhatIsUnsaved()
        staleCells = [:]
        isEditSessionReady = false
        setHistory(.init())

        if document?.isAnnotatable == true {
            showTools(.pdf)
            showToast("mark_hint", seconds: 2)
            editSessionReady()

            return
        }

        page.startEditing { [weak self] capabilities in
            guard let self, self.isEditingDocument else { return }

            let abilities = capabilities.abilities
            self.editToolBar.abilities = abilities
            self.showTools(self.tools.layout(for: capabilities))
            self.tools.showTable()
            // locked, they offer Pro
            self.sheetTools.isLocked = !self.editToolBar.advancedEditing
            self.takesSheets =
                self.document?.sheetsShareOnePage == true && abilities.gestures.contains("insertSheet")
            self.editSessionReady()
        }
    }

    /// The tools are up, which is what a screenshot of an edit waits for.
    func editSessionReady() {
        isEditSessionReady = true
        updateOverview()
        if let run = whenEditIsReady {
            whenEditIsReady = nil
            DispatchQueue.main.async(execute: run)
        }

        if ScreenshotMode.screen?.isEdit == true {
            ScreenshotMode.markReady(view)
        }
    }

    func setHistory(_ history: PageMessage.History) {
        bar.undoButton.isEnabled = history.canUndo
        bar.redoButton.isEnabled = history.canRedo
        editToolBar.setHistory(canUndo: history.canUndo, canRedo: history.canRedo)
    }

    @objc func undoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_undo")

        document.map { page.undo($0.pageEdits) }
    }

    @objc func redoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_redo")

        document.map { page.redo($0.pageEdits) }
    }

    /// Without changes the page on screen is the file, so the mode only goes
    /// off. With them: save, discard, or stay.
    func leaveEdit() {
        guard hasUnsavedEdits else {
            // the pass came during the edit and the Pro tools need a new render, or the file changed
            if renderWhenEditEnds || document?.isChangedOutside == true {
                keepPlace { [weak self] in self?.document?.endEdit(renderingAgain: true) }
            } else {
                document?.endEdit(renderingAgain: false)
            }

            return
        }

        confirmLeavingEdits(
            save: {
                self.saveThePage { success, rendersAgain in
                    guard success else { return }
                    // typed while the save ran
                    guard !self.hasUnsavedEdits else { return self.leaveEdit() }
                    if rendersAgain {
                        self.keepPlace { self.document?.endEdit(renderingAgain: true) }
                    } else {
                        self.document?.endEdit(renderingAgain: false)
                    }
                }
            },
            discard: { self.discardChanges() })
    }

    func confirmLeavingEdits(save: @escaping () -> Void, discard: @escaping () -> Void) {
        AnalyticsManager.shared.report("show_alert_unsaved_changes")

        let alert = UIAlertController(
            title: NSLocalizedString("alert_unsaved_changes", comment: ""),
            message: NSLocalizedString("alert_save_now", comment: ""), preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel) { [weak self] _ in
                self?.askAgainForThePassword()
            })
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("no", comment: ""), style: .destructive,
                handler: { _ in
                    AnalyticsManager.shared.report("alert_unsaved_changes_no")

                    discard()
                }))
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("yes", comment: ""), style: .default,
                handler: { _ in
                    AnalyticsManager.shared.report("alert_unsaved_changes_yes")

                    save()
                }))

        present(alert, animated: true)
    }

    /// The menu's row sits beside harmless ones, and a discard cannot be undone.
    func confirmDiscardingChanges() {
        guard hasUnsavedEdits else { return discardChanges() }

        let alert = UIAlertController(
            title: NSLocalizedString("alert_unsaved_changes", comment: ""), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel))
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("menu_discard_changes", comment: ""), style: .destructive) {
                [weak self] _ in self?.discardChanges()
            })
        present(alert, animated: true)
    }

    /// Reads the document off disk again, which drops the edit, and leaves edit
    /// mode with it — the only way back to reading without saving.
    func discardChanges() {
        AnalyticsManager.shared.report("menu_edit_discard")

        dropChanges()
        keepPlace { [weak self] in self?.document?.edit = false }
    }

    /// Reads the document again and goes on editing it, at the same place.
    func renderAgainInTheEdit() {
        resumesEditAfterLoad = true
        keepPlace { [weak self] in self?.document?.reload() }
    }

    /// Nothing can be asked of the page until it is rendered again.
    func pageDied() {
        isEditSessionReady = false
        readAloud.stop()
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
