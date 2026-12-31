import OdrCoreObjC
import UIKit

/// What Create Document offers: a text document, a spreadsheet or a presentation. A switch above
/// the rows picks OpenDocument or Office for all three, and each row shows the ending it makes.
/// The device keeps the switch. The core makes the file, and the browser files it in the open
/// folder.
final class NewDocumentSheet: UIViewController, UIAdaptivePresentationControllerDelegate {

    /// A kind of document, in the OpenDocument format and in the Office one.
    struct Kind {
        let label: String
        let symbol: String
        let openDocument: FileType
        let office: FileType
    }

    /// Those the core can make in both formats.
    static let kinds: [Kind] = [
        Kind(
            label: NSLocalizedString("new_text_document", comment: ""), symbol: "doc.text",
            openDocument: .openDocumentText, office: .officeOpenXmlDocument),
        Kind(
            label: NSLocalizedString("new_spreadsheet", comment: ""), symbol: "tablecells",
            openDocument: .openDocumentSpreadsheet, office: .officeOpenXmlWorkbook),
        Kind(
            label: NSLocalizedString("new_presentation", comment: ""), symbol: "play.rectangle",
            openDocument: .openDocumentPresentation, office: .officeOpenXmlPresentation),
    ].filter { Odr.capabilities(fileType: $0.openDocument).create && Odr.capabilities(fileType: $0.office).create }

    /// Whether the rows make Office files; kept from the last time on this device.
    static var office: Bool {
        get { UserDefaults.standard.bool(forKey: "new_document_office") }
        set { UserDefaults.standard.set(newValue, forKey: "new_document_office") }
    }

    /// An empty document of `type`, named `name`, in a folder of its own that the browser moves
    /// it out of.
    static func create(_ type: FileType, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let url = folder.appendingPathComponent(name).appendingPathExtension(try Odr.extension(fileType: type))
        try OdrCoreObjC.Document.create(fileType: type).save(to: url.path)

        return url
    }

    /// Called once: with the kind and type picked, or nil where the sheet was closed.
    private let finished: (Kind?, FileType?) -> Void
    private var isFinished = false
    /// Each row's ending, for the switch to change.
    private var endings: [(Kind, UILabel, UIButton)] = []

    init(finished: @escaping (Kind?, FileType?) -> Void) {
        self.finished = finished

        super.init(nibName: nil, bundle: nil)

        if let sheet = sheetPresentationController {
            sheet.detents = [.medium()]
            sheet.prefersGrabberVisible = true
        }
        presentationController?.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemGroupedBackground

        let title = UILabel()
        title.text = NSLocalizedString("new_document", comment: "")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header

        // brand names, not translated
        let format = UISegmentedControl(items: ["OpenDocument", "Office"])
        format.selectedSegmentIndex = Self.office ? 1 : 0
        format.accessibilityIdentifier = "new-format"
        format.addAction(
            UIAction { [weak self] action in
                guard let control = action.sender as? UISegmentedControl else { return }
                Self.office = control.selectedSegmentIndex == 1
                self?.showEndings()
            }, for: .valueChanged)

        let rows = UIStackView(arrangedSubviews: [title, format] + Self.kinds.map(makeRow))
        rows.axis = .vertical
        rows.spacing = 8
        rows.setCustomSpacing(16, after: title)
        rows.setCustomSpacing(16, after: format)
        rows.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rows)

        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            rows.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    /// A row makes its kind in the format the switch picks, and shows that format's ending.
    private func makeRow(_ kind: Kind) -> UIView {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = .secondarySystemGroupedBackground
        configuration.baseForegroundColor = .label
        configuration.title = kind.label
        configuration.image = Self.icon(kind.symbol)
        configuration.imagePadding = 12
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 72)
        let row = UIButton(
            configuration: configuration,
            primaryAction: UIAction { [weak self] _ in self?.pick(kind, Self.office ? kind.office : kind.openDocument) }
        )
        row.contentHorizontalAlignment = .leading
        row.accessibilityIdentifier = "new-\(kind.symbol)"

        let ending = UILabel()
        ending.font = .preferredFont(forTextStyle: .body)
        ending.adjustsFontForContentSizeCategory = true
        ending.textColor = .secondaryLabel
        // read as the row's value instead
        ending.isAccessibilityElement = false
        ending.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(ending)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
            ending.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            ending.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])

        endings.append((kind, ending, row))
        showEndings()

        return row
    }

    private func showEndings() {
        for (kind, label, row) in endings {
            let type = Self.office ? kind.office : kind.openDocument
            label.text = "." + ((try? Odr.extension(fileType: type)) ?? "")
            row.accessibilityValue = label.text
        }
    }

    /// The symbol in a box of one width, so the three titles start in one line.
    private static func icon(_ symbol: String) -> UIImage? {
        guard
            let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
        else { return nil }
        let box = CGSize(width: 32, height: image.size.height)

        return UIGraphicsImageRenderer(size: box).image { _ in
            image.draw(at: CGPoint(x: (box.width - image.size.width) / 2, y: 0))
        }.withRenderingMode(.alwaysTemplate)
    }

    private func pick(_ kind: Kind, _ type: FileType) {
        guard !isFinished else { return }
        isFinished = true

        dismiss(animated: true) { [finished] in finished(kind, type) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard !isFinished else { return }
        isFinished = true

        finished(nil, nil)
    }
}

/// UIKit can report a failed import even after moving the new document. Follow that file across
/// the move, including any rename, without guessing from the names of other documents.
struct NewDocumentMove {
    private let source: URL
    private let reference: CFURL

    init?(_ source: URL) {
        // Keep the reference as CFURL. Bridging to Swift URL turns it back into the original path.
        guard let reference = CFURLCreateFileReferenceURL(nil, source as CFURL, nil) else { return nil }

        self.source = source
        self.reference = reference.takeRetainedValue()
    }

    func destination(
        from original: URL,
        in documents: URL? = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    ) -> URL? {
        guard Self.resolved(original) == Self.resolved(source),
            let path = CFURLCreateFilePathURL(nil, reference, nil)?.takeRetainedValue(), let documents
        else { return nil }

        // on a device the reference says /private/var, and a resolved url /var
        let file = (path as URL).resolvingSymlinksInPath()
        let root = documents.resolvingSymlinksInPath().path
        guard file.path.hasPrefix(root + "/"), !file.path.dropFirst(root.count).contains("/.") else { return nil }

        return file
    }

    /// By its folder, which still exists once the file has moved: only what exists is resolved.
    private static func resolved(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
    }
}
