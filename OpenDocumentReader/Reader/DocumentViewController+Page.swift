import UIKit
import WebKit

/// What the page says by itself, and the reader does about it.
extension DocumentViewController: WKScriptMessageHandler {

    func setUpPageMessages() {
        webview.configuration.userContentController.add(
            PageMessageHandler(self), name: PageMessage.handlerName)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url, isDocumentPage(url),
            let message = PageMessage(message)
        else { return }

        switch message {
        case .ready:
            showTheSelectedSheet()
            goToPlace()
        case .editsChanged(let hasEdits, let history): editsChanged(hasEdits: hasEdits, history)
        case .marksChanged(let count, let history): marksChanged(count: count, history)
        case .turned(let page): pageTurned(to: page)
        case .cellsStale(let sheet, let count): cellsGotStale(count, in: sheet)
        case .searched(let result): search.show(result)
        case .readAloud(let block): readAloud.receive(block)
        case .presenting(let slide): slideShowChanged(slide: slide)
        // a signature disarms itself once it is placed
        case .markerArmed(let marker): tools.showArmedMarker(marker)
        case .penArmed(let pen): tools.showArmedPen(pen)
        case .editRefused(let reason, let inSheet): editRefused(reason: reason, inSheet: inSheet)
        case .selectionChanged(let selection): tools.show(selection)
        }
    }

    func editsChanged(hasEdits: Bool, _ history: PageMessage.History) {
        // the page is without them as soon as a save takes them
        let areOnTheirWay = hasUnsavedEdits && document?.isTakingEdits == true
        hasUnsavedEdits = hasEdits || document?.hasUnwrittenEdits == true || areOnTheirWay
        setHistory(history)
        autosave?.changed(isDirty: hasUnsavedEdits)
        // an undo can bring a sheet back, or take one
        readSheetNames()
        updateOverview()
        renderPicturesSoon()
    }

    func marksChanged(count: Int, _ history: PageMessage.History) {
        hasUnsavedEdits = count > 0 || document?.hasUnwrittenEdits == true || document?.hasSavedMarks == true
        autosave?.changed(isDirty: hasUnsavedEdits)
        setHistory(history)
        updateOverview()
    }

    func pageTurned(to page: Int?) {
        // the overview knows the page it went to
        if overviewJumped.timeIntervalSinceNow < -1 { updateOverview(follows: true) }

        guard let document, document.sheetsShareOnePage, let page, page != document.page else { return }

        readAloud.stop()
        document.sheetsChanged(document.pageNames, page: page)
    }

    func cellsGotStale(_ count: Int, in sheet: Int) {
        if count > staleCells[sheet, default: 0] {
            // the free app computes totals on Save; Pro keeps them live
            let key = Features.advancedEditing ? "edit_cells_stale" : "edit_cells_stale_lite"
            let message = String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), count)
            showToast(message: message, seconds: 3)
        }
        staleCells[sheet] = count
        if count > 0 { hasOldResults = true }
    }

    /// The page refused an edit. In Lite, an edit out of scope offers Pro: in
    /// a sheet that edit is a typed formula.
    func editRefused(reason: String, inSheet: Bool) {
        overviewTarget = nil

        if reason == "outOfScope", Features.advancedEditing, renderWhenEditEnds {
            showUnlockedEditing()

            return
        }

        if reason == "outOfScope", !Features.advancedEditing {
            guard !hasOfferedProForThisEdit else { return }
            hasOfferedProForThisEdit = true

            offerPro(inSheet ? .sheet : document?.isPresentation == true ? .slides : .formatting)

            return
        }

        let key: String
        switch reason {
        case "newLine": key = "edit_refused_new_line"
        case "formula": key = "edit_refused_formula"
        case "formulaInput": key = "edit_refused_formula_input"
        case "formulaInvalid": key = "edit_refused_formula_invalid"
        case "array": key = "edit_refused_array"
        case "rich", "shapes": key = "edit_refused_rich"
        case "readOnly": key = "edit_refused_read_only"
        case "range": key = "edit_refused_range"
        case "sheetCut": key = "edit_refused_sheet_cut"
        case "lastPage":
            key = document?.isPresentation == true ? "edit_refused_last_slide" : "edit_refused_last_page"
        default: key = "edit_refused_generic"
        }

        AnalyticsManager.shared.report("edit_refused", parameters: ["reason": reason])

        // the cut sheet is said once, as the edit starts, so it stays longer
        let seconds: Double = reason == "sheetCut" ? 3 : 1.5
        showToast(key, seconds: seconds)
    }
}
