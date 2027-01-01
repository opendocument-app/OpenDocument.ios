import UIKit
import UniformTypeIdentifiers
import WebKit

/// What the web view asks and reports: where links lead, which answers count, and when a page is up.
extension DocumentViewController: WKNavigationDelegate, WKUIDelegate {

    /// Open served links in this web view and external links in their system app.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }

        if document?.serves(url) == true {
            webView.load(navigationAction.request)
        } else if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }

        return nil
    }

    /// Rendering is lazy, so main-frame HTTP failures count as document failures.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard navigationResponse.isForMainFrame, let doc = document else {
            decisionHandler(.allow)

            return
        }

        if !navigationResponse.canShowMIMEType {
            decisionHandler(.cancel)

            // the system could not draw it after all, so fall back to odrcore's
            if let page = corePageInReserve {
                corePageInReserve = nil

                documentNavigation = webview.load(URLRequest(url: page))

                return
            }

            giveUp(on: doc, with: .unsupported, code: 0)

            return
        }

        corePageInReserve = nil
        // the system's page is not odrcore's, and the place belongs to odrcore's
        if navigationResponse.response.url?.isFileURL == true {
            positionToRestore = nil
        }

        guard let response = navigationResponse.response as? HTTPURLResponse,
            response.statusCode >= 400,
            let url = response.url, doc.serves(url)
        else {
            decisionHandler(.allow)

            return
        }

        decisionHandler(.cancel)

        giveUp(on: doc, with: .broken, code: response.statusCode)
    }

    /// The page never arrived. Only what odrcore serves counts: a link out of a
    /// document that fails is the web's problem.
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        pageFailed(error)
    }

    func pageFailed(_ error: Error) {
        guard let doc = document, let url = webview.url, doc.serves(url) else { return }
        guard !isOurOwnDoing(error) else { return }

        CrashManager.shared.log(error)

        giveUp(on: doc, with: .broken, code: (error as NSError).code)
    }

    /// Whether the reader stopped this load itself: turning a page cancels the
    /// one before it, and a response answered with `.cancel` lands here too.
    func isOurOwnDoing(_ error: Error) -> Bool {
        let error = error as NSError

        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return true }

        // WebKitErrorFrameLoadInterruptedByPolicyChange, which has no constant
        return error.domain == "WebKitErrorDomain" && error.code == 102
    }

    /// The page that was read is gone.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        readAloud.stop()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // by now the web view may name the page it loads next, which cannot be edited yet
        if let messageNavigation, navigation === messageNavigation { return }

        updateEditButton()
        updateSearchButton()

        if let documentNavigation, navigation === documentNavigation {
            if resumesEditAfterLoad {
                resumesEditAfterLoad = false
                if document?.edit == true { beginEditSession() }
            }

            hasRenderedDocument = true
            overviewRenewed()
            // rendered while presenting: the show uncovers the page itself
            if isPresenting {
                startSlideShow()
            } else {
                uncoverWhenPainted(navigation)
            }

            if ScreenshotMode.screen != nil { stageScreenshotWhenSettled(navigation) }

            if editsWhenShown {
                editsWhenShown = false
                if canEdit, document?.edit == false {
                    editDocument()
                }
            } else {
                offerKeptChanges()
            }

            // a document opened from another app gets the trial's screens once it is up
            trialScreenMayBeDue()
        }
    }

    /// Offered for the documents that can be edited, whether or not one is being
    /// edited right now — the button is the way both into an edit and out of it.
    func updateEditButton() {
        let isTranslatedPage = webview.url.map(isDocumentPage) ?? false
        let isLocked = document?.isLockedByPassword ?? false
        let canMark = isTranslatedPage && (document?.isAnnotatable ?? false)
        bar.state.isLocked = isLocked
        bar.state.canMark = canMark
        bar.state.canEdit = isTranslatedPage && (document?.isEditable ?? false || isLocked || canMark)
        isEditingDocument = document?.edit ?? false
    }

    /// Ask the translated page whether it supports search.
    func updateSearchButton() {
        guard let url = webview.url, isDocumentPage(url) else {
            canSearch = false
            return
        }

        page.canSearch { [weak self] canSearch in
            guard self?.webview.url == url else { return }
            self?.canSearch = canSearch
        }
    }

    /// Whether the web view shows the document, not a message or the system's own rendering.
    var showsDocumentPage: Bool { webview.url.map(isDocumentPage) ?? false }

    /// An anchor in the document stays on the same page.
    func isDocumentPage(_ url: URL) -> Bool {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return document?.result != nil && components?.url == document?.result
    }

    // MARK: - loading

    func documentUpdateContent(_ doc: Document) {
        guard let url = doc.result else {
            // a new render: it takes the editing scope there is now
            renderWhenEditEnds = false
            hasOldResults = false
            if editToolBar.advancedEditing != Features.advancedEditing {
                editToolBar.advancedEditing = Features.advancedEditing
            }
            editToolBar.trialDays = Trial.shared.daysLeft

            coverPage()
            documentNavigation = nil
            loadMessage("<h1>\(NSLocalizedString("loading", comment: ""))</h1>")

            return
        }

        // another tab than the one that was left has no place to go back to
        if positionToRestore?.tab != doc.page {
            positionToRestore = nil
        }
        isGoingToPlace = false
        // its first paint is at the page already, or at the sheet
        let page = doc.sheetsShareOnePage ? (doc.page > 0 ? doc.page : nil) : positionToRestore?.place.pageToOpen
        if doc.sheetsShareOnePage {
            // 1.57 and before had a page per sheet, so its place says no sheet
            positionToRestore?.place.page = doc.page
        }

        // the system gets the first go, with odrcore's page kept in reserve
        if systemDrawsItBetter(doc) {
            corePageInReserve = ReadingPosition.url(url, at: page)

            canEdit = false
            bar.state.canMark = false
            canSearch = false
            documentNavigation = webview.loadFileURL(doc.fileURL, allowingReadAccessTo: doc.fileURL)

            return
        }

        documentNavigation = self.webview.load(URLRequest(url: ReadingPosition.url(url, at: page)))
    }

    /// Loading and error pages follow system appearance.
    func loadMessage(_ body: String) {
        messageNavigation = webview.loadHTMLString(
            "<html><head><meta name=\"color-scheme\" content=\"light dark\"></head><body>\(body)</body></html>",
            baseURL: nil)
    }

    /// Prefer WebKit for HTML, iWork and composite archives, with odrcore as fallback.
    func systemDrawsItBetter(_ doc: Document) -> Bool {
        let ext = doc.fileURL.pathExtension.lowercased()

        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return false }

        return Self.webPageTypes.contains(where: type.conforms(to:))
            || Self.iWorkExtensions.contains(ext)
            || (doc.isArchive && type.conforms(to: .compositeContent))
    }

    /// Both, because `public.xhtml` conforms to xml rather than to html — and
    /// xml is what a flat ODF is, which odrcore does render.
    private static let webPageTypes: [UTType] = [.html, UTType("public.xhtml")].compactMap { $0 }

    private static let iWorkExtensions: Set<String> = ["pages", "numbers", "key"]

    // MARK: - for a screenshot

    /// A picture taken while the pages are laid out shows them half empty.
    func stageScreenshotWhenSettled(_ navigation: WKNavigation) {
        page.waitUntilSettled { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.stageScreenshot()
        }
    }

    /// Puts the document into the state its screenshot is of, and only then
    /// says it is ready. A picture of a search is a picture of its hits.
    func stageScreenshot() {
        switch ScreenshotMode.screen {
        // Use the text document for the search screenshot.
        case .text:
            let query = ScreenshotMode.query
            // the hits are the picture
            search.search(query) { [weak self] in
                guard let self else { return }

                ScreenshotMode.markReady(self.view)
            }

            return

        case .edit, .editLite:
            // ready once the tools are up, which `beginEditSession` says
            editDocument()

            return

        default:
            break
        }

        ScreenshotMode.markReady(view)
    }
}
