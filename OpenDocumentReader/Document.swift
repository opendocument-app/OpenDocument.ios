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
    /// Another app changed the file while the document has edits of its own, or may have.
    func documentChangedOutside(_ doc: Document)
    /// The unsaved changes do not open. The file itself comes instead, if it is there.
    func documentCouldNotRestore(_ doc: Document)
    /// The file has another name or place now.
    func documentMoved(_ doc: Document)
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
            if parsesWithPassword { parse() }
        }
    }
    private var parsesWithPassword = true

    /// For a document that opens again. The file is read later, once it is known whether unsaved
    /// changes take its place.
    func opens(with password: String) {
        parsesWithPassword = false
        self.password = password
        parsesWithPassword = true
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
    /// See `CoreWrapper.isDrawing`.
    var isDrawing: Bool { coreWrapper.isDrawing }
    /// See `CoreWrapper.hasUnwrittenEdits`.
    var hasUnwrittenEdits: Bool { coreWrapper.hasUnwrittenEdits || restored != nil }
    /// See `CoreWrapper.hasDroppedEdits`.
    var hasDroppedEdits: Bool { coreWrapper.hasDroppedEdits }
    /// See `CoreWrapper.servesOldPages`.
    var servesOldPages: Bool { coreWrapper.servesOldPages }

    /// The unsaved changes the document opens with. It then reads from them, and still saves to its
    /// own file.
    var restored: Checkpoint? {
        didSet {
            // nobody discards or cleans up what is open
            if let restored { Checkpoints.shared.hold(restored.id) }
            if let oldValue { Checkpoints.shared.release(oldValue.id) }
        }
    }
    /// Its own file as the edits know it: as it was opened, or saved last.
    private(set) var original: FileStamp?
    /// Whether another app changed the file under the edits.
    private(set) var isChangedOutside = false
    /// Whether the edits only go to another place, because the file is not the one they began with.
    var needsNewPlace: Bool { isChangedOutside || (restored != nil && original != FileStamp(of: fileURL)) }

    deinit {
        if let restored { Checkpoints.shared.release(restored.id) }
    }

    var kind: DocumentKind {
        if isPdf { return .pdf }
        if isPresentation { return .presentation }
        if isTextDocument { return .text }

        return coreWrapper.isSpreadsheet ? .sheet : .other
    }

    /// The unsaved changes of a file that is gone open without it.
    override func open(completionHandler: ((Bool) -> Void)? = nil) {
        guard restored != nil, FileStamp(of: fileURL) == nil else {
            super.open { success in
                // a close that comes earlier has no effect, and the document would never go
                if success, self.isClosed { super.close() }
                completionHandler?(success && !self.isClosed)
            }

            return
        }

        DispatchQueue.main.async {
            self.parse()
            completionHandler?(true)
        }
    }

    private var isClosed = false

    override func close(completionHandler: ((Bool) -> Void)? = nil) {
        isClosed = true
        super.close(completionHandler: completionHandler)
    }

    /// Also called when another app changed the file.
    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard !isClosed else { return }
        guard pageURLs != nil, edit || restored != nil else { return parse() }
        guard FileStamp(of: fileURL) != original else { return }

        notify { $0.documentChangedOutside(self) }
    }

    /// The edits stay, and the file is another one from now on.
    func keepEdits() {
        isChangedOutside = true
    }

    /// The document lives at `url` from now on, which holds its edits already.
    func move(to url: URL) {
        // for as long as the app runs, because nothing says when the document is done with it
        _ = url.startAccessingSecurityScopedResource()
        presentedItemDidMove(to: url)
        original = FileStamp(of: url)
        isChangedOutside = false
    }

    /// Also called when another app renamed the file.
    override func presentedItemDidMove(to newURL: URL) {
        super.presentedItemDidMove(to: newURL)
        notify { $0.documentMoved(self) }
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

        savedMarks = nil
        // what was restored knows an older state of the file, which may have changed since
        original = restored == nil ? FileStamp(of: fileURL) : restored?.original
        isChangedOutside = false
        do {
            try coreWrapper.translate(
                (restored.flatMap(Checkpoints.shared.latest(of:)) ?? fileURL).path,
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
        } catch  where restored != nil {
            CrashManager.shared.log(error)
            openWithoutChanges()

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

        // a damaged one may still open, as plain text
        if let restored, restored.kind != kind { return openWithoutChanges() }

        loadProgress.completedUnitCount = loadProgress.totalUnitCount

        // translate only reports success once it has at least one page
        pageURLs = coreWrapper.pageURLs
        pageNames = coreWrapper.pageNames
        sheetsShareOnePage = coreWrapper.sheetsShareOnePage

        showPage()

        notify { $0.documentPagesChanged(self) }

        notify { $0.documentLoadingCompleted(self) }
    }

    /// The unsaved changes cannot be read.
    private func openWithoutChanges() {
        restored = nil
        notify { $0.documentCouldNotRestore(self) }
        if FileStamp(of: fileURL) != nil { parse() }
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

    // MARK: - saving

    /// What the save that runs wrote, for when the system has put the file in place.
    private var written: (edits: Int, marks: String?, file: FileStamp?)?
    /// Saves that came while another one ran.
    private var waitingSaves: [() -> Void] = []
    private var isSaving = false
    /// One save or copy asks the page at a time.
    private let writing = NSLock()
    /// The marks of a pdf that are in the file, which its page keeps until it is rendered again.
    private var savedMarks: String?

    override func save(
        to url: URL, for saveOperation: UIDocument.SaveOperation, completionHandler: ((Bool) -> Void)? = nil
    ) {
        guard !isSaving else {
            waitingSaves.append { self.save(to: url, for: saveOperation, completionHandler: completionHandler) }

            return
        }

        isSaving = true
        written = nil
        super.save(to: url, for: saveOperation) { success in
            if success, let written = self.written {
                self.coreWrapper.wrote(written.edits)
                self.savedMarks = written.marks
                self.original = written.file
                self.restored = nil
            }
            self.isSaving = false
            completionHandler?(success)
            if !self.waitingSaves.isEmpty { self.waitingSaves.removeFirst()() }
        }
    }

    override func writeContents(
        _ contents: Any, to url: URL, for saveOperation: UIDocument.SaveOperation, originalContentsURL: URL?
    ) throws {
        let written = try writeEdits(to: url)
        onMainThread { self.written = written }
    }

    /// Writes the document with its edits to `url`, and leaves its own file as it is.
    func writeCopy(to url: URL, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try self.writeEdits(to: url) }
            if case .failure(let error) = result { CrashManager.shared.log(error) }
            DispatchQueue.main.async { completion((try? result.get()) != nil) }
        }
    }

    private func writeEdits(to url: URL) throws -> (edits: Int, marks: String?, file: FileStamp?) {
        writing.lock()
        defer { writing.unlock() }

        let payload = try collectEdits()
        // the document handle CoreWrapper holds is only valid together with the
        // web view that produced the edits, so the save stays on the main thread
        try onMainThread { try coreWrapper.apply(payload) }
        let committed = isAnnotatable || commit(payload)

        return try onMainThread {
            coreWrapper.pageCommitted(payload, committed)
            let edits = try coreWrapper.write(marks: payload, into: url.path)

            return (edits, isAnnotatable ? payload : nil, FileStamp(of: url))
        }
    }

    /// Tells the page that its edits were taken, unless it took more since `payload`.
    private func commit(_ payload: String) -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        var committed = false
        let script = """
            if (!always && odr.editing.getOperations() !== payload) { return false; }
            odr.editing.committed();
            return true;
            """

        DispatchQueue.main.async {
            guard let webview = self.webview else {
                _ = semaphore.signal()
                return
            }

            // without the first state there is nothing to apply them to a second time
            let arguments: [String: Any] = ["payload": payload, "always": self.openedFile == nil]
            webview.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                committed = (try? result.get()) as? Bool == true
                semaphore.signal()
            }
        }

        return semaphore.wait(timeout: .now() + 30) == .success && committed
    }

    /// Whether the page has edits that the last save did not take. With `stopping`, a page without
    /// any takes none until it is rendered again.
    func pageHoldsEdits(stopping: Bool = false, then: @escaping (Bool) -> Void) {
        guard let webview, isEditable || isAnnotatable else { return then(false) }

        let script = """
            const payload = \(editPayloadScript);
            const holds = saved ? payload !== saved
                : Object.values(JSON.parse(payload)).some(value => Array.isArray(value) && value.length > 0);
            if (stopping && !holds) {
                if (odr.annotation) { odr.annotation.setTool(null); }
                if (odr.editing) { odr.editing.disable(); }
            }
            return holds;
            """
        let arguments: [String: Any] = ["saved": savedMarks ?? "", "stopping": stopping]
        webview.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            then((try? result.get()) as? Bool == true)
        }
    }

    /// Whether marks of the page are in the file already, so that one gone is a change too.
    var hasSavedMarks: Bool { savedMarks != nil }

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
