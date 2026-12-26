import UIKit

/// One of the open documents. Its reader may be gone while it is not shown: the place is
/// remembered, and unsaved edits wait in a checkpoint.
final class OpenDocument {

    let url: URL
    private(set) var kind: DocumentKind
    /// When it was on screen last.
    var lastSeen = Date()
    var reader: DocumentViewController?
    /// The unsaved edits while there is no reader.
    private(set) var kept: Checkpoint? {
        didSet {
            if let kept { Checkpoints.shared.hold(kept.id) }
            if let oldValue { Checkpoints.shared.release(oldValue.id) }
        }
    }
    /// For the way back, only in memory.
    private var password: String?

    private let holdsAccess: Bool

    init(url: URL, kind: DocumentKind = .other, reader: DocumentViewController? = nil) {
        self.url = url
        self.kind = kind
        self.reader = reader
        // a file picked in another place stays readable while its document is open
        holdsAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if let kept { Checkpoints.shared.release(kept.id) }
        if holdsAccess { url.stopAccessingSecurityScopedResource() }
    }

    var key: String { ReadingPositions.key(of: url) }
    var name: String { url.deletingPathExtension().lastPathComponent }

    var hasUnsavedEdits: Bool {
        if let reader { return reader.holdsUnsavedEdits }

        return kept != nil || !Checkpoints.shared.left(of: url).isEmpty
    }

    /// Follows what the reader found out about the file.
    func readKind() {
        guard let document = reader?.document, document.result != nil else { return }

        kind = document.kind
    }

    /// A reader with this document in it, not opened yet.
    func makeReader() -> DocumentViewController? {
        let storyboard = UIStoryboard(name: "Main", bundle: nil)
        guard
            let reader = storyboard.instantiateViewController(withIdentifier: "TextDocumentViewController")
                as? DocumentViewController
        else {
            CrashManager.shared.log("TextDocumentViewController missing from Main.storyboard")

            return nil
        }

        reader.loadViewIfNeeded()
        let document = Document(fileURL: url)
        if let password { document.password = password }
        reader.document = document
        if let kept {
            reader.open(kept, in: document)
            self.kept = nil
        }
        self.reader = reader

        return reader
    }

    /// Lets the reader go to free its memory. Edits that cannot be kept keep it.
    func unload(_ done: @escaping (Bool) -> Void) {
        guard let reader, let document = reader.document, reader.hasRenderedDocument else { return done(false) }

        reader.rememberPosition()
        reader.keepForReturn { [weak self, weak reader] kept, isSafe in
            guard let self, let reader, self.reader === reader, isSafe, reader.view.isHidden else {
                return done(false)
            }

            self.kept = kept
            self.password = document.password
            reader.letGo()
            self.reader = nil
            done(true)
        }
    }

    /// The next reader opens with these edits.
    func restoreNext(_ kept: Checkpoint) {
        self.kept = kept
    }

    /// Lets the next reader open with the newest changes.
    func takeChanges() {
        if kept == nil { kept = Checkpoints.shared.left(of: url).first }
    }

    /// The document closes. Edits that are still kept are offered again.
    func forget() {
        kept = nil
    }
}

extension DocumentKind {
    /// The band of the home screen's tiles.
    var color: UIColor {
        switch self {
        case .text: return .systemBlue
        case .sheet: return .systemGreen
        case .presentation: return .systemOrange
        case .pdf: return .systemRed
        case .other: return .systemGray
        }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.text"
        case .sheet: return "tablecells"
        case .presentation: return "play.rectangle"
        case .pdf: return "doc.richtext"
        case .other: return "doc"
        }
    }
}
