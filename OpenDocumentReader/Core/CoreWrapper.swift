import Foundation
import OdrCore
import OdrCoreObjC

enum CoreWrapperError: Int, Error {
    case unknown = 1
    case wrongPassword = 2
    /// Not something odrcore renders for us — see the guard in `CoreWrapper.decode`.
    case unsupportedFileType = 3
    /// Locked with a cipher odrcore cannot decrypt, whatever the password, for
    /// example a legacy Word file with XOR obfuscation.
    case undecryptable = 4
}

/// One file as odrcore has it open: its pages on a server, and what takes its edits. Rendering the
/// file again makes a new one.
final class CoreWrapper {

    let translation: Translation
    /// What the file was before any save, for a file that takes edits.
    let openedFile: OpenedFile?
    /// The copy that is read, also of a file that takes no edits.
    private let source: OpenedFile?
    private let server: PageServer
    private var content: Content

    /// What a save writes.
    private enum Content {
        /// It knows what earlier edits created, so the page can stay after a save. The password is
        /// what every save encrypts with; nil for a file without one.
        case document(OdrCoreObjC.Document, password: String?)
        case text(TextFile)
        case pdf(PdfFile)
        case readOnly
    }

    /// How many times the page handed over edits, and how many of those are in the file.
    private var appliedEdits = 0
    private var writtenEdits = 0
    /// How many of them `content` has. As that, only for `work`.
    private var takenEdits = 0
    /// Whether taking edits failed, which leaves `content` without them or with a part.
    private var mustStartOver = false
    /// Whether odrcore refused edits that the page still shows, which are in no save.
    private(set) var hasDroppedEdits: Bool {
        get { lock.withLock { dropped } }
        set { lock.withLock { dropped = newValue } }
    }
    private var dropped = false
    private let lock = NSLock()

    /// Takes the edits and writes them, one after the other: `content` belongs to it.
    private let work = DispatchQueue(label: "app.opendocument.reader.edits", qos: .userInitiated)

    /// Whether the open document has edits that no save wrote.
    var hasUnwrittenEdits: Bool { appliedEdits > writtenEdits }

    // MARK: - opening

    init(
        opening path: String, password: String?, editable: Bool = true, scope: HtmlEditingScope,
        on server: PageServer = PageServer()
    ) throws {
        // odrcore goes on reading the file while it is open, also for a save, and another app may
        // replace the one that was opened
        let copy = try? OpenedFile(copying: URL(fileURLWithPath: path), password: nil)
        let (file, isEncrypted) = try Self.decode(copy?.url.path ?? path, password: password)
        let rendered = try Self.render(
            file, password: isEncrypted ? password ?? "" : nil, editable: editable,
            config: HtmlConfig(forReaderWith: scope))

        var translation = rendered.translation
        let views = Self.selectViews(rendered.service.views, of: translation, isWorkbook: rendered.isWorkbook)
        guard let first = views.pages.first else { throw CoreWrapperError.unknown }

        translation.pageNames = views.tabs.map(\.name)
        translation.pageSize = first.pageSize.map { CGSize(width: $0.width, height: $0.height) }
        translation.isPrintablePdf = file.isPdfFile && !isEncrypted
        translation.hasText = file.capabilities.translateText
        translation.isArchive = file.isArchiveFile

        let base = try server.serve(rendered.service)
        translation.pageURLs = views.pages.map { base.appendingPathComponent($0.path) }

        self.translation = translation
        self.server = server
        content = rendered.content
        source = copy
        if case .readOnly = rendered.content {
            openedFile = nil
        } else {
            copy?.password = isEncrypted ? password : nil
            openedFile = copy
        }
    }

    private static func decode(_ path: String, password: String?) throws -> (file: DecodedFile, isEncrypted: Bool) {
        // it throws where the file cannot be read, and that is not a broken document
        let fileTypes = (try? DecodedFile.listFileTypes(path: path)) ?? []
        guard !fileTypes.isEmpty else { throw CoreWrapperError.unsupportedFileType }

        var file = try DecodedFile.decode(path: path)
        let isEncrypted = file.isPasswordEncrypted
        if isEncrypted {
            do {
                file = try file.decrypt(withPassword: password ?? "")
            } catch ODRError.wrongPassword {
                throw CoreWrapperError.wrongPassword
            } catch ODRError.unsupportedOperation, ODRError.unsupportedCryptoAlgorithm {
                throw CoreWrapperError.undecryptable
            }
        }
        guard Odr.capabilities(fileType: file.fileType).translateHtml else {
            throw CoreWrapperError.unsupportedFileType
        }

        return (file, isEncrypted)
    }

    private struct Rendered {
        var service: HtmlService
        var content: Content
        var translation: Translation
        /// Also a csv.
        var isWorkbook = false
    }

    /// `password` is nil for a file without one.
    private static func render(
        _ file: DecodedFile, password: String?, editable: Bool, config: HtmlConfig
    ) throws -> Rendered {
        if let document = try file.findDocument() {
            return try render(document, of: file, password: password, editable: editable, config: config)
        }

        var translation = Translation()
        var content = Content.readOnly
        switch file.editableContent(document: nil) {
        case .text:
            content = .text(try file.asTextFile())
            translation.isEditable = true
            translation.isPlainText = true
        case .marks:
            content = .pdf(try file.asPdfFile())
            translation.isAnnotatable = true
        default: break
        }
        translation.kind = file.isPdfFile ? .pdf : .other
        translation.isSinglePage = file.isPdfFile && ReadingSettings.pdfPageByPage
        config.editable = editable && (translation.isEditable || translation.isAnnotatable)
        config.layOutPages(onePageAtATime: translation.isSinglePage)

        return Rendered(
            service: try HtmlTranslator.translate(file: file, config: config), content: content,
            translation: translation)
    }

    private static func render(
        _ document: OdrCoreObjC.Document, of file: DecodedFile, password: String?, editable: Bool, config: HtmlConfig
    ) throws -> Rendered {
        let type = document.documentType
        // a decrypted file is only ever written with its password, which must not be empty
        let isEditable = file.editableContent(document: document) == .document && password?.isEmpty != true

        var translation = Translation()
        translation.kind =
            type == .text ? .text : type == .spreadsheet ? .sheet : type == .presentation ? .presentation : .other
        translation.isDrawing = type == .drawing
        translation.isEditable = isEditable
        translation.isLockedByPassword = password != nil && document.isEditable && !isEditable
        translation.isSinglePage = type == .text && ReadingSettings.textPageByPage
        translation.sheetsShareOnePage =
            type == .spreadsheet && !file.isCsvFile && translation.isEditable && HtmlConfig.fitsOnePage(document)

        config.editable = editable && translation.isEditable
        config.layOutPages(onePageAtATime: translation.isSinglePage)
        if translation.sheetsShareOnePage { config.pageLayout = .single }

        return Rendered(
            service: try HtmlTranslator.translate(document: document, config: config),
            content: isEditable ? .document(document, password: password) : .readOnly,
            translation: translation, isWorkbook: type == .spreadsheet)
    }

    /// The pages to show, and the views the tabs are named after. A workbook has a page per sheet,
    /// unless one page holds them all; anything else has its combined view where there is one: every
    /// slide of a presentation, every page of a pdf. That view is not told by its name, which a
    /// sheet can have too.
    private static func selectViews(
        _ views: [HtmlView], of translation: Translation, isWorkbook: Bool
    ) -> (pages: [HtmlView], tabs: [HtmlView]) {
        let sheets = views.filter { $0.kind != .document }
        if isWorkbook, !translation.sheetsShareOnePage { return (sheets, sheets) }

        let combined = views.filter { $0.kind == .document }
        let pages = combined.isEmpty ? views : combined

        return (pages, translation.sheetsShareOnePage ? sheets : pages)
    }

    /// Whether `url` is one of the pages, rather than somewhere a link in the document leads.
    func serves(_ url: URL) -> Bool { server.serves(url) }

    // MARK: - edits

    /// Takes `payload` - the page's operations, which the page does not have any more - into the open
    /// document. A pdf takes its marks only as it is written. After a failure the next call takes
    /// these edits again.
    func apply(_ payload: String) throws {
        let edits = receive(payload)
        try work.sync { try take(edits) }
    }

    /// As ``apply(_:)``, with the work in the background. The edits count as unwritten at once.
    /// Called, and answers, on the main thread.
    func apply(_ payload: String, then: @escaping (Result<Void, Error>) -> Void) {
        let edits = receive(payload)
        work.async {
            let result = Result { try self.take(edits) }
            DispatchQueue.main.async { then(result) }
        }
    }

    /// Edits that wait for `work`.
    private struct Edits {
        let payload: String
        let number: Int
        /// All until these, to start over from.
        let all: [String]
    }

    private func receive(_ payload: String) -> Edits {
        if translation.isEditable {
            appliedEdits += 1
            openedFile?.remember(payload)
        }

        return Edits(payload: payload, number: appliedEdits, all: openedFile?.saves ?? [])
    }

    private func take(_ edits: Edits) throws {
        guard translation.isEditable else { return }

        do {
            if mustStartOver { try startOver(with: edits.all) } else { try take(edits.payload) }
            takenEdits = edits.number
        } catch {
            // without the opened file there is nothing to start over from
            if openedFile == nil { hasDroppedEdits = true } else { mustStartOver = true }
            throw error
        }
    }

    private func take(_ payload: String) throws {
        switch content {
        case .document(let document, _):
            if try !document.applyWhatFits(of: payload) { hasDroppedEdits = true }
        case .text(let text): try text.edit(operations: payload)
        case .pdf, .readOnly: break
        }
    }

    /// The document as it was opened, with all edits since.
    private func startOver(with edits: [String]) throws {
        guard let openedFile else { return }

        let file = try openedFile.decode()
        switch content {
        case .document(_, let password):
            guard let document = try file.findDocument() else { throw CoreWrapperError.unknown }
            content = .document(document, password: password)
        case .text: content = .text(try file.asTextFile())
        case .pdf, .readOnly: return
        }
        for payload in edits { try take(payload) }
        mustStartOver = false
    }

    // MARK: - saving

    /// Writes the file with what was applied; a pdf with `marks`. The edits count as unwritten
    /// until `wrote` gets the answer: the system may still fail to put the file in place.
    func write(marks: String, into outputPath: String) throws -> Int {
        try work.sync {
            try writeContent(marks: marks, to: URL(fileURLWithPath: outputPath))

            return takenEdits
        }
    }

    private func writeContent(marks: String, to output: URL) throws {
        try FileReplacement.write(to: output) { file in
            switch content {
            case .document(let document, let password?): try document.save(to: file.path, password: password)
            case .document(let document, nil): try document.save(to: file.path)
            case .text(let text): try text.save(to: file.path)
            case .pdf(let pdf): try pdf.annotate(marks).write(to: file)
            case .readOnly: throw CoreWrapperError.unknown
            }
        }
    }

    func wrote(_ edits: Int) {
        writtenEdits = max(writtenEdits, edits)
    }

    /// All of it at once, for a file without a page.
    func save(_ payload: String, into outputPath: String, applied: () -> Void = {}) throws {
        try apply(payload)
        applied()
        wrote(try write(marks: payload, into: outputPath))
    }
}
