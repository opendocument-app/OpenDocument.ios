import OdrCore
import OdrCoreObjC

extension DecodedFile {

    /// The document behind the file. A csv is a one-sheet spreadsheet and a markdown file a text
    /// document, but an encoding odrcore cannot decode leaves them only the text view.
    func anyDocument() throws -> OdrCoreObjC.Document? {
        if isDocumentFile { return try asDocumentFile().document() }
        if isCsvFile { return try? asCsvFile().document() }
        if isMarkdownFile { return try? asMarkdownFile().document() }

        return nil
    }
}
