import OdrCore
import OdrCoreObjC
import UIKit
import WebKit

/// Small pictures of the pages of a pdf or the slides of a presentation, taken one after the
/// other from odrcore's own render. Only what the overview asks for is made and kept.
final class PagePictures: NSObject, WKNavigationDelegate, WKUIDelegate {

    /// Says which page has its picture now, by its key.
    var onPicture: ((String) -> Void)?

    /// Where a page is rendered. It has to be in the window, behind something opaque.
    let webView: WKWebView

    private(set) var pictures: [String: UIImage] = [:]
    /// Pictures from before the last change of the document. They stay until there is a new one.
    private var stale: Set<String> = []
    private var wanted: [String] = []
    private var attempts: [String: Int] = [:]
    /// The page being rendered; `load` counts the renders, so a late answer is told from a new one.
    private var loading: String?
    private var load = 0
    private var isBlocking = false
    /// The view of each page in `service`.
    private var paths: [String: String] = [:]

    private let file: OpenedFile
    /// Decodes and renders, so that neither holds up the app.
    private let queue = DispatchQueue(label: "app.opendocument.page-pictures", qos: .utility)
    /// Only touched on ``queue``.
    private var service: HtmlService?
    private var renders = 0

    private static let renderSize = CGSize(width: 320, height: 640)
    /// In points; the screen's scale comes on top.
    private static let pictureWidth: CGFloat = 160
    /// A page can fail for want of memory, and works a moment later.
    private static let maximumAttempts = 3
    private static let patience: TimeInterval = 10

    /// What the page loads comes with it, so nothing it names is fetched.
    private static let blockedLoads = """
        [{"trigger": {"url-filter": "^https?://"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^wss?://"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^file://"}, "action": {"type": "block"}}]
        """

    init(file: OpenedFile) {
        self.file = file
        let configuration = WKWebViewConfiguration()
        // nothing of the document goes to the disk
        configuration.websiteDataStore = .nonPersistent()
        configuration.dataDetectorTypes = []
        webView = WKWebView(frame: CGRect(origin: .zero, size: Self.renderSize), configuration: configuration)
        // under a notch the page would start lower, and its picture with it
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true

        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "page-pictures", encodedContentRuleList: Self.blockedLoads
        ) { [weak self] rules, _ in
            // without the rules there are no pictures, only numbers
            guard let self, let rules else { return }

            self.webView.configuration.userContentController.add(rules)
            self.isBlocking = true
            self.makeNext()
        }
    }

    /// Renders the document with `operations` applied. `keys` names its pages in order; without
    /// them a page goes by its number in the file.
    func render(applying operations: String? = nil, keys: [String]? = nil) {
        renders += 1
        let render = renders
        let light = ReadingSettings.keepsDocumentsLight
        queue.async { [weak self, file] in
            guard let service = try? Self.service(of: file, applying: operations, light: light) else { return }

            // the first view holds the whole file, the ones after it a page each
            let views = service.views.filter { $0.name != "document" }.map(\.path)
            let keys = keys ?? views.indices.map(String.init)
            self?.service = service
            DispatchQueue.main.async {
                guard let self, render == self.renders else { return }

                self.paths = Dictionary(zip(keys, views), uniquingKeysWith: { first, _ in first })
                self.stale = Set(self.pictures.keys)
                self.attempts = [:]
                self.makeNext()
            }
        }
    }

    private static func service(
        of file: OpenedFile, applying operations: String?, light: Bool
    ) throws -> HtmlService {
        let config = HtmlConfig()
        config.relativeResourcePaths = false
        // one self-contained page, which needs no server
        config.embedImages = true
        config.embedShippedResources = true
        config.viewportMode = .fitWidthByView
        config.colorScheme = light ? .light : .system

        if let operations {
            return try HtmlTranslator.translate(document: file.document(applying: operations), config: config)
        }

        let decoded = try file.decode()
        return decoded.isDocumentFile
            ? try HtmlTranslator.translate(document: decoded.asDocumentFile().document(), config: config)
            : try HtmlTranslator.translate(file: decoded, config: config)
    }

    func picture(of key: String) -> UIImage? { pictures[key] }

    /// The pages to have, the most urgent first. The picture of any other is let go.
    func want(_ keys: [String]) {
        guard keys != wanted else { return }

        wanted = keys
        let kept = Set(keys)
        pictures = pictures.filter { kept.contains($0.key) }
        stale.formIntersection(kept)
        makeNext()
    }

    private func makeNext() {
        guard isBlocking, loading == nil else { return }

        let open = wanted.filter { paths[$0] != nil && attempts[$0, default: 0] < Self.maximumAttempts }
        // one that failed waits until the others had their turn
        let missing = open.filter { pictures[$0] == nil }.sorted {
            attempts[$0, default: 0] < attempts[$1, default: 0]
        }
        guard let key = missing.first ?? open.first(where: stale.contains), let path = paths[key] else { return }

        loading = key
        load += 1
        let load = load
        queue.async { [weak self] in
            let html = try? self?.service?.data(path: path)
            DispatchQueue.main.async {
                guard let self, load == self.load else { return }
                guard let html else { return self.finish(nil) }

                self.webView.loadHTMLString(String(decoding: html, as: UTF8.self), baseURL: nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, load == self.load else { return }

            self.webView.stopLoading()
            self.finish(nil)
        }
    }

    private func finish(_ picture: UIImage?) {
        guard let key = loading else { return }

        loading = nil
        load += 1
        if let picture {
            stale.remove(key)
            attempts[key] = nil
            if wanted.contains(key) {
                pictures[key] = picture
                onPicture?(key)
            }
        } else {
            attempts[key, default: 0] += 1
        }
        makeNext()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let load = load
        let script = """
            await document.fonts.ready;
            const page = document.querySelector('.odr-page').getBoundingClientRect();
            return [page.left, page.top, page.width, page.height];
            """
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self, load == self.load else { return }
            guard case .success(let value) = result, let box = value as? [Double], box.count == 4 else {
                return self.finish(nil)
            }

            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
                .intersection(CGRect(origin: .zero, size: Self.renderSize))
            configuration.snapshotWidth = NSNumber(value: Double(Self.pictureWidth))
            guard !configuration.rect.isEmpty else { return self.finish(nil) }

            self.webView.takeSnapshot(with: configuration) { [weak self] picture, _ in
                guard let self, load == self.load else { return }

                self.finish(picture)
            }
        }
    }

    /// Only the page handed over is shown: no link, no script and no form leads out of it.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isOwn = navigationAction.request.url?.absoluteString == "about:blank"
        decisionHandler(isOwn && navigationAction.navigationType == .other ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        finish(nil)
    }

    /// Under memory pressure the system ends the page's process; the next load starts another.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(nil)
    }
}
