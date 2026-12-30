import UIKit

/// The open documents where the name stands in a wide window's bar: a tab each, and the ones
/// without room behind a number.
final class DocumentTabs: UIView {

    struct Tab: Equatable {
        var name: String
        var kind: DocumentKind
        var isUnsaved: Bool
    }

    static let narrowest: CGFloat = 120
    static let widest: CGFloat = 220
    static let gap: CGFloat = 4

    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?

    let more = DocumentNumber()
    private(set) var tabs: [Tab] = []
    private var selected = 0
    private var views: [TabView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)

        addSubview(more)
        accessibilityContainerType = .list
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ tabs: [Tab], selected: Int) {
        guard tabs != self.tabs || selected != self.selected else { return }

        self.tabs = tabs
        self.selected = selected
        views.forEach { $0.removeFromSuperview() }
        views = tabs.enumerated().map { index, tab in
            let view = TabView(tab, isSelected: index == selected)
            view.addAction(UIAction { [weak self] _ in self?.onSelect?(index) }, for: .touchUpInside)
            view.cross.addAction(UIAction { [weak self] _ in self?.onClose?(index) }, for: .touchUpInside)
            addSubview(view)

            return view
        }
        setNeedsLayout()
    }

    /// Which tabs have room, the selected one always.
    static func visible(count: Int, selected: Int, width: CGFloat) -> Range<Int> {
        let all = Int((width + gap) / (narrowest + gap))
        guard count > all else { return 0..<count }

        let room = max(1, Int((width - DocumentNumber.size + gap) / (narrowest + gap)))
        let start = min(max(0, selected - room + 1), count - room)

        return start..<(start + min(room, count))
    }

    var visibleTabs: Range<Int> { Self.visible(count: tabs.count, selected: selected, width: bounds.width) }

    override func layoutSubviews() {
        super.layoutSubviews()

        let visible = visibleTabs
        let isCut = visible.count < tabs.count
        more.isHidden = !isCut
        more.number = tabs.count
        let room = bounds.width - (isCut ? DocumentNumber.size + Self.gap : 0)
        let width = min(Self.widest, (room + Self.gap) / CGFloat(max(1, visible.count)) - Self.gap)
        let taken = CGFloat(visible.count) * (width + Self.gap) - Self.gap
        let height = min(36, bounds.height)
        var x = isCut ? 0 : (bounds.width - taken) / 2
        for (index, view) in views.enumerated() {
            view.isHidden = !visible.contains(index)
            guard !view.isHidden else { continue }
            view.frame = CGRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
            x += width + Self.gap
        }
        more.frame = CGRect(x: x, y: 0, width: DocumentNumber.size, height: bounds.height)
    }

    /// The band of the kind, the name, the dot, and on the shown one or under the pointer the cross.
    private final class TabView: UIControl {
        let cross = UIButton(type: .system)
        private let band = UIView()
        private let label = UILabel()
        private let dot = UIView()
        private let isShown: Bool

        init(_ tab: Tab, isSelected: Bool) {
            isShown = isSelected
            super.init(frame: .zero)

            backgroundColor = isSelected ? .secondarySystemFill : .clear
            layer.cornerRadius = 8
            clipsToBounds = true
            band.backgroundColor = tab.kind.color
            band.isUserInteractionEnabled = false
            label.text = tab.name
            label.font = .systemFont(ofSize: 14, weight: isSelected ? .semibold : .regular)
            label.textColor = isSelected ? .label : .secondaryLabel
            label.lineBreakMode = .byTruncatingMiddle
            dot.backgroundColor = .tintColor
            dot.layer.cornerRadius = 4
            dot.isHidden = !tab.isUnsaved
            dot.isUserInteractionEnabled = false
            cross.setImage(
                UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11)),
                for: .normal)
            cross.tintColor = .secondaryLabel
            cross.isHidden = !isSelected
            [band, label, dot, cross].forEach(addSubview)
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))

            isAccessibilityElement = true
            accessibilityLabel = tab.name
            accessibilityValue = tab.isUnsaved ? NSLocalizedString("unsaved_changes", comment: "") : nil
            accessibilityTraits = isSelected ? [.button, .selected] : .button
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: NSLocalizedString("close_document", comment: "")) { [weak self] _ in
                    self?.cross.sendActions(for: .touchUpInside)

                    return true
                }
            ]
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
            let isOver = gesture.state == .began || gesture.state == .changed
            cross.isHidden = !isShown && !isOver
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()

            band.frame = CGRect(x: 0, y: 0, width: 4, height: bounds.height)
            var end = bounds.width - 8
            if !cross.isHidden {
                cross.frame = CGRect(x: bounds.width - 32, y: 0, width: 32, height: bounds.height)
                end = cross.frame.minX
            }
            if !dot.isHidden { end -= 14 }
            label.frame = CGRect(
                x: 12, y: 0, width: max(0, min(label.intrinsicContentSize.width, end - 12)), height: bounds.height)
            // right after the name, or it seems to belong to the next tab
            dot.frame = CGRect(x: label.frame.maxX + 6, y: bounds.midY - 4, width: 8, height: 8)
        }
    }
}

/// How many documents are open, in a frame. A tap opens the list.
final class DocumentNumber: UIButton {

    static let size: CGFloat = 44

    var number = 0 {
        didSet {
            label.text = "\(number)"
            accessibilityValue = label.text
        }
    }

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)

        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textAlignment = .center
        label.textColor = .label
        label.layer.borderWidth = 1.5
        label.layer.cornerRadius = 6
        addSubview(label)
        accessibilityLabel = NSLocalizedString("open_documents", comment: "")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let width = max(24, label.intrinsicContentSize.width + 10)
        label.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - 12, width: width, height: 24)
        label.layer.borderColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
    }
}
