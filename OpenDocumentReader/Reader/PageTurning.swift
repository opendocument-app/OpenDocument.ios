import UIKit

/// Taps on the sides and sideways swipes, which turn a page shown on its own.
final class PageTurning: NSObject, UIGestureRecognizerDelegate {

    private let page: DocumentPage
    private let isOnePageShown: () -> Bool
    private let isEditing: () -> Bool

    init(_ page: DocumentPage, isOnePageShown: @escaping () -> Bool, isEditing: @escaping () -> Bool) {
        self.page = page
        self.isOnePageShown = isOnePageShown
        self.isEditing = isEditing
        super.init()

        let next = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
        next.direction = .left
        let previous = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
        previous.direction = .right
        for gesture in [UITapGestureRecognizer(target: self, action: #selector(tapped(_:))), next, previous] {
            gesture.delegate = self
            page.webview.addGestureRecognizer(gesture)
        }
    }

    /// Not on a zoomed page, which pans instead. During an edit a tap sets the caret or a mark, and
    /// only a swipe turns the page.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let scrollView = page.webview.scrollView

        return isOnePageShown() && (!isEditing() || gestureRecognizer is UISwipeGestureRecognizer)
            && scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    /// The left third goes back, the right third on; the middle is the page's own.
    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let x = gesture.location(in: page.webview).x
        let third = page.webview.bounds.width / 3

        if x < third {
            page.turn(by: -1)
        } else if x > 2 * third {
            page.turn(by: 1)
        }
    }

    /// A swipe to the left brings the next page in from the right.
    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        swipe(by: gesture.direction == .left ? 1 : -1)
    }

    func swipe(by offset: Int) {
        if isEditing() {
            page.turnUnlessInUse(by: offset)
        } else {
            page.turn(by: offset)
        }
    }
}
