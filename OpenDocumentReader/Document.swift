import OdrCoreObjC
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
}

/// An open file: which page is shown, whether it is edited, and how it is saved. What odrcore made of
/// the file reads as its own - see ``Translation``.
@dynamicMemberLookup
class Document: UIDocument {

    /// The address of the page on screen; nil until the file is rendered.
    private(set) var result: URL?
    private(set) var translation = Translation()

    subscript<Value>(dynamicMember member: KeyPath<Translation, Value>) -> Value { translation[keyPath: member] }

    weak var delegate: DocumentDelegate?
    let loadProgress = Progress(totalUnitCount: 5)

    /// Nil while the file is not rendered.
    private var core: CoreWrapper?
    private let server = PageServer()

    /// Whether `url` is a page of this document, rather than somewhere a link in it leads.
    func serves(_ url: URL) -> Bool { server.serves(url) }

    var page: Int = 0 {
        didSet {
            // every page already has an address, so turning to one picks a URL
            // rather than translating the file again
            showPage()
        }
    }
    var password: String? {
        didSet {
            if parsesWithPassword { render() }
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
    var edit = false {
        didSet {
            if edit {
                notify { $0.documentEditingStarted(self) }
            } else if rendersAgainOnLeave {
                render()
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
        translation.pageNames = names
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
            translation.pageURLs = []
            self.page = page
        }
        render()
    }

    var webview: WKWebView?

    /// See `CoreWrapper.openedFile`.
    var openedFile: OpenedFile? { core?.openedFile }
    /// See `CoreWrapper.hasUnwrittenEdits`.
    var hasUnwrittenEdits: Bool { core?.hasUnwrittenEdits == true || restored != nil }
    /// See `CoreWrapper.hasDroppedEdits`.
    var hasDroppedEdits: Bool { core?.hasDroppedEdits == true }
    /// See `CoreWrapper.servesOldPages`.
    var servesOldPages: Bool { core?.servesOldPages == true }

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
            // open once it is known whether the changes can be read, as with a file
            self.whenRendered.append { completionHandler?(!self.isClosed) }
            self.render()
        }
    }

    private var isClosed = false

    override func close(completionHandler: ((Bool) -> Void)? = nil) {
        isClosed = true
        super.close(completionHandler: completionHandler)
    }

    /// Reads the file off the main thread, as UIDocument asks for it: to open it, and when another
    /// app changed it. The document is open once its pages are there.
    override func read(from url: URL) throws {
        let rendered = DispatchSemaphore(value: 0)
        let isRendering = DispatchQueue.main.sync {
            guard takesTheFile() else { return false }

            whenRendered.append { rendered.signal() }
            render()

            return true
        }
        if isRendering { rendered.wait() }
    }

    /// With edits in the page, a file that another app changed is not rendered over them.
    private func takesTheFile() -> Bool {
        guard !isClosed else { return false }
        guard !self.pageURLs.isEmpty, edit || restored != nil else { return true }

        if FileStamp(of: fileURL) != original { notify { $0.documentChangedOutside(self) } }

        return false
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
        // the system tells it on a thread of its own
        if Thread.isMainThread {
            notify { $0.documentMoved(self) }
        } else {
            DispatchQueue.main.async { self.notify { $0.documentMoved(self) } }
        }
    }

    // MARK: - rendering

    /// Files are read one after the other, as each can take most of the memory there is.
    private static let queue = DispatchQueue(label: "app.opendocument.reader.rendering", qos: .userInitiated)

    /// One reading of the file, with everything it needs from the document.
    private struct Rendering {
        let number: Int
        let file: URL
        let password: String?
        let scope: HtmlEditingScope
        let settings: ReadingSettings.Values
        let server: PageServer

        func run() -> Result<CoreWrapper, Error> {
            Result { try CoreWrapper(opening: file.path, password: password, scope: scope, on: server) }
        }
    }

    /// Counts the renderings, because a later one takes the place of one that still runs.
    private var renderings = 0
    /// What waits for the last rendering, whether it succeeds or not.
    private var whenRendered: [() -> Void] = []

    /// Renders the file again in the background. Only from the main thread, so that the renderings
    /// run in the order of their numbers: each one takes the pages of the one before off the server.
    private func render() {
        let rendering = startRendering()
        Self.queue.async { [weak self] in
            let rendered = rendering.run()
            DispatchQueue.main.async { self?.finish(rendering, with: rendered) }
        }
    }

    /// Lets go of the last rendering, and shows that the next one is on its way.
    private func startRendering() -> Rendering {
        renderings += 1
        notify { $0.documentLoadingStarted(self) }
        loadProgress.completedUnitCount = 2

        core = nil
        translation = Translation()
        result = nil
        notify { $0.documentUpdateContent(self) }

        savedMarks = nil
        // what was restored knows an older state of the file, which may have changed since
        original = restored == nil ? FileStamp(of: fileURL) : restored?.original
        isChangedOutside = false

        return Rendering(
            number: renderings, file: restored.flatMap(Checkpoints.shared.latest(of:)) ?? fileURL, password: password,
            scope: Self.scope, settings: .current, server: server)
    }

    private static var scope: HtmlEditingScope { Features.advancedEditing ? .document : .paragraph }

    private func finish(_ rendering: Rendering, with rendered: Result<CoreWrapper, Error>) {
        guard rendering.number == renderings else { return }

        if !isClosed { take(rendered, of: rendering) }
        // it may have started another one
        guard rendering.number == renderings else { return }

        let waiting = whenRendered
        whenRendered = []
        waiting.forEach { $0() }
    }

    private func take(_ rendered: Result<CoreWrapper, Error>, of rendering: Rendering) {
        switch rendered {
        case .success where rendering.settings != .current || rendering.scope != Self.scope:
            // changed meanwhile, when there was no page to change
            render()
        case .success(let core):
            // a damaged one may still open, as plain text
            if let restored, restored.kind != core.translation.kind { return openWithoutChanges() }

            self.core = core
            loadProgress.completedUnitCount = loadProgress.totalUnitCount
            show(core.translation)
            notify { $0.documentPagesChanged(self) }
            notify { $0.documentLoadingCompleted(self) }
        case .failure(CoreWrapperError.wrongPassword):
            notify { $0.documentEncrypted(self) }
        case .failure(let error) where restored != nil:
            CrashManager.shared.log(error)
            openWithoutChanges()
        case .failure(let error):
            notify { $0.documentLoadingError(self, error: error) }
        }
    }

    /// The unsaved changes cannot be read.
    private func openWithoutChanges() {
        restored = nil
        notify { $0.documentCouldNotRestore(self) }
        if FileStamp(of: fileURL) != nil { render() }
    }

    /// Shows the selected page of `translation`.
    func show(_ translation: Translation) {
        self.translation = translation
        showPage()
    }

    /// Clamp the selected page after a reload changes the page count.
    private func showPage() {
        let pageURLs = self.pageURLs
        guard !pageURLs.isEmpty else { return }

        let index = min(max(page, 0), (self.sheetsShareOnePage ? self.pageNames.count : pageURLs.count) - 1)
        guard page == index else {
            page = index
            return
        }

        if self.sheetsShareOnePage, result != nil {
            if !followsPage { notify { $0.documentSheetChanged(self) } }

            return
        }
        result = pageURLs[self.sheetsShareOnePage ? 0 : index]

        notify { $0.documentUpdateContent(self) }
    }

    private func notify(_ body: (DocumentDelegate) -> Void) {
        delegate.map(body)
    }

    override func handleError(_ error: Error, userInteractionPermitted: Bool) {
        CrashManager.shared.log(error)
    }

    // MARK: - saving

    /// What the save that runs wrote, for when the system has put the file in place.
    private var written: (core: CoreWrapper, edits: Int, marks: String?, file: FileStamp?)?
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
                // the file may have been rendered again since
                written.core.wrote(written.edits)
                self.savedMarks = written.marks
                self.original = written.file
                self.restored = nil
            }
            self.written = nil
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

    private func writeEdits(to url: URL) throws -> (core: CoreWrapper, edits: Int, marks: String?, file: FileStamp?) {
        writing.lock()
        defer { writing.unlock() }

        // this runs beside the main thread, which may render the file again meanwhile
        guard let core = onMainThread({ core }) else { throw DocumentError.getHtml }
        let isAnnotatable = core.translation.isAnnotatable

        let payload = try collectEdits(with: core.editPayloadScript)
        // the document handle CoreWrapper holds is only valid together with the
        // web view that produced the edits, so the save stays on the main thread
        try onMainThread { try core.apply(payload) }
        let committed = isAnnotatable || commit(payload)

        return try onMainThread {
            core.pageCommitted(payload, committed)
            let edits = try core.write(marks: payload, into: url.path)

            return (core, edits, isAnnotatable ? payload : nil, FileStamp(of: url))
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
        guard let webview, self.isEditable || self.isAnnotatable else { return then(false) }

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
    var editPayloadScript: String { core?.editPayloadScript ?? "null" }

    /// Blocks the calling save thread until the web view has handed back the
    /// edits the user made.
    private func collectEdits(with script: String) throws -> String {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<String, Error> = .failure(DocumentError.getHtml)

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
