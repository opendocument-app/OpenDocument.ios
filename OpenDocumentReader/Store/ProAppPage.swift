import StoreKit
import UIKit

/// The Pro app's page in the App Store, over the screen that asked for it rather than in the App
/// Store app.
final class ProAppPage: NSObject, SKStoreProductViewControllerDelegate {

    /// Held here: the page holds its delegate weakly.
    private static var current: ProAppPage?

    private let onClose: () -> Void

    private init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    /// `onClose` runs once the page is gone, or did not load. With `atOnce` the page is up while it
    /// loads, so that nothing under it can be tapped.
    static func present(from host: UIViewController, atOnce: Bool = false, onClose: @escaping () -> Void = {}) {
        // OpenDocument.droid's name for the same intent
        AnalyticsManager.shared.report(AnalyticsConstants.eventAddToCart)

        let page = ProAppPage(onClose: onClose)
        current = page
        let store = SKStoreProductViewController()
        store.delegate = page
        if atOnce { host.present(store, animated: true) }

        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: Constants.proAppStoreId]) {
            isLoaded, error in
            if let error { CrashManager.shared.log(error) }

            DispatchQueue.main.async {
                switch (isLoaded, atOnce) {
                case (true, true): break
                case (true, false): host.present(store, animated: true)
                case (false, true): page.close(store)
                case (false, false): page.closed()
                }
            }
        }
    }

    func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
        close(viewController)
    }

    private func close(_ store: SKStoreProductViewController) {
        store.dismiss(animated: true) { self.closed() }
    }

    private func closed() {
        if Self.current === self { Self.current = nil }
        onClose()
    }
}
