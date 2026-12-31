import WebKit

/// Disable data detectors before creating the web view; their overlays obscure PDF text.
final class DocumentWebView: WKWebView {

    required init?(coder: NSCoder) {
        let configuration = WKWebViewConfiguration()
        // on disk, WebKit's cache would hold the text of a file with a password
        configuration.websiteDataStore = .nonPersistent()
        configuration.dataDetectorTypes = []
        configuration.mediaTypesRequiringUserActionForPlayback = []

        super.init(frame: .zero, configuration: configuration)
    }

    /// Versions up to 1.57 left pages in WebKit's cache on disk.
    static func clearOldCache() {
        let key = "cleared_page_cache"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        ) {
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}
