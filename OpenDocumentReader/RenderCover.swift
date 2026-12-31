import UIKit

/// Over the web view while the document is rendered again: the old page, or the colour of the next
/// one where the web view changes shape. A new render is blank until its pages are laid out.
final class RenderCover: UIView {

    /// A render that never finishes must not freeze the page.
    static var limit: TimeInterval = 10

    private let page: UIView
    /// Counts the covers, so that what ends an earlier one leaves a later one up.
    private var generation = 0

    init(over page: UIView) {
        self.page = page
        super.init(frame: .zero)

        isHidden = true
        clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        page.superview?.insertSubview(self, aboveSubview: page)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: page.topAnchor),
            leadingAnchor.constraint(equalTo: page.leadingAnchor),
            trailingAnchor.constraint(equalTo: page.trailingAnchor),
            bottomAnchor.constraint(equalTo: page.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isUp: Bool { !isHidden }

    /// The colour over the page, where it is not a picture of it.
    var color: UIColor? { isUp && subviews.isEmpty ? backgroundColor : nil }

    /// A picture taken at another shape gives way to the colour.
    func show(_ color: UIColor) {
        put(up: nil, over: color)
    }

    /// Keeps what is on screen, over `color`. One that is up already stays.
    func showPage(over color: UIColor?) {
        guard isHidden || alpha < 1 else { return staysUp() }
        guard !page.bounds.isEmpty else { return }

        // drawn into an image: a snapshot view of a web view shows what it paints next
        let picture = UIGraphicsImageRenderer(bounds: page.bounds).image { _ in
            page.drawHierarchy(in: page.bounds, afterScreenUpdates: false)
        }
        let imageView = UIImageView(image: picture)
        imageView.frame = CGRect(origin: .zero, size: page.bounds.size)
        put(up: imageView, over: color)
    }

    private func put(up picture: UIView?, over color: UIColor?) {
        // one fading out is put back
        layer.removeAllAnimations()
        subviews.forEach { $0.removeFromSuperview() }
        if let picture { addSubview(picture) }
        backgroundColor = color
        alpha = 1
        isHidden = false
        staysUp()
    }

    /// Starts the limit again for another render. One that is fading out goes on.
    func staysUp() {
        guard isUp, alpha == 1 else { return }

        generation += 1
        let generation = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit) { [weak self] in
            if self?.generation == generation { self?.fade() }
        }
    }

    func fade() {
        guard isUp else { return }

        generation += 1
        let generation = generation
        UIView.animate(withDuration: 0.15, animations: { self.alpha = 0 }) { [weak self] _ in
            guard let self, self.generation == generation else { return }

            self.isHidden = true
            self.subviews.forEach { $0.removeFromSuperview() }
        }
    }
}
