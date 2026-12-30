import UIKit

/// New, move and delete for the sheet shown, at the end of the sheet tabs. Locked, they are
/// dimmed and offer Pro.
final class SheetTools: UIStackView {

    enum Edit: CaseIterable {
        case add, left, right, delete

        var symbol: String {
            switch self {
            case .add: return "plus"
            case .left: return "arrow.left"
            case .right: return "arrow.right"
            case .delete: return "trash"
            }
        }

        var label: String {
            switch self {
            case .add: return NSLocalizedString("sheet_new", comment: "")
            case .left: return NSLocalizedString("sheet_move_left", comment: "")
            case .right: return NSLocalizedString("sheet_move_right", comment: "")
            case .delete: return NSLocalizedString("sheet_delete", comment: "")
            }
        }
    }

    var onEdit: ((Edit) -> Void)?

    var isLocked = false {
        didSet { alpha = isLocked ? 0.45 : 1 }
    }

    /// What the menu offers for the sheet shown: the first has nowhere to go left, and the last
    /// one left stays.
    private(set) var offered: [Edit] = []

    private lazy var addButton = makeButton(Edit.add.symbol, label: Edit.add.label)
    private lazy var moreButton = makeButton("ellipsis", label: NSLocalizedString("tool_group_sheets", comment: ""))

    override init(frame: CGRect) {
        super.init(frame: frame)

        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .secondarySystemBackground
        addArrangedSubview(addButton)
        addArrangedSubview(moreButton)
        addButton.accessibilityIdentifier = "sheet-add"
        addButton.addAction(UIAction { [weak self] _ in self?.onEdit?(.add) }, for: .touchUpInside)
        moreButton.accessibilityIdentifier = "sheet-more"
        moreButton.showsMenuAsPrimaryAction = true
    }

    required init(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    private func makeButton(_ symbol: String, label: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true

        return button
    }

    func show(sheet: Int, of count: Int) {
        offered = (sheet > 0 ? [.left] : []) + (sheet < count - 1 ? [.right] : []) + (count > 1 ? [.delete] : [])
        moreButton.isEnabled = !offered.isEmpty
        moreButton.menu = UIMenu(
            children: offered.map { edit in
                UIAction(
                    title: edit.label, image: UIImage(systemName: edit.symbol),
                    attributes: edit == .delete ? .destructive : []
                ) { [weak self] _ in self?.onEdit?(edit) }
            })
    }
}
