import Foundation

/// What Pro adds, as the reader runs into it.
/// The names that OpenDocument.droid reports the same gate under.
enum ProFeature {
    case formatting
    case sheet
    case pdf
    case slides

    var message: String {
        switch self {
        case .formatting: return NSLocalizedString("pro_feature_formatting", comment: "")
        case .slides: return NSLocalizedString("pro_feature_slides", comment: "")
        case .sheet: return NSLocalizedString("pro_feature_sheet", comment: "")
        case .pdf: return NSLocalizedString("pro_feature_pdf", comment: "")
        }
    }
}
