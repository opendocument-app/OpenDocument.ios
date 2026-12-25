/// What a document is, for its picture and its colour.
enum DocumentKind: String, Codable {
    case text, sheet, presentation, pdf, other
}
