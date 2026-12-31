import UIKit

/// How documents look: the reader's menu and Settings both change these, and an open document is
/// rendered again for them.
enum ReadingSettings {

    static let didChange = Notification.Name("ReadingSettingsDidChange")

    private static let pageBordersKey = "page_borders"
    private static let documentsLightKey = "documents_light"
    private static let pdfPageByPageKey = "pdf_page_by_page"
    private static let textPageByPageKey = "text_page_by_page"
    private static let textScaleKey = "text_scale"

    /// Whether a text document shows as pages, with a printed page's side margins. On unless
    /// turned off: the pages are the document as it was written.
    static var pageBorders: Bool {
        get { UserDefaults.standard.object(forKey: pageBordersKey) as? Bool ?? true }
        set { set(newValue, pageBordersKey) }
    }

    /// Whether documents stay light while the phone is dark. A PDF stays light either way.
    static var keepsDocumentsLight: Bool {
        get { UserDefaults.standard.bool(forKey: documentsLightKey) }
        set { set(newValue, documentsLightKey) }
    }

    /// Whether a PDF shows one page at a time; the reader renders again itself when it changes.
    static var pdfPageByPage: Bool {
        get { UserDefaults.standard.bool(forKey: pdfPageByPageKey) }
        set { UserDefaults.standard.set(newValue, forKey: pdfPageByPageKey) }
    }

    /// The same for a text document, apart from the PDFs: a book reads well this way, a form does not.
    static var textPageByPage: Bool {
        get { UserDefaults.standard.bool(forKey: textPageByPageKey) }
        set { UserDefaults.standard.set(newValue, forKey: textPageByPageKey) }
    }

    /// The sizes the text of a text document reads at, 1 being its own. Within what odrcore takes.
    static let textScales = [0.75, 0.85, 1, 1.15, 1.3, 1.5, 1.75, 2, 2.5, 3]

    /// The size text documents open at. The open page is scaled as it is, without a new render.
    /// Until the reader picks one, the phone's text size, as the step nearest to it.
    static var textScale: Double {
        get { UserDefaults.standard.object(forKey: textScaleKey) as? Double ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: textScaleKey) }
    }

    /// All that a rendering depends on, to tell whether it is still what the reader wants.
    struct Values: Equatable {
        let pageBorders, keepsDocumentsLight, pdfPageByPage, textPageByPage: Bool
        let textScale: Double

        static var current: Values {
            Values(
                pageBorders: ReadingSettings.pageBorders, keepsDocumentsLight: ReadingSettings.keepsDocumentsLight,
                pdfPageByPage: ReadingSettings.pdfPageByPage, textPageByPage: ReadingSettings.textPageByPage,
                textScale: ReadingSettings.textScale)
        }
    }

    /// Notes the phone's text size now and whenever it changes. Once, at launch. A default, which
    /// documents can read on the thread they load on.
    static func followPhoneTextSize() {
        let note = {
            let scale = textScale(for: UIApplication.shared.preferredContentSizeCategory)
            UserDefaults.standard.register(defaults: [textScaleKey: scale])
        }
        note()
        NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
        ) { _ in note() }
    }

    /// The step nearest to how much larger than usual the system draws body text at `category`.
    static func textScale(for category: UIContentSizeCategory) -> Double {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let usual = UITraitCollection(preferredContentSizeCategory: .large)
        let scale =
            UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
            / UIFont.preferredFont(forTextStyle: .body, compatibleWith: usual).pointSize

        return textScales.min { abs($0 - scale) < abs($1 - scale) } ?? 1
    }

    /// The size as the reader sees it, such as 115%.
    static func percent(_ scale: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent

        return formatter.string(from: NSNumber(value: scale)) ?? "\(Int((scale * 100).rounded()))%"
    }

    private static func set(_ value: Bool, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
