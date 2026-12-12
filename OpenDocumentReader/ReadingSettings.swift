import Foundation

/// How documents look: the reader's menu and Settings both change these, and an open document is
/// rendered again for them.
enum ReadingSettings {

    static let didChange = Notification.Name("ReadingSettingsDidChange")

    private static let pageBordersKey = "page_borders"
    private static let documentsLightKey = "documents_light"
    private static let pdfPageByPageKey = "pdf_page_by_page"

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

    /// Whether a PDF shows one page at a time, turned sideways like a book. Changed from the reader,
    /// which renders again at the page on screen itself.
    static var pdfPageByPage: Bool {
        get { UserDefaults.standard.bool(forKey: pdfPageByPageKey) }
        set { UserDefaults.standard.set(newValue, forKey: pdfPageByPageKey) }
    }

    private static func set(_ value: Bool, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
