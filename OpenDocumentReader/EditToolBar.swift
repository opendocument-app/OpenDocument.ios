import UIKit

/// Formatting and PDF tools. Tap to apply; long-press for colors.
/// Locked tools offer Pro, while highlighting stays available. The free app marks the Pro tools
/// with a dot, during the Pro trial too.
final class EditToolBar: UIView {

    /// One button of the strip.
    enum Tool: CaseIterable {
        case bold, italic, underline, strikethrough
        case textColor, highlight, fill, fontSize, align
        case rows, columns
        case markHighlight, markUnderline, markStrikeOut, markSquiggly, markDraw

        var symbol: String {
            switch self {
            case .bold: return "bold"
            case .italic: return "italic"
            case .underline: return "underline"
            case .strikethrough: return "strikethrough"
            case .textColor: return "character"
            case .highlight, .markHighlight: return "highlighter"
            case .fill: return "paintbrush"
            case .fontSize: return "textformat.size"
            case .align: return Alignment.left.symbol
            case .rows: return "rectangle.split.1x2"
            case .columns: return "rectangle.split.2x1"
            case .markUnderline: return "underline"
            case .markStrikeOut: return "strikethrough"
            // not in the system set, so it is drawn - see ``squigglyImage``
            case .markSquiggly: return "squiggly"
            case .markDraw: return "scribble.variable"
            }
        }

        /// The glyph itself.
        var image: UIImage? {
            self == .markSquiggly ? EditToolBar.squigglyImage : UIImage(systemName: symbol)
        }

        var label: String {
            switch self {
            case .bold: return NSLocalizedString("edit_bold", comment: "")
            case .italic: return NSLocalizedString("edit_italic", comment: "")
            case .underline: return NSLocalizedString("edit_underline", comment: "")
            case .strikethrough: return NSLocalizedString("edit_strikethrough", comment: "")
            case .textColor: return NSLocalizedString("edit_text_color", comment: "")
            case .highlight: return NSLocalizedString("edit_highlight", comment: "")
            case .fill: return NSLocalizedString("edit_fill", comment: "")
            case .fontSize: return NSLocalizedString("edit_font_size", comment: "")
            case .align: return NSLocalizedString("edit_align", comment: "")
            case .rows: return NSLocalizedString("edit_rows", comment: "")
            case .columns: return NSLocalizedString("edit_columns", comment: "")
            case .markHighlight: return NSLocalizedString("mark_highlight", comment: "")
            case .markUnderline: return NSLocalizedString("mark_underline", comment: "")
            case .markStrikeOut: return NSLocalizedString("mark_strike_out", comment: "")
            case .markSquiggly: return NSLocalizedString("mark_squiggly", comment: "")
            case .markDraw: return NSLocalizedString("mark_draw", comment: "")
            }
        }

        /// The tool's own name in the page: what `odr.editing.toggle` and
        /// `odr.annotation.press` take.
        var pageName: String? {
            switch self {
            case .bold: return "bold"
            case .italic: return "italic"
            case .underline: return "underline"
            case .strikethrough: return "strikethrough"
            case .markHighlight: return "highlight"
            case .markUnderline: return "underline"
            case .markStrikeOut: return "strikeOut"
            case .markSquiggly: return "squiggly"
            case .markDraw: return "ink"
            default: return nil
            }
        }

        /// The one tool a locked strip still works, under its three names: the
        /// formatting style, the fill of a cell, and the pdf's marking tool.
        var isFree: Bool {
            self == .highlight || self == .fill || self == .markHighlight
        }

        /// Whether a tap opens the tool's choices. None of these has any state
        /// to turn off.
        var opensOnTap: Bool {
            self == .textColor || self == .fontSize || self == .align || !structures.isEmpty
        }

        /// What the tool's menu inserts or deletes; empty for a tool that
        /// changes no rows or columns.
        var structures: [Structure] {
            switch self {
            case .rows: return [.insertRowsAbove, .insertRowsBelow, .deleteRows]
            case .columns: return [.insertColumnsLeft, .insertColumnsRight, .deleteColumns]
            default: return []
            }
        }

        /// Whether the tool paints behind the text, and so offers to paint
        /// nothing.
        var offersNone: Bool {
            self == .highlight || self == .fill
        }

        /// Whether a bar under the icon shows the colour the tool applies.
        var showsColor: Bool {
            defaultColor != nil
        }

        /// The colours the tool's menu offers.
        var swatches: [Swatch] {
            switch self {
            case .textColor: return EditToolBar.textColors
            case .highlight, .fill: return EditToolBar.highlightColors
            default: return EditToolBar.markColors
            }
        }

        /// The colour the tool starts with.
        var defaultColor: String? {
            switch self {
            case .textColor: return EditToolBar.textColors[0].hex
            case .highlight, .fill: return EditToolBar.highlightColors[0].hex
            case .markHighlight: return "#ffe633"
            case .markUnderline, .markStrikeOut, .markSquiggly: return "#e53935"
            case .markDraw: return "#1e88e5"
            default: return nil
            }
        }
    }

    /// What the strip holds. A plain text file takes no formatting, so it
    /// gets no strip at all - ``layout`` is left nil.
    enum Layout {
        /// a text document or a presentation
        case text
        /// a spreadsheet, whose cells take a style
        case sheet
        /// a sheet whose cells take no style, such as a csv
        case values
        /// a pdf, which takes marks
        case pdf

        var tools: [Tool] {
            switch self {
            case .text:
                return [.bold, .italic, .underline, .strikethrough, .textColor, .highlight, .fontSize, .align]
            case .sheet:
                return [
                    .bold, .italic, .underline, .strikethrough, .textColor, .fill, .fontSize, .align, .rows, .columns,
                ]
            case .values:
                return [.rows, .columns]
            case .pdf:
                return [.markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw]
            }
        }

        /// What the alignment tool offers: a cell cannot be justified.
        var alignments: [Alignment] {
            self == .sheet ? [.left, .center, .right] : Alignment.allCases
        }
    }

    /// How the paragraphs or the cells sit, as the page names it.
    enum Alignment: String, CaseIterable {
        case left, center, right, justify

        var symbol: String {
            switch self {
            case .left: return "text.alignleft"
            case .center: return "text.aligncenter"
            case .right: return "text.alignright"
            case .justify: return "text.justify"
            }
        }

        var label: String {
            switch self {
            case .left: return NSLocalizedString("edit_align_left", comment: "")
            case .center: return NSLocalizedString("edit_align_center", comment: "")
            case .right: return NSLocalizedString("edit_align_right", comment: "")
            case .justify: return NSLocalizedString("edit_align_justify", comment: "")
            }
        }
    }

    /// A row or column edit, applied to the rows or columns the selection
    /// spans.
    enum Structure: CaseIterable {
        case insertRowsAbove, insertRowsBelow, deleteRows
        case insertColumnsLeft, insertColumnsRight, deleteColumns

        /// The call to `odr.editing` that does it.
        var script: String {
            switch self {
            case .insertRowsAbove: return "odr.editing.insertRows('above')"
            case .insertRowsBelow: return "odr.editing.insertRows('below')"
            case .deleteRows: return "odr.editing.deleteRows()"
            case .insertColumnsLeft: return "odr.editing.insertColumns('left')"
            case .insertColumnsRight: return "odr.editing.insertColumns('right')"
            case .deleteColumns: return "odr.editing.deleteColumns()"
            }
        }

        var symbol: String {
            switch self {
            case .insertRowsAbove: return "arrow.up"
            case .insertRowsBelow: return "arrow.down"
            case .insertColumnsLeft: return "arrow.left"
            case .insertColumnsRight: return "arrow.right"
            case .deleteRows, .deleteColumns: return "trash"
            }
        }

        var label: String {
            switch self {
            case .insertRowsAbove: return NSLocalizedString("edit_insert_rows_above", comment: "")
            case .insertRowsBelow: return NSLocalizedString("edit_insert_rows_below", comment: "")
            case .deleteRows: return NSLocalizedString("edit_delete_rows", comment: "")
            case .insertColumnsLeft: return NSLocalizedString("edit_insert_columns_left", comment: "")
            case .insertColumnsRight: return NSLocalizedString("edit_insert_columns_right", comment: "")
            case .deleteColumns: return NSLocalizedString("edit_delete_columns", comment: "")
            }
        }

        var isDelete: Bool {
            self == .deleteRows || self == .deleteColumns
        }
    }

    /// A pick from one of the menus.
    enum Choice {
        /// `#rrggbb`, or nil for no highlight
        case color(String?)
        /// the system picker, for a colour the menu does not list
        case customColor
        /// in points
        case size(Int)
        case align(Alignment)
        case structure(Structure)
    }

    /// A colour the menus offer.
    struct Swatch {
        let name: String
        let hex: String
    }

    // the same colours as the website and OpenDocument.droid
    static let textColors = [
        Swatch(name: "color_black", hex: "#191c1e"),
        Swatch(name: "color_red", hex: "#e53935"),
        Swatch(name: "color_blue", hex: "#1e88e5"),
        Swatch(name: "color_green", hex: "#43a047"),
    ]

    static let highlightColors = [
        Swatch(name: "color_yellow", hex: "#fff59d"),
        Swatch(name: "color_green", hex: "#c5e1a5"),
        Swatch(name: "color_pink", hex: "#f8bbd0"),
        Swatch(name: "color_blue", hex: "#b3e5fc"),
    ]

    static let markColors = [
        Swatch(name: "color_yellow", hex: "#ffe633"),
        Swatch(name: "color_red", hex: "#e53935"),
        Swatch(name: "color_blue", hex: "#1e88e5"),
        Swatch(name: "color_green", hex: "#43a047"),
    ]

    static let fontSizes = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48]

    static let height: CGFloat = 42

    /// One tool: an icon over a slot. Every tool has the slot, holding
    /// something or not, so the icons sit on one line.
    private static let toolWidth: CGFloat = 44
    private static let toolHeight: CGFloat = 36
    private static let iconSize: CGFloat = 22
    private static let slotHeight: CGFloat = 10

    /// What the colour bar keeps clear of the icon: `underline` draws a line
    /// of its own along its foot.
    private static let barGap: CGFloat = 3

    /// What a tool that only offers Pro is drawn at, against the free one
    /// beside it.
    private static let proAlpha: CGFloat = 0.45

    private static let dotSize: CGFloat = 6

    /// The tools shown; nil shows none and hides the strip.
    var layout: Layout? {
        didSet {
            rebuild()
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

    /// The Pro capsule in front of a marked strip was tapped.
    var onBadgeTap: (() -> Void)?

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var buttons: [Tool: UIButton] = [:]
    private var bars: [Tool: UIView] = [:]

    /// The caption under the size tool's icon.
    private var sizeCaption: UILabel?

    /// The size the selection is in, in points, or nil where the runs
    /// disagree.
    private var selectionSize: String?

    /// The icon of the alignment tool, which shows the selection's alignment.
    private var alignIcon: UIImageView?

    /// The alignment of the selection, or nil where the paragraphs or the
    /// cells disagree.
    private var selectionAlignment: Alignment?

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
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        // as wide as the screen where the tools leave room, so the spacers at
        // its ends centre them; where they do not, it scrolls
        let fills = stack.widthAnchor.constraint(
            greaterThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor, constant: -16)
        fills.priority = .required

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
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
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        buttons = [:]
        bars = [:]
        sizeCaption = nil
        selectionSize = nil
        alignIcon = nil
        selectionAlignment = nil

        guard let layout else {
            isHidden = true

            return
        }

        isHidden = false

        let leading = makeEdgeSpacer()
        stack.addArrangedSubview(leading)

        if isMarked {
            stack.addArrangedSubview(makeBadge())
        }

        for tool in layout.tools {
            let button = makeButton(for: tool)
            buttons[tool] = button
            stack.addArrangedSubview(button)
        }

        let trailing = makeEdgeSpacer()
        stack.addArrangedSubview(trailing)
        trailing.widthAnchor.constraint(equalTo: leading.widthAnchor).isActive = true

        scrollView.contentOffset = .zero
    }

    /// Says the dotted tools beside it are Pro's, and during the trial counts its days.
    private func makeBadge() -> UIView {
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

    /// The mark on a Pro tool, in the capsule's colour. It never changes meaning: dimmed says
    /// locked.
    private func addDot(to button: UIButton) {
        let dot = UIView()
        dot.isUserInteractionEnabled = false
        dot.backgroundColor = tintColor
        dot.layer.cornerRadius = Self.dotSize / 2
        dot.accessibilityIdentifier = "edit-tool-pro-dot"
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: Self.dotSize),
            dot.heightAnchor.constraint(equalToConstant: Self.dotSize),
            dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
            dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -6),
        ])
    }

    /// The icon, and under it the slot: the colour the tool applies, or what
    /// it reads on the selection.
    private func makeButton(for tool: Tool) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero

        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = tool.label
        button.accessibilityIdentifier = "edit-tool-\(tool.symbol)"

        let icon = UIImageView(image: tool.image)
        icon.contentMode = .scaleAspectFit
        icon.tintColor = button.tintColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(icon)

        let slot = UILayoutGuide()
        button.addLayoutGuide(slot)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.toolWidth),
            button.heightAnchor.constraint(equalToConstant: Self.toolHeight),

            icon.widthAnchor.constraint(equalToConstant: Self.iconSize),
            icon.heightAnchor.constraint(equalToConstant: Self.iconSize),
            icon.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            icon.topAnchor.constraint(
                equalTo: button.topAnchor, constant: (Self.toolHeight - Self.iconSize - Self.slotHeight) / 2),

            slot.topAnchor.constraint(equalTo: icon.bottomAnchor),
            slot.heightAnchor.constraint(equalToConstant: Self.slotHeight),
            slot.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            slot.trailingAnchor.constraint(equalTo: button.trailingAnchor),
        ])

        // filled while pressed, which is what says the tool is on
        button.configurationUpdateHandler = { [weak icon] button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? button.tintColor : .clear
            button.configuration = configuration

            icon?.tintColor = button.isSelected ? .white : button.tintColor
        }

        if tool.showsColor {
            addBar(to: button, in: slot, for: tool)
        } else if tool == .fontSize {
            addCaption(to: button, in: slot)
        } else if tool == .align {
            alignIcon = icon
        }

        // the dot says the tool is Pro's, and has to be spoken too
        if isMarked, !tool.isFree {
            addDot(to: button)
            button.accessibilityLabel = String(
                format: NSLocalizedString("tool_pro_description", value: "%@, Pro", comment: ""), tool.label)
        }

        // a tool that only offers Pro is dimmed, so the free one is the one
        // that stands out
        button.alpha = isPro(tool) ? Self.proAlpha : 1

        addActions(to: button, for: tool)

        return button
    }

    /// A tap does the tool's one job; a long press opens the colours it
    /// applies. A dimmed tool only offers Pro.
    private func addActions(to button: UIButton, for tool: Tool) {
        guard !isPro(tool) else {
            button.addAction(
                UIAction { [weak self] _ in
                    self?.onTap?(tool)
                }, for: .touchUpInside)

            return
        }

        if tool.opensOnTap {
            button.menu = makeMenu(for: tool)
            button.showsMenuAsPrimaryAction = true

            return
        }

        button.addAction(
            UIAction { [weak self] _ in
                self?.onTap?(tool)
            }, for: .touchUpInside)

        // a toggle applies no colour, so its long press opens nothing
        guard tool.showsColor else { return }

        button.menu = makeMenu(for: tool)
        // VoiceOver has no long press, so the colours are offered as actions
        button.accessibilityCustomActions = colorActions(for: tool)
    }

    /// What the long press opens, as one action per colour.
    private func colorActions(for tool: Tool) -> [UIAccessibilityCustomAction] {
        let of = String(format: NSLocalizedString("edit_color_of", comment: ""), tool.label)

        var actions = tool.swatches.map { swatch in
            UIAccessibilityCustomAction(name: "\(of) \(NSLocalizedString(swatch.name, comment: ""))") {
                [weak self] _ in
                self?.onChoice?(tool, .color(swatch.hex))

                return true
            }
        }

        if tool.offersNone {
            actions.append(
                UIAccessibilityCustomAction(name: NSLocalizedString("color_none", comment: "")) { [weak self] _ in
                    self?.onChoice?(tool, .color(nil))

                    return true
                })
        }

        actions.append(
            UIAccessibilityCustomAction(name: NSLocalizedString("color_custom", comment: "")) { [weak self] _ in
                self?.onChoice?(tool, .customColor)

                return true
            })

        return actions
    }

    /// The colour the next tap applies, shown in the slot.
    private func addBar(to button: UIButton, in slot: UILayoutGuide, for tool: Tool) {
        let bar = UIView()
        bar.isUserInteractionEnabled = false
        bar.layer.cornerRadius = 1
        bar.layer.borderWidth = 0.5
        bar.layer.borderColor = UIColor.separator.cgColor
        bar.backgroundColor = UIColor(hex: tool.defaultColor ?? "#000000")
        bar.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(bar)

        NSLayoutConstraint.activate([
            bar.widthAnchor.constraint(equalToConstant: 20),
            bar.heightAnchor.constraint(equalToConstant: 4),
            bar.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            bar.topAnchor.constraint(equalTo: slot.topAnchor, constant: Self.barGap),
        ])

        bars[tool] = bar
    }

    /// What the tool reads on the selection, in the slot under its icon.
    private func addCaption(to button: UIButton, in slot: UILayoutGuide) {
        let caption = UILabel()
        caption.isUserInteractionEnabled = false
        caption.font = .systemFont(ofSize: 10)
        caption.textColor = .secondaryLabel
        caption.textAlignment = .center
        caption.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(caption)

        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            caption.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            caption.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
        ])

        sizeCaption = caption
    }

    private func makeMenu(for tool: Tool) -> UIMenu {
        switch tool {
        case .fontSize: return sizeMenu()
        case .align: return alignMenu()
        case .rows, .columns: return structureMenu(for: tool)
        default: return colorMenu(for: tool, swatches: tool.swatches, offersNone: tool.offersNone)
        }
    }

    /// The alignments the layout takes, with the one the selection has marked.
    private func alignMenu() -> UIMenu {
        UIMenu(
            title: Tool.align.label,
            children: (layout?.alignments ?? []).map { alignment in
                let action = UIAction(title: alignment.label, image: UIImage(systemName: alignment.symbol)) {
                    [weak self] _ in
                    self?.onChoice?(.align, .align(alignment))
                }
                action.state = alignment == selectionAlignment ? .on : .off

                return action
            })
    }

    /// Insert before, insert after, and delete what the selection spans.
    private func structureMenu(for tool: Tool) -> UIMenu {
        UIMenu(
            title: tool.label,
            children: tool.structures.map { structure in
                UIAction(
                    title: structure.label, image: UIImage(systemName: structure.symbol),
                    attributes: structure.isDelete ? .destructive : []
                ) { [weak self] _ in
                    self?.onChoice?(tool, .structure(structure))
                }
            })
    }

    /// The fourteen sizes, with the one the text is in marked.
    private func sizeMenu() -> UIMenu {
        UIMenu(
            title: Tool.fontSize.label,
            children: Self.fontSizes.map { size in
                let action = UIAction(title: "\(size)") { [weak self] _ in
                    self?.onChoice?(.fontSize, .size(size))
                }
                action.state = "\(size)" == selectionSize ? .on : .off

                return action
            })
    }

    private func colorMenu(for tool: Tool, swatches: [Swatch], offersNone: Bool) -> UIMenu {
        var children: [UIMenuElement] = swatches.map { swatch in
            UIAction(
                title: NSLocalizedString(swatch.name, comment: ""),
                image: Self.swatchImage(UIColor(hex: swatch.hex))
            ) { [weak self] _ in
                self?.onChoice?(tool, .color(swatch.hex))
            }
        }

        if offersNone {
            children.append(
                UIAction(
                    title: NSLocalizedString("color_none", comment: ""), image: UIImage(systemName: "circle.slash")
                ) { [weak self] _ in
                    self?.onChoice?(tool, .color(nil))
                })
        }

        children.append(
            UIAction(title: NSLocalizedString("color_custom", comment: ""), image: UIImage(systemName: "paintpalette"))
            { [weak self] _ in
                self?.onChoice?(tool, .customColor)
            })

        return UIMenu(title: tool.label, children: children)
    }

    /// Custom wavy-underline icon; SF Symbols has no equivalent.
    private static let squigglyImage: UIImage = {
        let size = CGSize(width: iconSize, height: iconSize)

        let font = UIFont.systemFont(ofSize: 16)
        let letter = NSAttributedString(
            string: "U", attributes: [.font: font, .foregroundColor: UIColor.black])
        let measured = letter.size()

        let humps = 4
        let width: CGFloat = 16
        let step = width / CGFloat(humps)
        let baseline: CGFloat = 19.5
        // a quadratic curve reaches half of what its control point offers
        let reach: CGFloat = 3.5

        let wave = UIBezierPath()
        wave.move(to: CGPoint(x: 3, y: baseline))
        for hump in 0..<humps {
            let start = 3 + step * CGFloat(hump)
            wave.addQuadCurve(
                to: CGPoint(x: start + step, y: baseline),
                controlPoint: CGPoint(x: start + step / 2, y: baseline + (hump.isMultiple(of: 2) ? -reach : reach)))
        }
        wave.lineWidth = 1.7
        wave.lineCapStyle = .round

        return UIGraphicsImageRenderer(size: size).image { _ in
            // draw takes the top of the line box; the baseline is an ascent
            // below it, and sits clear of the wave
            letter.draw(
                at: CGPoint(x: (iconSize - measured.width) / 2, y: 15.5 - measured.height - font.descender))

            UIColor.black.setStroke()
            wave.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }()

    /// A filled circle, so the menu shows the colour it names.
    private static func swatchImage(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 20, height: 20)

        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// Whether `tool` is drawn as on: a style the selection shows, or the
    /// armed marker on a pdf. A dimmed tool never is.
    func setPressed(_ tool: Tool, _ pressed: Bool) {
        buttons[tool]?.isSelected = pressed && !isPro(tool)
    }

    /// Paints the bar under `tool` in the colour it now applies.
    func setColor(_ tool: Tool, _ color: UIColor) {
        bars[tool]?.backgroundColor = color
    }

    /// Captions the size tool with "12 pt", or nothing where the runs disagree.
    func setFontSize(_ points: String?) {
        selectionSize = points

        sizeCaption?.text = points.map {
            String(format: NSLocalizedString("edit_font_size_points", comment: ""), $0)
        }

        // the mark moves with the selection, and a menu is built once
        if let button = buttons[.fontSize], !isPro(.fontSize) {
            button.menu = sizeMenu()
        }
    }

    /// Shows the selection's alignment on the tool, or the left one where the
    /// paragraphs or the cells disagree.
    func setAlignment(_ alignment: Alignment?) {
        selectionAlignment = alignment

        alignIcon?.image = UIImage(systemName: (alignment ?? .left).symbol)

        // the mark moves with the selection, and a menu is built once
        if let button = buttons[.align], !isPro(.align) {
            button.menu = alignMenu()
        }
    }

    /// For the tests: the alignment the tool shows as the selection's.
    var alignment: Alignment? {
        selectionAlignment
    }

    /// For the tests: the colour the bar under `tool` shows.
    func color(of tool: Tool) -> UIColor? {
        bars[tool]?.backgroundColor
    }

    /// For the tests: what the size tool says.
    var fontSizeTitle: String? {
        sizeCaption?.text
    }

    /// For the tests: whether the row carries the Pro badge.
    var showsProBadge: Bool {
        stack.arrangedSubviews.contains { $0.accessibilityIdentifier == "edit-tool-pro" }
    }

    /// For the tests: what the Pro capsule says, if the row carries it.
    var proBadgeText: String? {
        (stack.arrangedSubviews.first { $0.accessibilityIdentifier == "edit-tool-pro" } as? UILabel)?.text
    }

    /// For the tests: whether `tool` carries the Pro dot.
    func hasProDot(_ tool: Tool) -> Bool {
        buttons[tool]?.subviews.contains { $0.accessibilityIdentifier == "edit-tool-pro-dot" } ?? false
    }

    /// For the tests: whether the row shows `tool`.
    func shows(_ tool: Tool) -> Bool {
        buttons[tool] != nil
    }

    /// For the tests: what a long press on `tool` opens, if anything.
    func menu(of tool: Tool) -> UIMenu? {
        buttons[tool]?.menu
    }

    /// For the tests: whether `tool` is dimmed, which says it is Pro's.
    func isDimmed(_ tool: Tool) -> Bool {
        (buttons[tool]?.alpha ?? 1) < 1
    }

    func isPressed(_ tool: Tool) -> Bool {
        buttons[tool]?.isSelected ?? false
    }
}

extension UIColor {

    /// From `#rrggbb`.
    convenience init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&value)

        self.init(
            red: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1)
    }

    /// As `#rrggbb`, which is what the page takes.
    var hexString: String {
        let rgb = deviceRGB.map { Int(($0 * 255).rounded()) }

        return String(format: "#%02x%02x%02x", rgb[0], rgb[1], rgb[2])
    }

    /// As the `[r, g, b]` in 0...1 that the pdf markers take. A wide-gamut
    /// colour from the picker is clamped into sRGB.
    var deviceRGB: [Double] {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: nil)

        return [red, green, blue].map { Double(min(max($0, 0), 1)) }
    }
}

extension UIFont {

    fileprivate func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
