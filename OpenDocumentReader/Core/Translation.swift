import CoreGraphics
import Foundation

/// What odrcore made of a file: its pages, and what can be done with it.
struct Translation {
    /// A name per tab.
    var pageNames: [String] = []
    var pageURLs: [URL] = []
    /// Whether one page holds all the sheets of a workbook and shows one at a time, which the
    /// sheet tools need. `pageNames` then has a name per sheet, and `pageURLs` the one page.
    var sheetsShareOnePage = false

    var kind = DocumentKind.other
    /// Whether odrcore saw only a container, so the page is a listing of what is inside it.
    var isArchive = false
    var isDrawing = false
    /// Whether the file takes an edit, and a save of it.
    var isEditable = false
    /// Whether the file is a pdf that takes marks.
    var isAnnotatable = false
    /// Whether the file is a format that edits, but odrcore cannot save it with the password it
    /// opened with, so Edit only says why.
    var isLockedByPassword = false
    /// Whether the file is plain text, which takes typing but no formatting.
    var isPlainText = false
    /// Whether the file is a pdf the print system can read as it is.
    var isPrintablePdf = false
    /// Whether the file has text to read aloud, which an image has not.
    var hasText = false
    /// Whether the pages show one at a time - see `ReadingSettings.pdfPageByPage`.
    var isSinglePage = false
    /// The size of the first page, in points; nil where it has none.
    var pageSize: CGSize?

    /// Page borders and the text size change how a text document reads.
    var isTextDocument: Bool { kind == .text }
    var isPresentation: Bool { kind == .presentation }
    var isPdf: Bool { kind == .pdf }
}
