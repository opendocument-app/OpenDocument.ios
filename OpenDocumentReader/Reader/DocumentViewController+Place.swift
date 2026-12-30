import UIKit
import WebKit

/// Where the reader is in the document, kept across a new render, and the cover over the page until it is there.
extension DocumentViewController {

    /// Keeps what is on screen until ``uncoverWhenPainted(_:)``: a document's page, not "loading" or
    /// a message. Or the colour of the next one, where the web view changes shape.
    func coverPage(with color: UIColor? = nil) {
        if let color {
            cover.show(color)
        } else if hasRenderedDocument, documentNavigation != nil {
            cover.showPage(over: webview.underPageBackgroundColor)
        } else {
            cover.staysUp()
        }
        // one already up waits for this render, not the one before
        isNewRenderPainted = false
    }

    /// Once the page's pages are shown and a frame has been drawn with them. odrcore hides a
    /// paginated document until its first pages fill the view.
    func uncoverWhenPainted(_ navigation: WKNavigation) {
        guard cover.isUp else { return }

        page.waitUntilPainted { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.isNewRenderPainted = true
            self.uncoverIfSettled()
        }
    }

    /// A page going back to its top is there already.
    func uncoverIfSettled() {
        guard isNewRenderPainted, !isGoingToPlace else { return }

        cover.fade()
    }

    // MARK: - the place

    /// A tab tapped while the page was loading could not turn it.
    func showTheSelectedSheet() {
        guard let document, document.sheetsShareOnePage else { return }

        if positionToRestore?.place.page != document.page {
            positionToRestore = nil
        }
        page.show(firstSheet: document.page)
    }

    /// Takes the page to where the reader was. The cover stays until it is there.
    func goToPlace() {
        guard let place = positionToRestore?.place else { return }

        positionToRestore = nil
        guard !place.isTop else { return }

        isGoingToPlace = true
        let navigation = documentNavigation
        page.go(to: place) { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.isGoingToPlace = false
            self.uncoverIfSettled()
        }
    }

    /// Hands over where the reader is in odrcore's page on screen. Nil for a page of the system's
    /// and for a message.
    func readPosition(_ then: @escaping (ReadingPosition?) -> Void) {
        // a page still loading is not where the reader is yet
        if let positionToRestore {
            then(positionToRestore)

            return
        }
        guard let document, let webview, let url = webview.url, isDocumentPage(url) else {
            then(nil)

            return
        }

        let tab = document.page
        page.readPlace { place in
            then(place.map { ReadingPosition(tab: tab, place: $0) })
        }
    }

    /// Runs `change`, which renders the document again, so that it opens at the place on screen.
    func keepPlace(_ change: @escaping () -> Void) {
        let document = document
        readPosition { [weak self] position in
            guard let self, self.document === document else { return }

            self.positionToRestore = position
            change()
        }
    }

    /// The next render of `document` opens there.
    func returnTo(_ position: ReadingPosition, in document: Document) {
        positionToRestore = position
        document.page = position.tab
    }

    @objc func rememberPosition() {
        guard let file = document?.fileURL else { return }

        readPosition { position in
            guard let position else { return }

            ReadingPositions.remember(position, of: file)
        }
    }

    /// Loads the page again after its process ended. A dead page cannot say where the reader is, so
    /// it opens at the place known last.
    func showPageAgain() {
        pageDied()
        guard let document, document.result != nil else { return }

        if isPresenting { coverPage(with: .black) }
        if isPresenting, let presentedSlide {
            positionToRestore = ReadingPosition(tab: document.page, place: .init(page: presentedSlide))
        } else {
            positionToRestore = ReadingPositions.position(of: document.fileURL)
        }
        documentUpdateContent(document)
    }
}

/// Keeps the reader's place whenever a scroll ends, for a page that ends without a word.
extension DocumentViewController: UIScrollViewDelegate {

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { rememberPosition() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        rememberPosition()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        rememberPosition()
    }
}
