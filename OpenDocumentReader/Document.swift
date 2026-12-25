import UIKit
import WebKit

protocol DocumentDelegate: AnyObject {
    func documentUpdateContent(_ doc: Document)
    func documentEncrypted(_ doc: Document)
    func documentLoadingError(_ doc: Document, error: Error)
    func documentLoadingStarted(_ doc: Document)
    func documentLoadingCompleted(_ doc: Document)
    func documentPagesChanged(_ doc: Document)
    /// Another sheet of the page already on screen.
    func documentSheetChanged(_ doc: Document)
    /// The edit mode was turned on. The page is the one already on screen.
    func documentEditingStarted(_ doc: Document)
    /// The edit mode was turned off, and the page on screen stays: it holds
    /// nothing the file does not.
    func documentEditingEnded(_ doc: Document)
}

enum DocumentError: Error {
    case getHtml
    /// odrcore accepted the document but could not serve one of its pages.
    case pageNotServed
}

class Document: UIDocument {

    public var result: URL?
    public var pageNames: [String]?
    public var pageURLs: [URL]?
    /// See `CoreWrapper.sheetsShareOnePage`.
    public var sheetsShareOnePage = false

    public weak var delegate: DocumentDelegate?
    public var loadProgress = Progress(totalUnitCount: 5)

    private var coreWrapper = CoreWrapper()

    public var page: Int = 0 {
        didSet {
            // every page already has an address, so turning to one picks a URL
            // rather than translating the file again
            showPage()
        }
    }
    public var password: String? {
        didSet {
            parse()
        }
    }
    /// Entering an edit turns it on in the page. Leaving renders the file
    /// again, unless ``endEdit(renderingAgain:)`` says not to.
    public var edit = false {
        didSet {
            if edit {
                notify { $0.documentEditingStarted(self) }
            } else if rendersAgainOnLeave {
                parse()
            } else {
                notify { $0.documentEditingEnded(self) }
            }
        }
    }

    /// Whether `page` changes because the web view has turned already.
    private var followsPage = false

    /// The page holds these sheets now, and shows the one at `page`.
    func sheetsChanged(_ names: [String], page: Int) {
        followsPage = true
        pageNames = names
        self.page = page
        followsPage = false
        notify { $0.documentPagesChanged(self) }
    }

    private var rendersAgainOnLeave = true

    /// Leaves the edit. Without `renderingAgain` only the mode goes off.
    func endEdit(renderingAgain: Bool) {
        rendersAgainOnLeave = renderingAgain
        edit = false
        rendersAgainOnLeave = true
    }

    /// Renders the file again and keeps the mode. With `page`, it opens that
    /// page, and the old render does not load it first.
    func reload(page: Int? = nil) {
        if let page {
            pageURLs = nil
            self.page = page
        }
        parse()
    }

    public var webview: WKWebView?

    public var isOdf = false
    /// Whether the page is a listing of an archive - see `CoreWrapper.isArchive`.
    public var isArchive = false
    /// Whether the menu should offer to edit this one - see `CoreWrapper.isEditable`.
    public var isEditable = false
    /// Whether Edit only says why it does not edit - see `CoreWrapper.isLockedByPassword`.
    public var isLockedByPassword = false
    /// Whether this is a pdf that takes marks - see `CoreWrapper.isAnnotatable`.
    public var isAnnotatable = false
    /// Whether this is plain text - see `CoreWrapper.isPlainText`.
    public var isPlainText = false
    /// See `CoreWrapper.pageSize`; nil where it has none.
    public var pageSize: CGSize?
    /// See `CoreWrapper.isPrintablePdf`.
    public var isPrintablePdf = false
    /// See `CoreWrapper.hasText`.
    public var hasText = false
    /// See `CoreWrapper.isTextDocument`.
    public var isTextDocument = false
    /// See `CoreWrapper.isPresentation`.
    public var isPresentation = false
    /// See `CoreWrapper.isPdf`.
    public var isPdf = false
    /// See `CoreWrapper.isSinglePage`.
    public var isSinglePage = false
    /// See `CoreWrapper.openedFile`.
    var openedFile: OpenedFile? { coreWrapper.openedFile }
    /// See `CoreWrapper.hasUnwrittenEdits`.
    var hasUnwrittenEdits: Bool { coreWrapper.hasUnwrittenEdits || restored != nil }

    /// The unsaved changes the document opens with. It then reads from them, and still saves to its
    /// own file.
    var restored: Checkpoint?
    /// Its own file as it was when it was opened, or saved last.
    private(set) var original: FileStamp?

    var kind: DocumentKind {
        if isPdf { return .pdf }
        if isPresentation { return .presentation }
        if isTextDocument || isPlainText { return .text }

        return coreWrapper.isSpreadsheet ? .sheet : .other
    }

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        parse()
    }

    func parse() {
        notify { $0.documentLoadingStarted(self) }

        loadProgress.completedUnitCount = 2

        isOdf = false
        isArchive = false
        isEditable = false
        isAnnotatable = false
        isLockedByPassword = false
        isPlainText = false
        pageSize = nil
        isPrintablePdf = false
        hasText = false
        isTextDocument = false
        isPresentation = false
        isPdf = false
        isSinglePage = false
        sheetsShareOnePage = false
        result = nil
        pageURLs = nil
        pageNames = nil
        notify { $0.documentUpdateContent(self) }

        original = FileStamp(of: fileURL)
        do {
            try coreWrapper.translate(
                (restored.flatMap(Checkpoints.shared.url(of:)) ?? fileURL).path,
                into: NSTemporaryDirectory(),
                with: password,
                editable: true,
                scope: Features.advancedEditing ? .document : .paragraph
            )
        } catch let error as NSError
            where error.domain == CoreWrapperErrorDomain
            && error.code == CoreWrapperError.wrongPassword.rawValue
        {
            notify { $0.documentEncrypted(self) }

            return
        } catch {
            notify { $0.documentLoadingError(self, error: error) }

            return
        }

        isOdf = true
        isArchive = coreWrapper.isArchive
        isEditable = coreWrapper.isEditable
        isAnnotatable = coreWrapper.isAnnotatable
        isLockedByPassword = coreWrapper.isLockedByPassword
        isPlainText = coreWrapper.isPlainText
        pageSize = coreWrapper.pageSize == .zero ? nil : coreWrapper.pageSize
        isPrintablePdf = coreWrapper.isPrintablePdf
        hasText = coreWrapper.hasText
        isTextDocument = coreWrapper.isTextDocument
        isPresentation = coreWrapper.isPresentation
        isPdf = coreWrapper.isPdf
        isSinglePage = coreWrapper.isSinglePage

        loadProgress.completedUnitCount = loadProgress.totalUnitCount

        // translate only reports success once it has at least one page
        pageURLs = coreWrapper.pageURLs
        pageNames = coreWrapper.pageNames
        sheetsShareOnePage = coreWrapper.sheetsShareOnePage

        showPage()

        notify { $0.documentPagesChanged(self) }

        notify { $0.documentLoadingCompleted(self) }
    }

    /// Clamp the selected page after a reload changes the page count.
    private func showPage() {
        guard let pageURLs, !pageURLs.isEmpty else { return }

        let index = min(max(page, 0), (sheetsShareOnePage ? pageNames?.count ?? 1 : pageURLs.count) - 1)
        guard page == index else {
            page = index
            return
        }

        if sheetsShareOnePage, result != nil {
            if !followsPage { notify { $0.documentSheetChanged(self) } }

            return
        }
        result = pageURLs[sheetsShareOnePage ? 0 : index]

        notify { $0.documentUpdateContent(self) }
    }

    /// Deliver UI callbacks on main, synchronously when already there.
    private func notify(_ body: @escaping (DocumentDelegate) -> Void) {
        guard !Thread.isMainThread else {
            if let delegate {
                body(delegate)
            }

            return
        }

        DispatchQueue.main.async {
            if let delegate = self.delegate {
                body(delegate)
            }
        }
    }

    override func handleError(_ error: Error, userInteractionPermitted: Bool) {
        CrashManager.shared.log(error)
    }

    override func writeContents(
        _ contents: Any, to url: URL, for saveOperation: UIDocument.SaveOperation, originalContentsURL: URL?
    ) throws {
        let payload = try collectEdits()

        // the document handle CoreWrapper holds is only valid together with the
        // web view that produced the edits, so the save stays on the main thread
        try onMainThread {
            try coreWrapper.save(payload, into: url.path) {
                webview?.evaluateJavaScript("odr.editing.committed()")
            }
            restored = nil
            original = FileStamp(of: url)
        }
    }

    /// Writes the document with its edits to `url`, and leaves its own file as it is.
    func writeCopy(to url: URL, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                let payload = try self.collectEdits()
                try self.onMainThread {
                    try self.coreWrapper.save(payload, into: url.path, asCopy: true) {
                        self.webview?.evaluateJavaScript("odr.editing.committed()")
                    }
                }
            }
            if case .failure(let error) = result { CrashManager.shared.log(error) }
            DispatchQueue.main.async { completion((try? result.get()) != nil) }
        }
    }

    /// UIDocument calls writeContents off the main thread, but hopping to main
    /// unconditionally would deadlock if that ever changes.
    private func onMainThread<T>(_ work: () throws -> T) rethrows -> T {
        if Thread.isMainThread {
            return try work()
        }

        return try DispatchQueue.main.sync(execute: work)
    }

    /// What asks the page for its edits.
    var editPayloadScript: String { coreWrapper.editPayloadScript }

    /// Blocks the calling save thread until the web view has handed back the
    /// edits the user made.
    private func collectEdits() throws -> String {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<String, Error> = .failure(DocumentError.getHtml)
        let script = coreWrapper.editPayloadScript

        DispatchQueue.main.async {
            guard let webview = self.webview else {
                result = .failure(DocumentError.getHtml)
                semaphore.signal()

                return
            }

            webview.evaluateJavaScript(script) { value, error in
                defer { semaphore.signal() }

                if let error {
                    CrashManager.shared.log(error)
                    result = .failure(error)

                    return
                }

                guard let diff = value as? String else {
                    result = .failure(DocumentError.getHtml)

                    return
                }

                result = .success(diff)
            }
        }

        guard semaphore.wait(timeout: .now() + 30) == .success else {
            throw DocumentError.getHtml
        }

        return try result.get()
    }
}

extension Document {

    /// Elided in the middle, because the interesting part of a container path is
    /// at both ends and analytics only takes so much.
    var shortenedDocumentUrl: String {
        let url = fileURL.absoluteString

        guard url.count > 100 else { return url }

        return url.prefix(49) + ".." + url.suffix(49)
    }
}
