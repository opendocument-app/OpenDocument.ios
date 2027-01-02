import UIKit

/// The screen that a document is edited on.
protocol EditSessionHost: UIViewController {
    var document: Document? { get }
    var page: DocumentPage { get }
    var tools: EditTools { get }
    var sheetTools: SheetTools { get }
    var isEditingDocument: Bool { get }
    /// See ``ReaderBar/State/canMark``.
    var canMark: Bool { get }
    var canSave: Bool { get set }
    /// Whether the page adds, moves and removes sheets.
    var takesSheets: Bool { get set }

    func showTools(_ layout: EditToolBar.Layout?)
    func showHistory(_ history: PageMessage.History)
    func unsavedEditsChanged()
    func readSheetNames()
    func updateOverview(follows: Bool)
    func renderPicturesSoon()
    func askAgainForThePassword()
    func giveUp(on doc: Document, with outcome: FailedToOpen, code: Int)

    func keepPlace(_ change: @escaping () -> Void)
    func readPosition(_ then: @escaping (ReadingPosition?) -> Void)
    func returnTo(_ position: ReadingPosition, in document: Document)
}

/// The editing of a reader's document: what is not saved yet, and what is asked before it goes.
/// A reader has one for as long as it lives, and each edit begins in it anew.
final class EditSession {

    weak var host: EditSessionHost?

    /// Whether the current page's editing tools are ready.
    var isReady = false
    /// Runs once the edit is ready.
    var whenReady: (() -> Void)?
    /// Whether the edit starts as soon as the page is up: a document New just made.
    var startsWhenShown = false
    /// Puts the page that loads next back into the mode.
    var resumesAfterLoad = false

    /// Whether the page holds edits or marks that only it has, which leaving
    /// would lose.
    var hasUnsavedEdits = false {
        didSet {
            host?.canSave = hasUnsavedEdits
            if hasUnsavedEdits != oldValue { host?.unsavedEditsChanged() }
        }
    }

    /// Whether the Pro offer was shown during this edit, so it shows once.
    var hasOfferedPro = false
    /// The pass came during this edit, and the page still has Lite's editing scope. The scope is
    /// decided while translating, so leaving the edit renders the page again.
    var rendersAgainAtTheEnd = false
    /// How many formula cells of each sheet the edits so far left out of date; said each time a
    /// number grows.
    var staleCells: [Int: Int] = [:]
    /// Whether the page may show old results of formulas. Only a new render takes that back: the
    /// counts go to zero as soon as a save or a copy takes the edits.
    var hasOldResults = false

    /// Keeps checkpoints while the document is edited - see EditSession+Kept.
    var autosave: Autosave?
    /// What there is to say about unsaved changes, under the bar.
    let noticeBar = NoticeBar()
    /// Said once the edit is back after the page's process ended.
    var restoredNotice: String?
    /// The document shows its file, because the unsaved changes did not open.
    var restoreFailed = false
    /// Whether another app handed over a copy. The first save says that its file stays as it was.
    var receivedAsCopy = false

    var document: Document? { host?.document }

    /// Turns the mode on in the page already on screen and shows its tools. A
    /// plain text file takes no formatting, so it gets no strip. A csv states
    /// that its cells take no style, so it gets only the row and column tools.
    func begin() {
        host?.tools.begin()
        hasOfferedPro = false
        hasUnsavedEdits = document?.hasUnwrittenEdits == true
        startAutosave()
        sayWhatIsUnsaved()
        staleCells = [:]
        isReady = false
        host?.showHistory(.init())

        if document?.isAnnotatable == true {
            host?.showTools(.pdf)
            host?.showToast("mark_hint", seconds: 2)
            becameReady()

            return
        }

        host?.page.startEditing { [weak self] capabilities in
            guard let self, let host = self.host, host.isEditingDocument else { return }

            let abilities = capabilities.abilities
            host.tools.bar.abilities = abilities
            host.showTools(host.tools.layout(for: capabilities))
            host.tools.showTable()
            // locked, they offer Pro
            host.sheetTools.isLocked = !host.tools.bar.advancedEditing
            host.takesSheets =
                host.document?.sheetsShareOnePage == true && abilities.gestures.contains("insertSheet")
            self.becameReady()
        }
    }

    /// The tools are up, which is what a screenshot of an edit waits for.
    func becameReady() {
        isReady = true
        host?.updateOverview(follows: false)
        if let run = whenReady {
            whenReady = nil
            DispatchQueue.main.async(execute: run)
        }

        if ScreenshotMode.screen?.isEdit == true, let host {
            ScreenshotMode.markReady(host.view)
        }
    }

    /// A new render takes the editing scope there is now, and computes formulas.
    func rendersAnew() {
        rendersAgainAtTheEnd = false
        hasOldResults = false
    }

    // MARK: - what the page says

    func editsChanged(hasEdits: Bool, _ history: PageMessage.History) {
        // the page is without them as soon as a save takes them
        let areOnTheirWay = hasUnsavedEdits && document?.isTakingEdits == true
        hasUnsavedEdits = hasEdits || document?.hasUnwrittenEdits == true || areOnTheirWay
        host?.showHistory(history)
        autosave?.changed(isDirty: hasUnsavedEdits)
        // an undo can bring a sheet back, or take one
        host?.readSheetNames()
        host?.updateOverview(follows: false)
        host?.renderPicturesSoon()
    }

    func marksChanged(count: Int, _ history: PageMessage.History) {
        hasUnsavedEdits = count > 0 || document?.hasUnwrittenEdits == true || document?.hasSavedMarks == true
        autosave?.changed(isDirty: hasUnsavedEdits)
        host?.showHistory(history)
        host?.updateOverview(follows: false)
    }

    func cellsGotStale(_ count: Int, in sheet: Int) {
        if count > staleCells[sheet, default: 0] {
            // the free app computes totals on Save; Pro keeps them live
            let key = Features.advancedEditing ? "edit_cells_stale" : "edit_cells_stale_lite"
            let message = String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), count)
            host?.showToast(message: message, seconds: 3)
        }
        staleCells[sheet] = count
        if count > 0 { hasOldResults = true }
    }

    // MARK: - the end

    /// Without changes the page on screen is the file, so the mode only goes
    /// off. With them: save, discard, or stay.
    func leaveEdit() {
        guard hasUnsavedEdits else {
            // the pass came during the edit and the Pro tools need a new render, or the file changed
            if rendersAgainAtTheEnd || document?.isChangedOutside == true {
                host?.keepPlace { [weak self] in self?.document?.endEdit(renderingAgain: true) }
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
                        self.host?.keepPlace { self.document?.endEdit(renderingAgain: true) }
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
                self?.host?.askAgainForThePassword()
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

        host?.present(alert, animated: true)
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
        host?.present(alert, animated: true)
    }

    /// Reads the document off disk again, which drops the edit, and leaves edit
    /// mode with it — the only way back to reading without saving.
    func discardChanges() {
        AnalyticsManager.shared.report("menu_edit_discard")

        dropChanges()
        host?.keepPlace { [weak self] in self?.document?.edit = false }
    }

    /// Reads the document again and goes on editing it, at the same place.
    func renderAgainInTheEdit() {
        resumesAfterLoad = true
        host?.keepPlace { [weak self] in self?.document?.reload() }
    }
}
