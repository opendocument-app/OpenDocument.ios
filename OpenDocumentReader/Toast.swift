import UIKit

/// A short message over whatever is on screen. It takes no touches, nothing waits for it, and it
/// stays while the screen under it changes. The view covers the window; what shows is the bubble.
final class Toast: UIView {

    enum Kind {
        case hint, success, warning, failure

        fileprivate var icon: (symbol: String, color: UIColor)? {
            switch self {
            case .hint: return nil
            case .success: return ("checkmark.circle.fill", .systemGreen)
            case .warning: return ("exclamationmark.triangle.fill", .systemOrange)
            case .failure: return ("xmark.octagon.fill", .systemRed)
            }
        }
    }

    /// The one on screen. A new one takes its place.
    private(set) static weak var current: Toast?

    let message: String
    let bubble = UIView()

    static func show(_ message: String, kind: Kind = .hint, seconds: Double, in window: UIWindow) {
        current?.removeFromSuperview()

        let toast = Toast(message, kind: kind)
        current = toast
        toast.place(in: window)
        UIAccessibility.post(notification: .announcement, argument: message)

        toast.alpha = 0
        UIView.animate(withDuration: 0.2) { toast.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak toast] in
            UIView.animate(withDuration: 0.3) {
                toast?.alpha = 0
            } completion: { _ in
                toast?.removeFromSuperview()
            }
        }
    }

    private init(_ message: String, kind: Kind) {
        self.message = message
        super.init(frame: .zero)

        isUserInteractionEnabled = false
        bubble.backgroundColor = UIColor(white: 0.15, alpha: 0.95)
        bubble.layer.cornerRadius = 14
        bubble.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bubble)

        let label = UILabel()
        label.text = message
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [label])
        row.spacing = 10
        row.alignment = .center
        if let icon = kind.icon {
            let image = UIImageView(image: UIImage(systemName: icon.symbol))
            image.tintColor = icon.color
            image.setContentHuggingPriority(.required, for: .horizontal)
            image.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.insertArrangedSubview(image, at: 0)
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        bubble.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -16),
            row.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    /// The bubble goes to the bottom, above the keyboard.
    private func place(in window: UIWindow) {
        frame = window.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(self)

        let area = safeAreaLayoutGuide
        let height: NSLayoutConstraint
        if #available(iOS 15.0, *) {
            // its own guide, because that of a window stays empty
            height = bubble.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor, constant: -24)
        } else {
            // without the guide the keyboard would hide it at the bottom
            height = bubble.centerYAnchor.constraint(equalTo: area.centerYAnchor)
        }
        NSLayoutConstraint.activate([
            height,
            bubble.centerXAnchor.constraint(equalTo: area.centerXAnchor),
            bubble.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: area.leadingAnchor, constant: 16),
        ])
    }
}

extension UIViewController {

    /// Says the text under `key` for a moment.
    func showToast(_ key: String, seconds: Double) {
        showToast(message: NSLocalizedString(key, comment: ""), seconds: seconds)
    }

    func showToast(message: String, seconds: Double, kind: Toast.Kind = .hint) {
        // a screen that is gone has nobody to tell
        guard let window = viewIfLoaded?.window else { return }

        Toast.show(message, kind: kind, seconds: seconds, in: window)
    }
}
