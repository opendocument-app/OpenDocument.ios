import UIKit

/// Formatting and PDF tools, in one order on every platform: the two colours, bold, italic and
/// underline, then the groups. A group without room folds behind one button, the least used
/// first; a tap swaps the strip for its tools, and ‹ swaps back. Undo and redo stay at the end
/// of a wide strip. Tap to apply; long-press a colour tool for the palette.
/// Locked tools offer Pro, while highlighting stays available. The free app marks the Pro tools
/// with a dot, during the Pro trial too.
final class EditToolBar: UIView {

    /// Below this width the window is a phone's: every group folds, and undo and redo stay in the
    /// top bar.
    static let wideWidth: CGFloat = 600

    /// The tools that stay on until they are pressed again.
    private static let armable: Set<Tool> = [
        .draw, .erase, .markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw, .markErase,
    ]

    static let height: CGFloat = 42

    private static let spacing: CGFloat = 4

    /// The tools shown; nil shows none and hides the strip.
    var layout: Layout? {
        didSet {
            group = nil
            isInTable = false
            rebuild()
        }
    }

    /// What the page takes; a tool it refuses is not in the strip. Nil offers all.
    var abilities: Abilities? {
        didSet {
            if abilities != oldValue { rebuild() }
        }
    }

    /// Whether the caret is in a table of a text, which brings the table's tools.
    var isInTable = false {
        didSet {
            if isInTable != oldValue { rebuild() }
        }
    }

    /// Whether the tools do their work. Without it every tool but the free
    /// one is dimmed and its tap goes to `onTap`, which offers Pro.
    var advancedEditing = true {
        didSet {
            rebuild()
        }
    }

    /// The Pro trial's days left, while the Pro tools work but are still marked; nil otherwise.
    var trialDays: Int? {
        didSet {
            if trialDays != oldValue {
                rebuild()
            }
        }
    }

    var onTap: ((Tool) -> Void)?
    var onChoice: ((Tool, Choice) -> Void)?

    /// A long press on a tool with more to it: a colour tool's palette, or another signature.
    var onPalette: ((Tool, UIView) -> Void)?

    /// Undo and redo, from the end of a wide strip.
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    /// The Pro capsule in front of a marked strip was tapped.
    var onBadgeTap: (() -> Void)?

    /// The group whose tools the strip shows; nil for the quick tools.
    private(set) var group: Group?

    /// The groups behind their button, in the order they fold.
    private(set) var folded: [Group] = []

    /// Whether undo and redo stand at the end of the strip.
    private(set) var isWide = false

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let history = UIStackView()
    private(set) lazy var undoButton = makeHistoryButton("arrow.uturn.backward", "edit_undo") { [weak self] in
        self?.onUndo?()
    }
    private(set) lazy var redoButton = makeHistoryButton("arrow.uturn.forward", "edit_redo") { [weak self] in
        self?.onRedo?()
    }
    private var scrollEnd: NSLayoutConstraint?
    /// The Pro capsule, while the strip is marked.
    private(set) weak var badge: UILabel?
    private(set) var buttons: [EditToolRow.Item: EditToolButton] = [:]
    private var colors: [Tool: UIColor] = [:]

    /// The size the selection is in, in points, or nil where the runs
    /// disagree.
    private(set) var selectionSize: String?

    /// The alignment of the selection, or nil where the paragraphs or the
    /// cells disagree.
    private(set) var selectionAlignment: Alignment?

    /// The font of the selection, or nil where the runs disagree.
    private(set) var font: String?

    /// The list level of the selection, from 0; nil outside a list.
    private(set) var listLevel: Int?

    /// How the selected items are marked; nil outside a list.
    private(set) var listStyle: ListStyle?

    /// Whether the selected item starts its numbers itself; nil where it cannot.
    private(set) var restartsNumbering: Bool?

    /// What the selection shows on, so a rebuilt strip shows it too.
    private var pressed: Set<Tool> = []

    override init(frame: CGRect) {
        super.init(frame: frame)

        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)

        configure()
    }

    private func configure() {
        backgroundColor = .secondarySystemBackground

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .horizontal
        stack.spacing = Self.spacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        history.axis = .horizontal
        history.spacing = Self.spacing
        history.alignment = .center
        history.translatesAutoresizingMaskIntoConstraints = false
        history.addArrangedSubview(undoButton)
        history.addArrangedSubview(redoButton)
        history.isHidden = true
        addSubview(history)
        scrollEnd = scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        scrollEnd?.isActive = true

        // as wide as the screen where the tools leave room, so the spacers at
        // its ends centre them; where they do not, it scrolls
        let fills = stack.widthAnchor.constraint(
            greaterThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor, constant: -16)
        fills.priority = .required

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            history.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            history.centerYAnchor.constraint(equalTo: centerYAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: Self.height),

            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            fills,
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        // a rotation or a split view changes what has room
        if layout != nil, takesWideShape != isWide || foldedNow != folded {
            rebuild()
        }

        // a sheet's seven tools and the Pro capsule fit a phone without the gaps between them
        let gaps = CGFloat(max(stack.arrangedSubviews.filter { !$0.isHidden }.count - 1, 0))
        let natural = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let spaced = natural + gaps * (Self.spacing - stack.spacing)
        let spacing = spaced <= room ? Self.spacing : 0
        if stack.spacing != spacing {
            stack.spacing = spacing
        }
    }

    private var takesWideShape: Bool { bounds.width >= Self.wideWidth }

    /// What the tools have, beside undo and redo.
    private var room: CGFloat {
        bounds.width - 16 - (takesWideShape ? 2 * (EditToolButton.size.width + Self.spacing) + 8 : 0)
    }

    /// What the strip holds now; nil without a layout.
    var row: EditToolRow? {
        layout.map {
            EditToolRow(
                layout: $0, abilities: abilities, advancedEditing: advancedEditing, isInTable: isInTable,
                compact: !takesWideShape)
        }
    }

    private var foldedNow: [Group] {
        // the Pro capsule takes its part
        row?.folded(toFit: room - (isMarked ? 100 : 0), spacing: Self.spacing) ?? []
    }

    /// One end of the row: two of equal width, which centres what is between.
    private func makeEdgeSpacer() -> UIView {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)

        return spacer
    }

    /// Whether `tool` only offers Pro in this build, rather than doing its
    /// work.
    private func isPro(_ tool: Tool) -> Bool {
        !advancedEditing && !tool.isFree
    }

    /// Whether the Pro tools carry the dot and the capsule leads: locked, or in the trial.
    private var isMarked: Bool {
        !advancedEditing || trialDays != nil
    }

    private func rebuild() {
        let shown = group
        let offset = scrollView.contentOffset
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        buttons = [:]

        guard let row else {
            folded = []
            isWide = false
            isHidden = true

            return
        }

        isHidden = false
        isWide = takesWideShape
        folded = foldedNow
        // a group the row now opens out, or no longer has
        if let group, !folded.contains(group) {
            self.group = nil
        }
        history.isHidden = !isWide
        scrollEnd?.constant = isWide ? -(2 * (EditToolButton.size.width + Self.spacing) + 8) : 0

        let leading = makeEdgeSpacer()
        stack.addArrangedSubview(leading)

        if isMarked {
            let badge = makeBadge()
            self.badge = badge
            stack.addArrangedSubview(badge)
        }

        let open = row.sections.first { $0.group != nil && $0.group == group }
        for item in open.map({ [.back] + $0.items }) ?? row.items(folding: folded) {
            if item == .divider {
                stack.addArrangedSubview(makeDivider())
                continue
            }

            let button = makeButton(for: item)
            buttons[item] = button
            stack.addArrangedSubview(button)
        }

        let trailing = makeEdgeSpacer()
        stack.addArrangedSubview(trailing)
        trailing.widthAnchor.constraint(equalTo: leading.widthAnchor).isActive = true

        showSelection()
        scrollView.contentOffset = group == shown ? offset : .zero
        // the gaps follow the new row
        setNeedsLayout()
    }

    private func makeHistoryButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17))
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = NSLocalizedString(label, comment: "")
        button.accessibilityIdentifier = label
        button.isEnabled = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: EditToolButton.size.width),
            button.heightAnchor.constraint(equalToConstant: EditToolButton.size.height),
        ])

        return button
    }

    /// What the page can take back, and bring back.
    func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
    }

    /// Swaps the strip for `group`'s tools, or back to the quick tools for nil.
    func open(_ group: Group?) {
        self.group = group
        rebuild()
        UIAccessibility.post(
            notification: .layoutChanged, argument: stack.arrangedSubviews.first { $0 is UIButton })
    }

    /// Says the dotted tools beside it are Pro's, and during the trial counts its days.
    private func makeBadge() -> UILabel {
        let label = UILabel()
        label.text = trialDays.map(Trial.badge(days:)) ?? NSLocalizedString("tool_pro_badge", comment: "")
        label.font = UIFont.preferredFont(forTextStyle: .caption1).withWeight(.semibold)
        label.textColor = .white
        label.backgroundColor = tintColor
        label.textAlignment = .center
        label.layer.cornerRadius = 14
        label.clipsToBounds = true
        label.accessibilityIdentifier = "edit-tool-pro"
        if let trialDays {
            label.accessibilityLabel = Trial.counter(days: trialDays)
        }

        // like the dimmed tools, it leads to the purchase sheet
        label.isUserInteractionEnabled = true
        label.accessibilityTraits = .button
        label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(badgeTapped)))

        NSLayoutConstraint.activate([
            label.heightAnchor.constraint(equalToConstant: 28),
            // the count takes room around it, as "Pro" has in its capsule
            label.widthAnchor.constraint(
                greaterThanOrEqualToConstant: trialDays == nil ? 40 : label.intrinsicContentSize.width + 20),
        ])

        return label
    }

    @objc private func badgeTapped() {
        onBadgeTap?()
    }

    private func makeDivider() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 24),
        ])

        return line
    }

    private func makeButton(for item: EditToolRow.Item) -> EditToolButton {
        // a locked group still opens: it shows what Pro holds
        let button = EditToolButton(
            item: item, isMarked: isMarked && item.tool?.isFree == false, isLocked: item.tool.map(isPro) ?? false)
        button.color = item.tool.map(color(of:))
        addActions(to: button)

        return button
    }

    /// A tap does the item's one job; a long press on a colour tool opens the palette. A dimmed
    /// tool only offers Pro.
    private func addActions(to button: EditToolButton) {
        let item = button.item
        if let tool = item.tool, isPro(tool) {
            button.addAction(UIAction { [weak self] _ in self?.onTap?(tool) }, for: .touchUpInside)

            return
        }

        let action: () -> Void
        switch item {
        case .tool(.fontSize):
            button.menu = sizeMenu()
            button.showsMenuAsPrimaryAction = true

            return
        case .tool(.font):
            button.menu = fontMenu()
            button.showsMenuAsPrimaryAction = true

            return
        case .tool(.listStyle):
            button.menu = listStyleMenu([ListStyle.numbers, ListStyle.bullets])
            button.showsMenuAsPrimaryAction = true

            return
        case .tool(let tool):
            action = { [weak self] in self?.onTap?(tool) }
        case .align(let alignment):
            action = { [weak self] in self?.onChoice?(.align, .align(alignment)) }
        case .structure(let structure):
            action = { [weak self] in self?.onChoice?(structure.tool, .structure(structure)) }
        case .slide(let edit):
            action = { [weak self] in self?.onChoice?(.slides, .slide(edit)) }
        case .table(let edit):
            action = { [weak self] in self?.onChoice?(.table, .table(edit)) }
        case .group(let group):
            action = { [weak self] in self?.open(group) }
        case .back:
            action = { [weak self] in self?.open(nil) }
        case .smaller:
            action = { [weak self] in self?.step(up: false) }
        case .larger:
            action = { [weak self] in self?.step(up: true) }
        case .divider:
            return
        }
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)

        // a phone's way to the numbering style and the restart
        if item == .tool(.numbering), !isWide {
            button.menu = listStyleMenu([ListStyle.numbers], restarts: true)
        }

        guard case .tool(let tool) = item, tool.showsColor || tool == .sign else { return }

        button.addGestureRecognizer(
            UILongPressGestureRecognizer(target: self, action: #selector(toolHeld(_:))))

        // VoiceOver has no long press, so what it opens is offered as an action
        button.accessibilityCustomActions = [
            UIAccessibilityCustomAction(
                name: NSLocalizedString(tool == .sign ? "sign_new" : "color_palette", comment: "")
            ) {
                [weak self, weak button] _ in
                guard let button else { return false }
                self?.onPalette?(tool, button)

                return true
            }
        ]
    }

    @objc private func toolHeld(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let button = press.view as? EditToolButton, case .tool(let tool) = button.item
        else { return }

        onPalette?(tool, button)
    }

    /// Opens the palette of `tool`, as a long press on it does.
    func openPalette(_ tool: Tool) {
        guard let button = buttons[.tool(tool)] else { return }

        onPalette?(tool, button)
    }

    /// Puts what the selection shows on the buttons the strip has now.
    private func showSelection() {
        for (item, button) in buttons {
            switch item {
            case .tool(let tool): button.isSelected = pressed.contains(tool) && !isPro(tool)
            case .align(let alignment): button.isSelected = alignment == selectionAlignment && !isPro(.align)
            default: break
            }
        }
        showArmedGroups()

        // a dimmed tool stays enabled: its tap offers Pro. Markdown indents items of a list only
        let movesParagraphs = abilities?.formats.contains("indent") ?? (layout != .markdown)
        buttons[.tool(.outdent)]?.isEnabled = isPro(.outdent) || movesParagraphs || (listLevel ?? 0) > 0
        buttons[.tool(.indent)]?.isEnabled = isPro(.indent) || movesParagraphs || listLevel != nil

        buttons[.tool(.restart)]?.isEnabled = isPro(.restart) || restartsNumbering != nil
        buttons[.tool(.restart)]?.isSelected = restartsNumbering == true && !isPro(.restart)
        buttons[.tool(.font)]?.letters = font ?? Tool.font.label
        buttons[.tool(.font)]?.accessibilityValue = font
        buttons[.tool(.listStyle)]?.letters = listStyle?.title ?? ListStyle.numbers[0].title
        buttons[.tool(.listStyle)]?.isEnabled = isPro(.listStyle) || listLevel != nil
        buttons[.tool(.listStyle)]?.accessibilityValue = listStyle?.title
        if !isPro(.font) {
            buttons[.tool(.font)]?.menu = fontMenu()
        }
        if !isPro(.listStyle) {
            buttons[.tool(.listStyle)]?.menu = listStyleMenu([ListStyle.numbers, ListStyle.bullets])
            if !isWide {
                buttons[.tool(.numbering)]?.menu = listStyleMenu([ListStyle.numbers], restarts: true)
            }
        }

        // the size shows under the size button, which is a plain number where it opens the list
        if let button = buttons[.tool(.fontSize)] {
            button.caption = selectionSize
            // read out with its unit
            button.accessibilityValue = selectionSize.map(Self.points)
            if !isPro(.fontSize) {
                button.menu = sizeMenu()
            }
        }
    }

    /// A closed group is drawn as on while it holds the armed pen, eraser or marker.
    private func showArmedGroups() {
        guard let row else { return }

        let armed = pressed.filter { Self.armable.contains($0) && !isPro($0) }
        for section in row.sections {
            guard let group = section.group else { continue }

            buttons[.group(group)]?.isSelected = section.items.contains { item in
                if case .tool(let tool) = item { return armed.contains(tool) }

                return false
            }
        }
    }

    /// Whether `tool` is drawn as on: a style the selection shows, or the
    /// armed marker on a pdf. A dimmed tool never is.
    func setPressed(_ tool: Tool, _ isOn: Bool) {
        if isOn {
            pressed.insert(tool)
        } else {
            pressed.remove(tool)
        }
        buttons[.tool(tool)]?.isSelected = isOn && !isPro(tool)
        if Self.armable.contains(tool) {
            showArmedGroups()
        }
    }

    /// Paints the bar under `tool` in the colour a tap now applies.
    func setColor(_ tool: Tool, _ color: UIColor) {
        colors[tool] = color
        buttons[.tool(tool)]?.color = color
    }

    /// Captions the size tool with "12 pt", or nothing where the runs disagree.
    func setFontSize(_ points: String?) {
        selectionSize = points
        showSelection()
    }

    /// Marks the selection's alignment, or none where the paragraphs or the cells disagree.
    func setAlignment(_ alignment: Alignment?) {
        selectionAlignment = alignment
        showSelection()
    }

    /// The level a tap on indent or outdent starts from; nil outside a list.
    func setListLevel(_ level: Int?) {
        listLevel = level
        showSelection()
    }

    func setFont(_ name: String?) {
        // WebKit's own name for its default, where the document names no font
        font = name?.hasPrefix("-webkit-") == true ? nil : name
        showSelection()
    }

    /// How the selected items are marked, and whether they count from their own start; nil for
    /// what the selection does not have.
    func setList(style: ListStyle?, restarts: Bool?) {
        listStyle = style
        restartsNumbering = restarts
        showSelection()
    }

    /// The colour a tap on `tool` applies, which its bar shows.
    func color(of tool: Tool) -> UIColor {
        colors[tool] ?? UIColor(hex: tool.defaultColor ?? "#000000")
    }

    /// Whether `tool` has a colour that was picked, not the one it starts with.
    func hasPickedColor(of tool: Tool) -> Bool {
        colors[tool] != nil
    }

    /// Where a slide edit's own sheet points: its button, else the strip.
    func anchor(of edit: SlideEdit) -> UIView {
        buttons[.slide(edit)] ?? self
    }

    func isPressed(_ tool: Tool) -> Bool {
        buttons[.tool(tool)]?.isSelected ?? false
    }
}
