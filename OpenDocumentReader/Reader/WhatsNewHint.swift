import UIKit

/// A hint over a document from another app that points at What's new. It goes by itself.
final class WhatsNewHint: UIButton {

    /// `onOpen` runs on a tap, once the hint is gone.
    convenience init(onOpen: @escaping () -> Void) {
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.title = NSLocalizedString("whats_new_hint_see", comment: "")
        configuration.subtitle = NSLocalizedString("whats_new_hint", comment: "")
        configuration.titleAlignment = .center
        self.init(configuration: configuration)

        accessibilityIdentifier = "whats-new-hint"
        titleLabel?.numberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        addAction(
            UIAction { [weak self] _ in
                self?.removeFromSuperview()
                onOpen()
            }, for: .primaryActionTriggered)
    }

    /// At the foot of `area`, for eight seconds.
    func show(in view: UIView, at area: UILayoutGuide) {
        view.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: area.centerXAnchor),
            bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
        ])

        // VoiceOver reads it out and keeps it until it is used
        guard !UIAccessibility.isVoiceOverRunning else {
            UIAccessibility.post(notification: .layoutChanged, argument: self)

            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            UIView.animate(withDuration: 0.3, animations: { self?.alpha = 0 }) { _ in self?.removeFromSuperview() }
        }
    }
}
