import UIKit

/// The readers one over the other. Each fills the window; side by side, the one in front shows only
/// its bar and its half, and the other is seen beside it.
final class PanesView: UIView {

    /// The half that is not in front, where the point is in it. It gets the touches there.
    var other: ((CGPoint) -> UIView?)?

    /// Over the half in front.
    private let activeLine = UIView()
    private let divider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        activeLine.backgroundColor = .tintColor
        divider.backgroundColor = .separator
        for line in [divider, activeLine] {
            line.isUserInteractionEnabled = false
            line.isHidden = true
            addSubview(line)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let other = other?(point) {
            return other.hitTest(convert(point, to: other), with: event)
        }

        return super.hitTest(point, with: event)
    }

    func showOne(_ front: UIView) {
        raise(front)
        activeLine.isHidden = true
        divider.isHidden = true
        front.layer.mask = nil
    }

    /// `top` is where the pages begin, under the bar.
    func showHalves(front: UIView, isFirst: Bool, middle: CGFloat, top: CGFloat) {
        raise(front)

        let half = CGRect(
            x: isFirst ? 0 : middle, y: top, width: isFirst ? middle : bounds.width - middle,
            height: bounds.height - top)
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: bounds.width, height: top))
        path.addRect(half)
        let mask = front.layer.mask as? CAShapeLayer ?? CAShapeLayer()
        if mask.path != path { mask.path = path }
        front.layer.mask = mask

        bringSubviewToFront(divider)
        bringSubviewToFront(activeLine)
        divider.isHidden = false
        divider.frame = CGRect(x: middle - 0.5, y: top, width: 1, height: bounds.height - top)
        activeLine.isHidden = false
        activeLine.frame = CGRect(x: half.minX, y: top, width: half.width, height: 3)
    }

    private func raise(_ front: UIView) {
        if subviews.last(where: { !$0.isHidden && $0 !== activeLine && $0 !== divider }) !== front {
            bringSubviewToFront(front)
        }
    }
}

/// Tells where a touch began, and leaves the touch alone.
final class TouchDown: UIGestureRecognizer {
    private let began: (CGPoint) -> Void

    init(_ began: @escaping (CGPoint) -> Void) {
        self.began = began
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { began(touch.location(in: view)) }
        state = .failed
    }
}
