import UIKit

/// Unsaved changes that an app which was stopped left behind, offered over the browser.
extension DocumentBrowserViewController {

    func offerKeptChanges() {
        guard ScreenshotMode.screen == nil else { return }
        guard let kept = Checkpoints.shared.left().first else {
            keptBar.hide()

            return
        }

        if keptBar.superview == nil { placeKeptBar() }
        keptBar.show(
            kept.name + "\n" + String(format: NSLocalizedString("changes_kept", comment: ""), kept.timeText),
            actions: [
                (NSLocalizedString("changes_restore", comment: ""), { [weak self] in self?.restore(kept) }),
                (
                    NSLocalizedString("changes_discard", comment: ""),
                    { [weak self] in
                        AnalyticsManager.shared.report("checkpoint_discard")
                        Checkpoints.shared.discard(kept)
                        self?.offerKeptChanges()
                    }
                ),
            ])
    }

    private func placeKeptBar() {
        keptBar.layer.cornerRadius = 16
        keptBar.layer.shadowOpacity = 0.2
        keptBar.layer.shadowRadius = 8
        keptBar.layer.shadowOffset = CGSize(width: 0, height: 2)
        keptBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keptBar)

        let width = keptBar.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -32)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width,
            keptBar.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            keptBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            // above the browser's own tabs
            keptBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -72),
        ])
    }

    /// Also without its file, or with another state of it. The reader then asks for a place to save.
    private func restore(_ kept: Checkpoint) {
        guard Checkpoints.shared.left().contains(kept) else { return offerKeptChanges() }

        AnalyticsManager.shared.report("checkpoint_restore")
        presentDocument(at: kept.locateOriginal() ?? ReadingPositions.file(at: kept.path), restoring: kept)
    }
}
