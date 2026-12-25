import UIKit

/// The open documents as a list, behind the number.
final class OpenDocumentsList: UITableViewController {

    private weak var owner: DocumentsViewController?
    private let offersFiles: Bool
    /// The one seen last on top.
    private(set) var documents: [OpenDocument] = []

    init(of owner: DocumentsViewController, offersFiles: Bool) {
        self.owner = owner
        self.offersFiles = offersFiles
        super.init(style: .insetGrouped)

        title = NSLocalizedString("open_documents", comment: "")
        read()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    private func read() {
        documents = (owner?.documents ?? []).sorted { one, other in
            if one === owner?.front { return true }
            if other === owner?.front { return false }

            return one.lastSeen > other.lastSeen
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { offersFiles ? 2 : 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? documents.count : 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        var content = cell.defaultContentConfiguration()
        guard indexPath.section == 0 else {
            content.text = NSLocalizedString("open_a_file", comment: "")
            content.textProperties.color = .tintColor
            content.image = UIImage(systemName: "plus")
            cell.contentConfiguration = content
            cell.accessoryView = nil
            cell.accessibilityTraits = .button

            return cell
        }

        let document = documents[indexPath.row]
        let isUnsaved = document.hasUnsavedEdits
        content.text = document.name
        content.textProperties.numberOfLines = 1
        content.textProperties.lineBreakMode = .byTruncatingMiddle
        content.secondaryText = Self.age(isOnScreen(document) ? Date() : document.lastSeen)
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: document.kind.symbol)
        content.imageProperties.tintColor = document.kind.color
        cell.contentConfiguration = content
        cell.accessoryView = makeEnd(of: document, isUnsaved: isUnsaved)
        cell.accessibilityTraits = .button
        cell.accessibilityValue = isUnsaved ? NSLocalizedString("alert_unsaved_changes", comment: "") : nil
        cell.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("close_document", comment: "")) { [weak self] _ in
                self?.close(document)

                return true
            }
        ]

        return cell
    }

    private func isOnScreen(_ document: OpenDocument) -> Bool {
        owner?.isOnScreen == true && owner?.shown.contains { $0 === document } == true
    }

    /// "Now", or how long ago.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        formatter.formattingContext = .beginningOfSentence
        let seconds = now.timeIntervalSince(date)

        return seconds < 60
            ? formatter.localizedString(from: DateComponents(second: 0))
            : formatter.localizedString(fromTimeInterval: -seconds)
    }

    /// The dot of unsaved edits, and the cross.
    private func makeEnd(of document: OpenDocument, isUnsaved: Bool) -> UIView {
        let dot = UIView()
        dot.backgroundColor = .tintColor
        dot.layer.cornerRadius = 4
        dot.isHidden = !isUnsaved
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let cross = UIButton(
            type: .system, primaryAction: UIAction { [weak self] _ in self?.close(document) })
        cross.setImage(UIImage(systemName: "xmark"), for: .normal)
        cross.tintColor = .secondaryLabel
        cross.accessibilityLabel = NSLocalizedString("close_document", comment: "")
        cross.widthAnchor.constraint(equalToConstant: 44).isActive = true
        cross.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let end = UIStackView(arrangedSubviews: [dot, cross])
        end.alignment = .center
        end.spacing = 4
        end.frame = CGRect(x: 0, y: 0, width: isUnsaved ? 56 : 44, height: 44)

        return end
    }

    /// Closes at once without unsaved edits. With them the list goes, and the document asks.
    func close(_ document: OpenDocument) {
        guard let owner else { return }

        guard !document.hasUnsavedEdits else {
            dismiss(animated: true) { [weak owner] in
                guard let owner else { return }
                owner.pick(document)
                owner.close(document)
            }

            return
        }
        guard owner.documents.count > 1 else {
            dismiss(animated: true) { [weak owner] in owner?.close(document) }

            return
        }

        owner.close(document)
        read()
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let owner = owner
        let document = indexPath.section == 0 ? documents[indexPath.row] : nil
        dismiss(animated: true) {
            if let document {
                owner?.pick(document)
            } else {
                owner?.openAnotherFile()
            }
        }
    }
}
