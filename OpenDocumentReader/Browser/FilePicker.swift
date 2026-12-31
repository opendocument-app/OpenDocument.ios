import UIKit
import UniformTypeIdentifiers

/// The system's picker, for another file while a document is on screen.
final class FilePicker: NSObject, UIDocumentPickerDelegate {

    private var picked: ((URL) -> Void)?

    func present(from host: UIViewController, picked: @escaping (URL) -> Void) {
        self.picked = picked
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.types)
        picker.delegate = self
        host.present(picker, animated: true)
    }

    /// The types the app says it opens.
    private static let types: [UTType] = {
        let declared = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let types = declared.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }

        return types.isEmpty ? [.item] : types
    }()

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, let picked else { return }
        self.picked = nil

        // it goes away first, or it would be in the way of the document
        DispatchQueue.main.async { picked(url) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        picked = nil
    }
}
