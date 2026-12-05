import OdrCoreObjC
import UIKit

/// What Create Document offers: a text document, a spreadsheet or a presentation. A tap on a row
/// makes the OpenDocument file, the chip at its end the Office one. The core makes the file, and
/// the browser files it in the open folder.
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

        let rows = UIStackView(arrangedSubviews: [title] + Self.kinds.map(makeRow))
        rows.axis = .vertical
        rows.spacing = 8
        rows.setCustomSpacing(16, after: title)
        rows.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rows)

        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            rows.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    /// The row makes the OpenDocument file; the chip at its end the Office one.
    private func makeRow(_ kind: Kind) -> UIView {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = .secondarySystemGroupedBackground
        configuration.baseForegroundColor = .label
        configuration.title = kind.label
        configuration.image = Self.icon(kind.symbol)
        configuration.imagePadding = 12
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 88)
        let row = UIButton(
            configuration: configuration,
            primaryAction: UIAction { [weak self] _ in self?.pick(kind, kind.openDocument) })
        row.contentHorizontalAlignment = .leading
        row.accessibilityIdentifier = "new-\(kind.symbol)"

        let format = ((try? Odr.extension(fileType: kind.office)) ?? "").uppercased()
        var chipConfiguration = UIButton.Configuration.tinted()
        chipConfiguration.title = format
        chipConfiguration.cornerStyle = .capsule
        chipConfiguration.buttonSize = .small
        let chip = UIButton(
            configuration: chipConfiguration,
            primaryAction: UIAction { [weak self] _ in self?.pick(kind, kind.office) })
        chip.accessibilityLabel = String(
            format: NSLocalizedString("new_office_format", comment: ""), kind.label, format)
        chip.accessibilityIdentifier = "new-\(kind.symbol)-office"
        chip.translatesAutoresizingMaskIntoConstraints = false

        // side by side rather than one in the other: VoiceOver reaches nothing inside a button
        let container = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        container.addSubview(chip)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: container.topAnchor),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
            chip.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            chip.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])

        return container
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
