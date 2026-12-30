import Foundation
import OdrCore
import OdrCoreObjC

let CoreWrapperErrorDomain = "app.opendocument.CoreWrapperErrorDomain"

@objc enum CoreWrapperError: Int {
    case unknown = 1
    case wrongPassword = 2
    /// Not something odrcore renders for us — see the guard in `translate`.
    case unsupportedFileType = 3
    /// Locked with a cipher odrcore cannot decrypt, whatever the password, for
    /// example a legacy Word file with XOR obfuscation.
    case undecryptable = 4
}

private func coreWrapperError(_ code: CoreWrapperError, _ description: String) -> NSError {
    NSError(
        domain: CoreWrapperErrorDomain, code: code.rawValue,
        userInfo: [NSLocalizedDescriptionKey: description])
}

/// The one server the app has, brought up on first use and left running.
private final class PageServer {
    static let shared = PageServer()

    private let lock = NSLock()
    private var server: HttpServer?
    private var handle: HttpServer.ServerHandle?
    private var translation: UInt64 = 0
    /// What is served, and for which document. The server itself only drops all of it at once.
    private var services: [(owner: Weak, service: HtmlService, prefix: String)] = []

    private struct Weak {
        weak var owner: AnyObject?
    }

    var port: UInt32 { lock.withLock { handle?.port ?? 0 } }

    /// Lets go of what nobody shows any more.
    func clean() {
        lock.withLock {
            guard let server, services.contains(where: { $0.owner.owner == nil }) else { return }
            keepOnly(services.filter { $0.owner.owner != nil }, on: server)
        }
    }

    private func keepOnly(_ live: [(owner: Weak, service: HtmlService, prefix: String)], on server: HttpServer) {
        guard live.count < services.count else { return }

        try? server.clear()
        for entry in live { _ = try? server.connect(entry.service, prefix: entry.prefix) }
        services = live
    }

    /// Serve the translation under a fresh URL to bypass WebKit caches; nil on failure. It takes the
    /// place of the owner's last one, and stays while the owner lives.
    func connect(_ service: HtmlService, for owner: AnyObject) -> URL? {
        lock.lock()
        defer { lock.unlock() }

        if server == nil {
            let server = HttpServer()
            guard let handle = try? server.serve() else { return nil }
            self.server = server
            self.handle = handle
        }
        guard let server, let handle else { return nil }

        translation += 1
        let prefix = "odr\(translation)"

        // drops the pages nobody is going to ask for again, and puts the others back
        keepOnly(services.filter { $0.owner.owner != nil && $0.owner.owner !== owner }, on: server)
        guard (try? server.connect(service, prefix: prefix)) != nil else { return nil }
        services.append((Weak(owner: owner), service, prefix))

        return handle.url(prefix: prefix)
    }
}

/// The view that holds the whole file in one page: every slide of a presentation, every page of a
/// PDF, the entire text document. Not told by its name, which a sheet can have too.
private func isCombinedView(_ view: HtmlView) -> Bool { view.kind == .document }

/// The combined view where there is one, else every view; with `perSheet`, a view per sheet.
private func selectViews(_ views: [HtmlView], perSheet: Bool) -> [HtmlView] {
    let hasCombinedView = views.contains(where: isCombinedView)

    return views.filter { view in
        perSheet ? !isCombinedView(view) : (!hasCombinedView || isCombinedView(view))
    }
}

@objc final class CoreWrapper: NSObject {
    deinit {
        DispatchQueue.global(qos: .utility).async { PageServer.shared.clean() }
    }

    @objc private(set) var pageNames: [String] = []
    @objc private(set) var pageURLs: [URL] = []

    /// Whether one page holds all the sheets of a workbook and shows one at a time, which the
    /// sheet tools need. `pageNames` then has a name per sheet, and `pageURLs` the one page.
    @objc private(set) var sheetsShareOnePage = false

    /// Whether odrcore saw only a container, so the page is a listing of what is inside it.
    @objc private(set) var isArchive = false

    /// Whether `save` has something to apply an edit to. Only a file that said
    /// it takes one is kept, so having it *is* the answer.
    @objc var isEditable: Bool { lock.withLock { document != nil || textFile != nil } }

    /// Whether the file is a pdf that takes marks.
    @objc var isAnnotatable: Bool { lock.withLock { pdfFile != nil } }

    /// Whether the file is a format that edits, but odrcore cannot save it with the password it
    /// opened with, so Edit only says why.
    @objc private(set) var isLockedByPassword = false

    /// Whether the file is plain text, which takes typing but no formatting.
    @objc var isPlainText: Bool { lock.withLock { textFile != nil } }
    /// The size of the first page, in points; zero where it has none.
    @objc private(set) var pageSize: CGSize = .zero
    /// Whether the file is a pdf the print system can read as it is.
    @objc private(set) var isPrintablePdf = false
    /// Whether the file has text to read aloud, which an image has not.
    @objc private(set) var hasText = false
    /// Whether the file is a text document: page borders and the text size change how it reads.
    @objc private(set) var isTextDocument = false
    /// Whether the file is a workbook, or a csv.
    @objc private(set) var isSpreadsheet = false
    /// Whether the file is a presentation.
    @objc private(set) var isPresentation = false
    /// Whether the file is a drawing.
    private(set) var isDrawing = false
    /// Whether the file is a pdf.
    @objc private(set) var isPdf = false
    /// Whether the pages show one at a time - see `ReadingSettings.pdfPageByPage`.
    @objc private(set) var isSinglePage = false
    /// Whether the open document has edits that no save wrote, or the file has some that the page
    /// can still undo.
    @objc var hasUnwrittenEdits: Bool { appliedEdits > writtenEdits || pageRepeatsEdits }
    /// How many times it took edits, and how many of those are in the file.
    private var appliedEdits = 0
    private var writtenEdits = 0
    /// Whether the page still has edits that `document` took already.
    private var pageRepeatsEdits = false
    /// Whether the pages come from an older state than `document`.
    private(set) var servesOldPages = false
    /// Whether odrcore refused edits that the page still shows, which are in no save.
    @objc private(set) var hasDroppedEdits = false

    private var document: OdrCoreObjC.Document?
    /// What `document` opened with, and every save encrypts it with; nil for a file without one.
    private var documentPassword: String?
    /// Takes the edits of `document`. It knows what earlier saves created, so
    /// the page can stay after a save.
    private var editSession: HtmlEditSession?
    /// What the file was before any save, for a file that takes edits.
    private(set) var openedFile: OpenedFile?
    /// The copy that is read, also of a file that takes no edits.
    private var source: OpenedFile?
    private var textFile: TextFile?
    private var pdfFile: PdfFile?
    private let lock = NSRecursiveLock()

    /// The largest sheet region translated, as on OpenDocument.droid.
    private static let spreadsheetLimit = TableDimensions(rows: 100_000, columns: 500)

    /// Bounds the rows by the sheet's width: the wider, the fewer it keeps.
    private static let spreadsheetCellLimit: UInt64 = 500_000

    /// The most cells a workbook has to be one page, which holds every sheet in full. A larger one
    /// gets a page per sheet, without the sheet tools.
    private static let sharedPageCellLimit: UInt64 = 200_000

    private static func fitsOnePage(_ document: OdrCoreObjC.Document) -> Bool {
        guard let root = try? document.rootElement() else { return false }

        var cells: UInt64 = 0
        for case let sheet as Sheet in root.children {
            let size = sheet.contentDimensions()
            cells += UInt64(size.rows) * UInt64(size.columns)
            if cells > sharedPageCellLimit { return false }
        }

        return true
    }

    /// The name the web view's message handler is added under.
    @objc static let pageMessageName = "odr"

    /// The function the page calls with each message, as a path from `window`.
    private static let hostMessageHandler = "webkit.messageHandlers.\(pageMessageName).postMessage"

    @objc func translate(
        _ inputPath: String,
        into outputPath: String,
        with password: String?,
        editable: Bool,
        scope: HtmlEditingScope
    ) throws {
        lock.lock()
        defer { lock.unlock() }

        pageNames = []
        pageURLs = []
        sheetsShareOnePage = false
        document = nil
        documentPassword = nil
        editSession = nil
        openedFile = nil
        textFile = nil
        pdfFile = nil
        isArchive = false
        isLockedByPassword = false
        isTextDocument = false
        isSpreadsheet = false
        isPresentation = false
        isDrawing = false
        isPdf = false
        isSinglePage = false
        pageSize = .zero
        isPrintablePdf = false
        hasText = false
        appliedEdits = 0
        writtenEdits = 0
        pageRepeatsEdits = false
        servesOldPages = false
        hasDroppedEdits = false

        // odrcore goes on reading the file while it is open, also for a save, and another app may
        // replace the one that was opened
        let opened = try? OpenedFile(copying: URL(fileURLWithPath: inputPath), password: nil)
        let path = opened?.url.path ?? inputPath
        source = opened

        let fileTypes = (try? DecodedFile.listFileTypes(path: path)) ?? []
        guard !fileTypes.isEmpty else {
            throw coreWrapperError(.unsupportedFileType, "odrcore does not recognise this file type")
        }

        var file = try DecodedFile.decode(path: path)
        let encrypted = file.isPasswordEncrypted
        if encrypted {
            do {
                file = try file.decrypt(withPassword: password ?? "")
            } catch let error as NSError
                where error.code == ODRError.wrongPassword.rawValue
            {
                throw coreWrapperError(.wrongPassword, "wrong password")
            } catch let error as NSError
                where error.code == ODRError.unsupportedOperation.rawValue
                || error.code == ODRError.unsupportedCryptoAlgorithm.rawValue
            {
                throw coreWrapperError(.undecryptable, "odrcore cannot decrypt this format")
            }
        }

        guard Odr.capabilities(fileType: file.fileType).translateHtml else {
            throw coreWrapperError(.unsupportedFileType, "odrcore does not render this file type")
        }

        // Keep rendering settings consistent with OpenDocument.droid.
        let config = HtmlConfig()
        // how far an edit may reach: inside one paragraph, or across the
        // document with formatting
        config.editingScope = scope
        config.editingFramePrompt = NSLocalizedString("edit_frame_prompt", comment: "")
        // resource paths are resolved relative to an output directory, and in
        // server mode there is none — odrcore rejects the combination
        config.relativeResourcePaths = false
        config.textScale = ReadingSettings.textScale
        // follows the phone, unless documents are kept light; a pdf stays light
        config.colorScheme = ReadingSettings.keepsDocumentsLight ? .light : .system
        // served with the pages rather than inlined as base64
        config.embedImages = false
        // odrcore's own css and js go into the page: there is no output
        // directory to put them beside
        config.embedShippedResources = true
        // the page measures the view and fits itself to it: a web view does not
        // fit a page to the screen the way a browser does
        config.viewportMode = .fitWidthByView
        // stated rather than inherited: a sheet past the limit is cut off silently
        config.spreadsheetLimit = Self.spreadsheetLimit
        config.spreadsheetCellLimit = Self.spreadsheetCellLimit
        config.spreadsheetLimitByContent = true
        // the page sends every `odr.on*` callback here as one JSON string, so
        // the app needs no script of its own in the page
        config.hostMessageHandler = Self.hostMessageHandler
        // a tap opens the cell editor: the page would ask the pointer, and a
        // web view answers it as a mouse
        config.sheetEditOnClick = true
        // an armed marker marks each selection as it is made: a tap elsewhere
        // would lose it
        config.pdfAnnotationMarkOnSelection = true
        // lay out and load only what is near the viewport; core keeps an
        // editable text file or sheet whole
        config.lazyLayout = true
        config.lazyLoading = true

        let documentType: DocumentType
        let openedDocument: OdrCoreObjC.Document?
        var openedTextFile: TextFile?
        var openedPdfFile: PdfFile?
        var lockedByPassword = false
        let onePageAtATime: Bool
        var sharedPage = false
        let service: HtmlService

        if let document = try Self.document(of: file) {
            documentType = document.documentType
            // the document's own answer: a format odrcore renders but cannot write
            // back would otherwise offer Edit and fail at the save
            // a decrypted file is only ever written with its password, which must not be empty
            let savable = encrypted ? document.isSavableEncrypted && password?.isEmpty == false : document.isSavable
            openedDocument = document.isEditable && savable ? document : nil
            lockedByPassword = encrypted && document.isEditable && !savable
            config.editable = editable && openedDocument != nil
            onePageAtATime = documentType == .text && ReadingSettings.textPageByPage
            Self.layOutPages(config, onePageAtATime: onePageAtATime)
            if documentType == .spreadsheet, !file.isCsvFile, openedDocument != nil, Self.fitsOnePage(document) {
                sharedPage = true
                config.pageLayout = .single
            }
            service = try HtmlTranslator.translate(document: document, config: config)
        } else {
            // `.unknown` keeps the single view each of these has -
            // `.spreadsheet` would ask for a tab per sheet
            documentType = .unknown
            openedDocument = nil

            if file.isTextFile, let text = try? file.asTextFile(), text.isSavable {
                openedTextFile = text
            }
            if file.isPdfFile, file.capabilities.annotate, let pdf = try? file.asPdfFile(),
                pdf.isAnnotatable
            {
                openedPdfFile = pdf
            }
            config.editable = editable && (openedTextFile != nil || openedPdfFile != nil)
            onePageAtATime = file.isPdfFile && ReadingSettings.pdfPageByPage
            Self.layOutPages(config, onePageAtATime: onePageAtATime)

            service = try HtmlTranslator.translate(file: file, config: config)
        }

        let sheets = documentType == .spreadsheet ? selectViews(service.views, perSheet: true) : []
        let views = documentType == .spreadsheet && !sharedPage ? sheets : selectViews(service.views, perSheet: false)
        guard !views.isEmpty else {
            throw coreWrapperError(.unknown, "odrcore produced no displayable page")
        }

        guard let base = PageServer.shared.connect(service, for: self) else {
            throw coreWrapperError(.unknown, "could not serve the translated document")
        }

        let openedSession = openedDocument == nil ? nil : try service.editSession()

        // only once nothing can throw any more: a save must not be handed a
        // file whose pages were never served
        self.document = openedDocument
        self.documentPassword = encrypted ? password : nil
        self.editSession = openedSession
        self.textFile = openedTextFile
        self.pdfFile = openedPdfFile
        if openedDocument != nil || openedTextFile != nil || openedPdfFile != nil {
            opened?.password = encrypted ? password : nil
            openedFile = opened
        }
        isLockedByPassword = lockedByPassword
        pageSize = views[0].pageSize.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        isPrintablePdf = file.isPdfFile && !encrypted
        hasText = file.capabilities.translateText
        isTextDocument = documentType == .text && !file.isPdfFile
        isSpreadsheet = documentType == .spreadsheet
        isPresentation = documentType == .presentation
        isDrawing = documentType == .drawing
        isPdf = file.isPdfFile
        isSinglePage = onePageAtATime

        isArchive = file.isArchiveFile
        sheetsShareOnePage = sharedPage
        pageNames = (sharedPage ? sheets : views).map(\.name)
        pageURLs = views.map { base.appendingPathComponent($0.path) }
    }

    /// One page at a time fills the view, without the column's gaps, margins and shadows. A text
    /// document shows as pages for it, and otherwise unless the reader turned the borders off.
    private static func layOutPages(_ config: HtmlConfig, onePageAtATime: Bool) {
        config.pageLayout = onePageAtATime ? .single : .continuous
        config.pageBorders = !onePageAtATime
        config.textDocumentMargin = onePageAtATime || ReadingSettings.pageBorders
        config.textDocumentPagination = onePageAtATime || ReadingSettings.pageBorders
        config.textDocumentPageBorders = !onePageAtATime
    }

    /// The document behind the file. A csv is a one-sheet spreadsheet and a markdown file a text
    /// document, but an encoding odrcore cannot decode leaves them only the text view.
    static func document(of file: DecodedFile) throws -> OdrCoreObjC.Document? {
        if file.isDocumentFile {
            return try file.asDocumentFile().document()
        }
        if file.isCsvFile {
            return try? file.asCsvFile().document()
        }
        if file.isMarkdownFile {
            return try? file.asMarkdownFile().document()
        }
        return nil
    }

    /// The script the page hands its edits back through: the editor's log for
    /// a document or a text file, the marks for a pdf.
    @objc var editPayloadScript: String {
        isAnnotatable ? "odr.annotation.getAnnotations()" : "odr.editing.getOperations()"
    }

    /// Takes `payload` - the page's operations - into the open document. A pdf takes its marks only
    /// as it is written.
    func apply(_ payload: String) throws {
        lock.lock()
        defer { lock.unlock() }

        guard document != nil || textFile != nil else { return }

        do {
            if pageRepeatsEdits { try decodeAgain() }
            if let editSession {
                if try !Self.apply(payload, with: editSession) {
                    hasDroppedEdits = true
                }
            } else {
                try textFile?.edit(operations: payload)
            }
        } catch {
            pageRepeatsEdits = openedFile != nil
            throw error
        }
        appliedEdits += 1
    }

    /// Whether the page dropped the applied `payload` from its edits. Otherwise it went on, and
    /// hands them over again with the next ones.
    func pageCommitted(_ payload: String, _ committed: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard document != nil || textFile != nil else { return }

        if committed {
            openedFile?.remember(payload)
        } else {
            pageRepeatsEdits = true
        }
    }

    /// The document as it was opened, with only the edits the page does not have any more.
    private func decodeAgain() throws {
        guard let openedFile else { return }

        if document != nil {
            (document, editSession) = try openedFile.editable()
            servesOldPages = true
        } else {
            textFile = try openedFile.text()
        }
        pageRepeatsEdits = false
    }

    /// Writes the file with what was applied; a pdf with `marks`. The edits count as unwritten
    /// until `wrote` gets the answer: the system may still fail to put the file in place.
    func write(marks: String, into outputPath: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }

        // every kind of file is written beside the output and swapped in, so a
        // failed save leaves the open file as it was
        let output = URL(fileURLWithPath: outputPath)

        let staging = try stagingDirectory(for: output)
        defer { try? FileManager.default.removeItem(at: staging) }

        let temporary = stagedFile(in: staging, for: output)

        if let document {
            if let documentPassword {
                try document.save(to: temporary.path, password: documentPassword)
            } else {
                try document.save(to: temporary.path)
            }
        } else if let textFile {
            try textFile.save(to: temporary.path)
        } else if let pdfFile {
            try pdfFile.annotate(marks).write(to: temporary)
        } else {
            throw coreWrapperError(.unknown, "no editable file has been translated yet")
        }

        try moveIntoPlace(from: temporary, to: output)

        return appliedEdits
    }

    func wrote(_ edits: Int) {
        writtenEdits = max(writtenEdits, edits)
    }

    /// All of it at once, for a file without a page.
    func save(_ payload: String, into outputPath: String, applied: () -> Void = {}) throws {
        try apply(payload)
        pageCommitted(payload, true)
        applied()
        wrote(try write(marks: payload, into: outputPath))
    }

    /// The operations odrcore cannot take back. A payload it refuses after one of them would leave
    /// the document half changed.
    private static let lastingOperations: Set = ["deleteRows", "deleteColumns", "setListStart"]

    /// Applies the operations of `payload`, and answers whether all went in. `session` takes a
    /// payload whole or not at all, so after a refusal they go in one by one. A refused operation
    /// that only sets a property or a cell is left out alone. After any other, the rest could land
    /// in the wrong place, so it is left out too.
    static func apply(_ payload: String, with session: HtmlEditSession) throws -> Bool {
        let content = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
        let operations = content?["ops"] as? [[String: Any]] ?? []
        let names = operations.map { $0["op"] as? String ?? "" }

        if lastingOperations.isDisjoint(with: names) {
            do {
                _ = try session.apply(payload)

                return true
            } catch {
                // half of it is in, and must not go in a second time
                let isHalfDone = error.localizedDescription.contains("could not be taken back")
                guard !operations.isEmpty, !isHalfDone else { throw error }

                CrashManager.shared.log(error)
            }
        }

        var isComplete = true
        for (name, operation) in zip(names, operations) {
            let single = try JSONSerialization.data(withJSONObject: ["version": 3, "ops": [operation]])
            do {
                _ = try session.apply(String(decoding: single, as: UTF8.self))
            } catch {
                CrashManager.shared.log(error)
                isComplete = false
                guard name.hasPrefix("set"), name != "setText" else { break }
            }
        }

        return isComplete
    }

    /// A directory on `output`'s own volume, because `replaceItemAt` cannot swap across one.
    /// The caller has to delete it.
    private func stagingDirectory(for output: URL) throws -> URL {
        // a target the user has only just named does not exist yet, so its directory
        // names the volume instead
        let reference =
            FileManager.default.fileExists(atPath: output.path)
            ? output : output.deletingLastPathComponent()

        return try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: reference,
            create: true)
    }

    /// Keeps `output`'s extension, which is what odrcore detects the file type from.
    private func stagedFile(in directory: URL, for output: URL) -> URL {
        let staged = directory.appendingPathComponent("odr-save-\(UUID().uuidString)")

        guard !output.pathExtension.isEmpty else { return staged }

        return staged.appendingPathExtension(output.pathExtension)
    }

    private func moveIntoPlace(from temporary: URL, to output: URL) throws {
        // replaceItemAt needs something to replace, and a newly named target has nothing
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: output)
        }
    }

    /// Whether odrcore is serving this URL, rather than it being somewhere a
    /// link in the document leads.
    @objc static func isServedURL(_ url: URL) -> Bool {
        let port = PageServer.shared.port

        return port != 0 && url.scheme == "http" && url.host == "127.0.0.1"
            && url.port == Int(port)
    }
}
