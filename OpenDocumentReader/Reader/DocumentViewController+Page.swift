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
        case .editsChanged(let hasEdits, let history): session.editsChanged(hasEdits: hasEdits, history)
        case .marksChanged(let count, let history): session.marksChanged(count: count, history)
        case .turned(let page): pageTurned(to: page)
        case .cellsStale(let sheet, let count): session.cellsGotStale(count, in: sheet)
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

    func pageTurned(to page: Int?) {
        // the overview knows the page it went to
        if overviewJumped.timeIntervalSinceNow < -1 { updateOverview(follows: true) }

        guard let document, document.sheetsShareOnePage, let page, page != document.page else { return }

        readAloud.stop()
        document.sheetsChanged(document.pageNames, page: page)
    }

    /// The page refused an edit. In Lite, an edit out of scope offers Pro: in
    /// a sheet that edit is a typed formula.
    func editRefused(reason: String, inSheet: Bool) {
        overviewTarget = nil

        if reason == "outOfScope", Features.advancedEditing, session.rendersAgainAtTheEnd {
            showUnlockedEditing()

            return
        }

        if reason == "outOfScope", !Features.advancedEditing {
            guard !session.hasOfferedPro else { return }
            session.hasOfferedPro = true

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
