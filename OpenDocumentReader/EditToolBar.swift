import UIKit

/// Formatting and PDF tools, in one order on every platform: the two colours, bold, italic and
/// underline, then the rest. A phone puts the rest behind Aa, and a sheet's rows and columns
/// behind Table; a group swaps the strip for its tools, and ‹ swaps back. A strip wide enough
/// opens the groups out in one row, all but the least used. Tap to apply; long-press a colour
/// tool for the palette.
/// Locked tools offer Pro, while highlighting stays available. The free app marks the Pro tools
/// with a dot, during the Pro trial too.
final class EditToolBar: UIView {

    /// One tool of the strip.
    enum Tool: CaseIterable {
        case bold, italic, underline, strikethrough
        case textColor, highlight, fill, fontSize, align
        case raised, lowered
        case bullets, numbering, outdent, indent
        case picture, comment, table
        case rows, columns
        case slides
        case markHighlight, markUnderline, markStrikeOut, markSquiggly, markDraw
        case sign, pages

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
            case .raised: return "textformat.superscript"
            case .lowered: return "textformat.subscript"
            case .bullets: return "list.bullet"
            case .numbering: return "list.number"
            case .outdent: return "decrease.indent"
            case .indent: return "increase.indent"
            case .picture: return "photo"
            case .comment: return "text.bubble"
            case .table: return "tablecells.badge.ellipsis"
            case .rows: return "rectangle.split.1x2"
            case .columns: return "rectangle.split.2x1"
            case .slides: return "rectangle.stack"
            case .markUnderline: return "underline"
            case .markStrikeOut: return "strikethrough"
            // not in the system set, so it is drawn - see ``squigglyImage``
            case .markSquiggly: return "squiggly"
            case .markDraw: return "scribble.variable"
            case .sign: return "signature"
            case .pages: return "doc.on.doc"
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
            case .raised: return NSLocalizedString("edit_superscript", comment: "")
            case .lowered: return NSLocalizedString("edit_subscript", comment: "")
            case .bullets: return NSLocalizedString("edit_bullets", comment: "")
            case .numbering: return NSLocalizedString("edit_numbering", comment: "")
            case .outdent: return NSLocalizedString("edit_outdent", comment: "")
            case .indent: return NSLocalizedString("edit_indent", comment: "")
            case .picture: return NSLocalizedString("edit_insert_picture", comment: "")
            case .comment: return NSLocalizedString("edit_insert_comment", comment: "")
            case .table: return NSLocalizedString("tool_group_table", comment: "")
            case .rows: return NSLocalizedString("edit_rows", comment: "")
            case .columns: return NSLocalizedString("edit_columns", comment: "")
            case .slides: return NSLocalizedString("tool_group_slides", comment: "")
            case .markHighlight: return NSLocalizedString("mark_highlight", comment: "")
            case .markUnderline: return NSLocalizedString("mark_underline", comment: "")
            case .markStrikeOut: return NSLocalizedString("mark_strike_out", comment: "")
            case .markSquiggly: return NSLocalizedString("mark_squiggly", comment: "")
            case .markDraw: return NSLocalizedString("mark_draw", comment: "")
            case .sign: return NSLocalizedString("mark_sign", comment: "")
            case .pages: return NSLocalizedString("tool_group_pages", comment: "")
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
            case .raised: return "superscript"
            case .lowered: return "subscript"
            case .bullets: return "unorderedList"
            case .numbering: return "orderedList"
            case .markHighlight: return "highlight"
            case .markUnderline: return "underline"
            case .markStrikeOut: return "strikeOut"
            case .markSquiggly: return "squiggly"
            case .markDraw: return "ink"
            case .sign: return "stamp"
            default: return nil
            }
        }

        /// The one tool a locked strip still works, under its three names: the
        /// formatting style, the fill of a cell, and the pdf's marking tool.
        var isFree: Bool {
            self == .highlight || self == .fill || self == .markHighlight
        }

        /// What the tool's buttons insert or delete; empty for a tool that
        /// changes no rows or columns.
        var structures: [Structure] {
            switch self {
            case .rows: return [.insertRowsAbove, .insertRowsBelow, .deleteRows]
            case .columns: return [.insertColumnsLeft, .insertColumnsRight, .deleteColumns]
            default: return []
            }
        }

        /// What painting nothing is called, for a tool that paints behind the text.
        var noneLabel: String? {
            switch self {
            case .highlight: return NSLocalizedString("color_none", comment: "")
            case .fill: return NSLocalizedString("color_no_fill", comment: "")
            default: return nil
            }
        }

        /// Whether a bar under the icon shows the colour a tap applies, and a
        /// long press opens the palette.
        var showsColor: Bool {
            defaultColor != nil
        }

        /// The colour the tool starts with.
        var defaultColor: String? {
            switch self {
            case .textColor: return "#191c1e"
            case .highlight, .fill: return "#fff59d"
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
        /// a text document
        case text
        /// a presentation, whose slides are added, deleted and moved too
        case presentation
        /// a text that keeps only bold, italic, strikethrough and lists, as markdown does
        case markdown
        /// a spreadsheet, whose cells take a style
        case sheet
        /// a sheet whose cells take no style, such as a csv
        case values
        /// a pdf, which takes marks
        case pdf

        /// Every tool the layout offers, in the strip's order.
        var tools: [Tool] {
            switch self {
            case .text:
                return Layout.styles + Layout.lists + [.picture, .comment, .table, .rows, .columns]
            case .presentation:
                return Layout.styles + Layout.lists + [.slides, .picture]
            case .markdown:
                return [.bold, .italic, .strikethrough] + Layout.lists
            case .sheet:
                return [
                    .fill, .textColor, .bold, .italic, .underline, .strikethrough, .fontSize, .align, .rows,
                    .columns,
                ]
            case .values:
                return [.rows, .columns]
            case .pdf:
                return Layout.marks + [.sign, .pages]
            }
        }

        private static let styles: [Tool] = [
            .highlight, .textColor, .bold, .italic, .underline, .strikethrough, .fontSize, .align, .raised,
            .lowered,
        ]
        static let lists: [Tool] = [.bullets, .numbering, .outdent, .indent]
        static let marks: [Tool] = [.markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw]

        /// What the alignment buttons offer: a cell cannot be justified.
        var alignments: [Alignment] {
            self == .sheet ? [.left, .center, .right] : Alignment.allCases
        }
    }

    /// Tools the phone puts behind one button.
    enum Group {
        /// Aa: strikethrough, text size and alignment, and a raised or lowered text
        case text
        /// bullets, numbers and their level
        case lists
        /// a picture, a comment, and the way to ``table``
        case insert
        /// rows and columns; in a text document the table itself too
        case table
        /// adding, deleting and moving slides
        case slides
        /// turning, moving, adding and deleting a pdf's pages
        case pages

        var label: String {
            switch self {
            case .text: return NSLocalizedString("tool_group_text", comment: "")
            case .lists: return NSLocalizedString("tool_group_lists", comment: "")
            case .insert: return NSLocalizedString("tool_group_insert", comment: "")
            case .pages: return NSLocalizedString("tool_group_pages", comment: "")
            case .table: return NSLocalizedString("tool_group_table", comment: "")
            case .slides: return NSLocalizedString("tool_group_slides", comment: "")
            }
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

        /// The call to `odr.editing` that does it to the table the caret is in, in a text document.
        var textTableScript: String {
            switch self {
            case .insertRowsAbove: return "odr.editing.insertTableRow()"
            case .insertRowsBelow: return "odr.editing.insertTableRow({ after: true })"
            case .deleteRows: return "odr.editing.removeTableRow()"
            case .insertColumnsLeft: return "odr.editing.insertTableColumn()"
            case .insertColumnsRight: return "odr.editing.insertTableColumn({ after: true })"
            case .deleteColumns: return "odr.editing.removeTableColumn()"
            }
        }

        /// The call to `odr.editing` that does it to a sheet.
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
            case .insertRowsAbove: return "arrow.up.to.line"
            case .insertRowsBelow: return "arrow.down.to.line"
            case .insertColumnsLeft: return "arrow.left.to.line"
            case .insertColumnsRight: return "arrow.right.to.line"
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

        /// The tool the edit belongs to.
        var tool: Tool {
            switch self {
            case .insertRowsAbove, .insertRowsBelow, .deleteRows: return .rows
            default: return .columns
            }
        }
    }

    /// What a slide tool does to the slide being edited.
    enum SlideEdit: CaseIterable {
        case add, delete, earlier, later, textBox

        var symbol: String {
            switch self {
            case .add: return "plus.rectangle"
            case .delete: return "trash"
            case .earlier: return "arrow.up"
            case .later: return "arrow.down"
            case .textBox: return "character.textbox"
            }
        }

        var label: String {
            switch self {
            case .add: return NSLocalizedString("tool_add_slide", comment: "")
            case .delete: return NSLocalizedString("tool_delete_slide", comment: "")
            case .earlier: return NSLocalizedString("tool_move_slide_earlier", comment: "")
            case .later: return NSLocalizedString("tool_move_slide_later", comment: "")
            case .textBox: return NSLocalizedString("tool_add_text_box", comment: "")
            }
        }
    }

    /// What a text document's table tool does: a new table at the caret, or the one around it gone.
    enum TableEdit: CaseIterable {
        case add, delete

        var symbol: String {
            self == .add ? "plus" : "trash.square"
        }

        var label: String {
            self == .add
                ? NSLocalizedString("edit_insert_table", comment: "")
                : NSLocalizedString("edit_delete_table", comment: "")
        }
    }

    /// What a page tool does to the pdf's page on screen.
    enum PageEdit: CaseIterable {
        case rotate, add, delete, earlier, later

        var symbol: String {
            switch self {
            case .rotate: return "rotate.right"
            case .add: return "doc.badge.plus"
            case .delete: return "trash"
            case .earlier: return "arrow.up"
            case .later: return "arrow.down"
            }
        }

        var label: String {
            switch self {
            case .rotate: return NSLocalizedString("page_rotate", comment: "")
            case .add: return NSLocalizedString("page_add", comment: "")
            case .delete: return NSLocalizedString("page_delete", comment: "")
            case .earlier: return NSLocalizedString("page_move_earlier", comment: "")
            case .later: return NSLocalizedString("page_move_later", comment: "")
            }
        }
    }

    /// A pick the strip passes on.
    enum Choice {
        /// `#rrggbb`, or nil for no highlight
        case color(String?)
        /// the system picker, for a colour the palette does not list
        case customColor
        /// in points
        case size(Int)
        case align(Alignment)
        case structure(Structure)
        case slide(SlideEdit)
        case table(TableEdit)
        case page(PageEdit)
    }

    /// One button of the strip.
    private enum Item: Hashable {
        case tool(Tool)
        case align(Alignment)
        case structure(Structure)
        case slide(SlideEdit)
        case table(TableEdit)
        case page(PageEdit)
        case group(Group)
        case back
        /// the wide strip's text size stepper, either side of the size
        case smaller, larger
        /// a thin line between groups, in the wide strip
        case divider
    }

    static let fontSizes = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48]

    static let height: CGFloat = 42

    /// One tool: an icon over a slot. Every tool has the slot, holding
    /// something or not, so the icons sit on one line.
    private static let toolWidth: CGFloat = 44
    private static let toolHeight: CGFloat = 36
    private static let iconSize: CGFloat = 22
    private static let slotHeight: CGFloat = 10
    private static let spacing: CGFloat = 4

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
            group = nil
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

    /// A long press on a tool with more to it: a colour tool's palette, or another signature.
    var onPalette: ((Tool, UIView) -> Void)?

    /// The Pro capsule in front of a marked strip was tapped.
    var onBadgeTap: (() -> Void)?

    /// The group whose tools the phone's strip shows; nil for the quick tools.
    private(set) var group: Group?

    /// Whether every group is opened out in one row.
    private(set) var isWide = false

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var buttons: [Item: UIButton] = [:]
    private var bars: [Tool: UIView] = [:]
    private var colors: [Tool: UIColor] = [:]

    /// The caption of the size tool, under its icon.
    private var sizeCaption: UILabel?

    /// The size the selection is in, in points, or nil where the runs
    /// disagree.
    private var selectionSize: String?

    /// The alignment of the selection, or nil where the paragraphs or the
    /// cells disagree.
    private var selectionAlignment: Alignment?

    /// The list level of the selection, from 0; nil outside a list, which has no level to change.
    private(set) var listLevel: Int?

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

    override func layoutSubviews() {
        super.layoutSubviews()

        // a rotation or a split view can bring the whole row into reach, or take it away
        if layout != nil, fitsWide != isWide {
            rebuild()
        }

        // a sheet's seven tools and the Pro capsule fit a phone without the gaps between them
        let gaps = CGFloat(max(stack.arrangedSubviews.filter { !$0.isHidden }.count - 1, 0))
        let natural = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let spaced = natural + gaps * (Self.spacing - stack.spacing)
        let spacing = spaced <= bounds.width - 16 ? Self.spacing : 0
        if stack.spacing != spacing {
            stack.spacing = spacing
        }
    }

    /// Whether the strip holds every group in one row, with room for the Pro capsule.
    private var fitsWide: Bool {
        guard let layout else { return false }

        let items = items(for: layout, wide: true, group: nil)
        let dividers = items.filter { $0 == .divider }.count
        let width =
            CGFloat(items.count - dividers) * (Self.toolWidth + Self.spacing)
            + CGFloat(dividers) * (1 + Self.spacing) + (isMarked ? 100 : 0) + 16

        return bounds.width >= width
    }

    /// The buttons for `layout`: everything in one row where `wide`, else the quick tools and a
    /// button per group, or the open group's tools.
    private func items(for layout: Layout, wide: Bool, group: Group?) -> [Item] {
        let alignments = layout.alignments.map(Item.align)
        let structures = Structure.allCases.map(Item.structure)

        switch layout {
        case .pdf:
            guard group == .pages else { return (Layout.marks + [.sign]).map(Item.tool) + [.group(.pages)] }

            return [.back] + PageEdit.allCases.map(Item.page)
        case .markdown:
            return layout.tools.map(Item.tool)
        case .values:
            return structures
        case .text, .sheet, .presentation:
            let sheet = layout == .sheet
            let script: [Item] = sheet ? [] : [.tool(.raised), .tool(.lowered)]
            switch group {
            case .lists: return [.back] + Layout.lists.map(Item.tool)
            case .insert: return [.back, .tool(.picture), .tool(.comment), .group(.table)]
            case .table where layout == .text:
                return [.back, .table(.add)] + structures + [.table(.delete)]
            case .text where wide: return [.back] + script
            default: break
            }
            let quick: [Item] = [
                .tool(sheet ? .fill : .highlight), .tool(.textColor), .tool(.bold), .tool(.italic), .tool(.underline),
            ]
            // the document's own group: a sheet's rows and columns, a presentation's slides
            let own: (group: Group, items: [Item])
            switch layout {
            case .sheet: own = (.table, structures)
            case .presentation: own = (.slides, SlideEdit.allCases.map(Item.slide) + [.tool(.picture)])
            default: own = (.insert, [.group(.insert)])
            }
            let lists: [Item] = sheet ? [] : [.group(.lists)]

            // colours | B I U S | size and alignment | the groups a row has no room for, and the
            // document's own
            if wide {
                return Array(quick[..<2]) + [.divider] + quick[2...] + [.tool(.strikethrough), .divider]
                    + [.smaller, .tool(.fontSize), .larger] + alignments + [.divider]
                    + (sheet ? [] : [.group(.text)]) + lists + own.items
            }

            switch group {
            case .text: return [.back, .tool(.strikethrough), .tool(.fontSize)] + alignments + script
            case .table, .slides: return [.back] + own.items
            default: return quick + [.group(.text)] + lists + [.group(own.group)]
            }
        }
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

        guard let layout else {
            isHidden = true

            return
        }

        isHidden = false
        let wasWide = isWide
        isWide = fitsWide
        // a group the row now opens out, or holds in another shape
        if isWide != wasWide {
            group = nil
        }

        let leading = makeEdgeSpacer()
        stack.addArrangedSubview(leading)

        if isMarked {
            stack.addArrangedSubview(makeBadge())
        }

        for item in items(for: layout, wide: isWide, group: group) {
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
        scrollView.contentOffset = .zero
    }

    /// Swaps the strip for `group`'s tools, or back to the quick tools for nil.
    func open(_ group: Group?) {
        self.group = group
        rebuild()
        UIAccessibility.post(
            notification: .layoutChanged, argument: stack.arrangedSubviews.first { $0 is UIButton })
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

    /// The tool an item works with: what it is dimmed and dotted for, and what a locked tap
    /// offers Pro for. Nil for an item that only moves about the strip.
    private func tool(of item: Item) -> Tool? {
        switch item {
        case .tool(let tool): return tool
        case .align: return .align
        case .structure(let structure): return structure.tool
        case .slide: return .slides
        case .table: return .table
        case .page: return .pages
        case .smaller, .larger: return .fontSize
        case .group, .back, .divider: return nil
        }
    }

    private func label(of item: Item) -> String {
        switch item {
        case .tool(let tool): return tool.label
        case .align(let alignment): return alignment.label
        case .structure(let structure): return structure.label
        case .slide(let edit): return edit.label
        case .table(let edit): return edit.label
        case .page(let edit): return edit.label
        case .group(let group): return group.label
        case .back: return NSLocalizedString("tool_group_back", comment: "")
        case .smaller: return NSLocalizedString("tool_size_smaller", comment: "")
        case .larger: return NSLocalizedString("tool_size_larger", comment: "")
        case .divider: return ""
        }
    }

    private func image(of item: Item) -> UIImage? {
        switch item {
        case .tool(let tool): return tool.image
        case .align(let alignment): return UIImage(systemName: alignment.symbol)
        case .structure(let structure): return UIImage(systemName: structure.symbol)
        case .slide(let edit): return UIImage(systemName: edit.symbol)
        case .table(let edit): return UIImage(systemName: edit.symbol)
        case .page(let edit): return UIImage(systemName: edit.symbol)
        case .group(.lists): return UIImage(systemName: Tool.bullets.symbol)
        case .group(.insert): return UIImage(systemName: "plus")
        case .group(.pages): return UIImage(systemName: Tool.pages.symbol)
        case .group(.table): return UIImage(systemName: "tablecells")
        case .group(.slides): return UIImage(systemName: Tool.slides.symbol)
        case .back: return UIImage(systemName: "chevron.backward")
        case .smaller: return UIImage(systemName: "minus")
        case .larger: return UIImage(systemName: "plus")
        case .group(.text), .divider: return nil
        }
    }

    private func identifier(of item: Item) -> String {
        switch item {
        case .tool(let tool): return tool.symbol
        case .align(let alignment): return alignment.symbol
        case .structure(let structure): return "\(structure)"
        case .slide(let edit): return "slide-\(edit)"
        case .table(let edit): return "table-\(edit)"
        case .page(let edit): return "page-\(edit)"
        case .group(let group): return "group-\(group)"
        case .back: return "back"
        case .smaller: return "smaller"
        case .larger: return "larger"
        case .divider: return "divider"
        }
    }

    /// The icon, and under it the slot: the colour the tool applies, or what
    /// it reads on the selection.
    private func makeButton(for item: Item) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero

        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = label(of: item)
        button.accessibilityIdentifier = "edit-tool-\(identifier(of: item))"

        let glyph: UIView
        if item == .group(.text) {
            // Aa is letters, as on every platform
            let letters = UILabel()
            letters.text = "Aa"
            letters.font = .systemFont(ofSize: 17, weight: .medium)
            letters.textAlignment = .center
            letters.textColor = button.tintColor
            glyph = letters
        } else {
            let icon = UIImageView(image: image(of: item))
            icon.contentMode = .scaleAspectFit
            icon.tintColor = button.tintColor
            glyph = icon
        }
        glyph.isUserInteractionEnabled = false
        glyph.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(glyph)

        let slot = UILayoutGuide()
        button.addLayoutGuide(slot)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.toolWidth),
            button.heightAnchor.constraint(equalToConstant: Self.toolHeight),

            glyph.widthAnchor.constraint(equalToConstant: Self.iconSize + (item == .group(.text) ? 8 : 0)),
            glyph.heightAnchor.constraint(equalToConstant: Self.iconSize),
            glyph.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            glyph.topAnchor.constraint(
                equalTo: button.topAnchor, constant: (Self.toolHeight - Self.iconSize - Self.slotHeight) / 2),

            slot.topAnchor.constraint(equalTo: glyph.bottomAnchor),
            slot.heightAnchor.constraint(equalToConstant: Self.slotHeight),
            slot.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            slot.trailingAnchor.constraint(equalTo: button.trailingAnchor),
        ])

        // filled while pressed, which is what says the tool is on
        button.configurationUpdateHandler = { [weak glyph] button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? button.tintColor : .clear
            button.configuration = configuration

            let color: UIColor =
                button.isSelected ? .white : button.isEnabled ? button.tintColor : .tertiaryLabel
            (glyph as? UIImageView)?.tintColor = color
            (glyph as? UILabel)?.textColor = color
        }

        switch item {
        case .tool(let tool) where tool.showsColor:
            addBar(to: button, in: slot, for: tool)
        case .tool(.fontSize):
            addCaption(to: button, in: slot)
        case .group:
            addGroupMark(to: button)
        default:
            break
        }

        if let tool = tool(of: item) {
            // the dot says the tool is Pro's, and has to be spoken too
            if isMarked, !tool.isFree {
                addDot(to: button)
                button.accessibilityLabel = String(
                    format: NSLocalizedString("tool_pro_description", value: "%@, Pro", comment: ""),
                    label(of: item))
            }

            // a tool that only offers Pro is dimmed, so the free one is the one that stands out.
            // a group still opens: it shows what Pro holds
            button.alpha = isPro(tool) ? Self.proAlpha : 1
        }

        addActions(to: button, for: item)

        return button
    }

    /// The small corner that says a button opens more tools.
    private func addGroupMark(to button: UIButton) {
        let mark = UIImageView(image: UIImage(systemName: "arrowtriangle.right.fill"))
        mark.tintColor = .secondaryLabel
        mark.isUserInteractionEnabled = false
        mark.transform = CGAffineTransform(rotationAngle: .pi / 4)
        mark.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(mark)

        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 6),
            mark.heightAnchor.constraint(equalToConstant: 6),
            mark.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -6),
            mark.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
        ])
    }

    /// A tap does the item's one job; a long press on a colour tool opens the palette. A dimmed
    /// tool only offers Pro.
    private func addActions(to button: UIButton, for item: Item) {
        if let tool = tool(of: item), isPro(tool) {
            button.addAction(UIAction { [weak self] _ in self?.onTap?(tool) }, for: .touchUpInside)

            return
        }

        let action: () -> Void
        switch item {
        case .tool(.fontSize):
            button.menu = sizeMenu()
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
        case .page(let edit):
            action = { [weak self] in self?.onChoice?(.pages, .page(edit)) }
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
        guard press.state == .began, let button = press.view,
            case .tool(let tool) = buttons.first(where: { $0.value === button })?.key
        else { return }

        onPalette?(tool, button)
    }

    /// Opens the palette of `tool`, as a long press on it does.
    func openPalette(_ tool: Tool) {
        guard let button = buttons[.tool(tool)] else { return }

        onPalette?(tool, button)
    }

    /// One size up or down the list from the selection's, from 12 where the runs disagree.
    private func step(up: Bool) {
        let current = selectionSize.flatMap(Double.init) ?? 12
        let next = up ? Self.fontSizes.first { Double($0) > current } : Self.fontSizes.last { Double($0) < current }

        if let next {
            onChoice?(.fontSize, .size(next))
        }
    }

    /// The colour the next tap applies, shown in the slot.
    private func addBar(to button: UIButton, in slot: UILayoutGuide, for tool: Tool) {
        let bar = UIView()
        bar.isUserInteractionEnabled = false
        bar.layer.cornerRadius = 1
        bar.layer.borderWidth = 0.5
        bar.layer.borderColor = UIColor.separator.cgColor
        bar.backgroundColor = color(of: tool)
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

    /// The fourteen sizes, as plain numbers, with the one the text is in marked.
    private func sizeMenu() -> UIMenu {
        UIMenu(
            title: Tool.fontSize.label,
            children: Self.fontSizes.map { size in
                let action = UIAction(title: "\(size)") { [weak self] _ in
                    self?.onChoice?(.fontSize, .size(size))
                }
                action.state = "\(size)" == selectionSize ? .on : .off
                // read out with its unit
                action.accessibilityLabel = Self.points("\(size)")

                return action
            })
    }

    private static func points(_ size: String) -> String {
        String(format: NSLocalizedString("edit_font_size_points", comment: ""), size)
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

    /// Puts what the selection shows on the buttons the strip has now.
    private func showSelection() {
        for (item, button) in buttons {
            switch item {
            case .tool(let tool): button.isSelected = pressed.contains(tool) && !isPro(tool)
            case .align(let alignment): button.isSelected = alignment == selectionAlignment && !isPro(.align)
            default: break
            }
        }

        // a dimmed tool stays enabled: its tap offers Pro
        buttons[.tool(.outdent)]?.isEnabled = isPro(.outdent) || (listLevel ?? 0) > 0
        buttons[.tool(.indent)]?.isEnabled = isPro(.indent) || listLevel != nil

        // the size shows under the size button, which is a plain number where it opens the list
        sizeCaption?.text = selectionSize
        if let button = buttons[.tool(.fontSize)] {
            // read out with its unit
            button.accessibilityValue = selectionSize.map(Self.points)
            if !isPro(.fontSize) {
                button.menu = sizeMenu()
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
    }

    /// Paints the bar under `tool` in the colour a tap now applies.
    func setColor(_ tool: Tool, _ color: UIColor) {
        colors[tool] = color
        bars[tool]?.backgroundColor = color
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

    /// The colour a tap on `tool` applies, which its bar shows.
    func color(of tool: Tool) -> UIColor {
        colors[tool] ?? UIColor(hex: tool.defaultColor ?? "#000000")
    }

    /// Whether `tool` has a colour that was picked, not the one it starts with.
    func hasPickedColor(of tool: Tool) -> Bool {
        colors[tool] != nil
    }

    /// For the tests: the alignment the strip shows as the selection's.
    var alignment: Alignment? {
        selectionAlignment
    }

    /// For the tests: what the size tool says.
    var fontSizeTitle: String? {
        selectionSize
    }

    /// For the tests: whether the row carries the Pro badge.
    var showsProBadge: Bool {
        stack.arrangedSubviews.contains { $0.accessibilityIdentifier == "edit-tool-pro" }
    }

    /// For the tests: what the Pro capsule says, if the row carries it.
    var proBadgeText: String? {
        (stack.arrangedSubviews.first { $0.accessibilityIdentifier == "edit-tool-pro" } as? UILabel)?.text
    }

    /// Where a slide edit's own sheet points: its button, else the strip.
    func anchor(of edit: SlideEdit) -> UIView {
        buttons[.slide(edit)] ?? self
    }

    /// The buttons the row shows for `tool`, an alignment or a row edit included.
    private func buttons(of tool: Tool) -> [UIButton] {
        buttons.filter { self.tool(of: $0.key) == tool }.map(\.value)
    }

    /// For the tests: whether `tool` carries the Pro dot.
    func hasProDot(_ tool: Tool) -> Bool {
        buttons(of: tool).contains { $0.subviews.contains { $0.accessibilityIdentifier == "edit-tool-pro-dot" } }
    }

    /// For the tests: whether the row shows `tool`.
    func shows(_ tool: Tool) -> Bool {
        !buttons(of: tool).isEmpty
    }

    /// For the tests: whether the row shows the button that opens `group`.
    func shows(_ group: Group) -> Bool {
        buttons[.group(group)] != nil
    }

    /// For the tests: how many alignments the row offers.
    var alignmentCount: Int {
        buttons(of: .align).count
    }

    /// For the tests: whether a long press on `tool` opens the palette.
    func opensPalette(_ tool: Tool) -> Bool {
        buttons[.tool(tool)]?.gestureRecognizers?.contains { $0 is UILongPressGestureRecognizer } ?? false
    }

    /// For the tests: whether `tool` is dimmed, which says it is Pro's.
    func isDimmed(_ tool: Tool) -> Bool {
        buttons(of: tool).contains { $0.alpha < 1 }
    }

    func isPressed(_ tool: Tool) -> Bool {
        buttons[.tool(tool)]?.isSelected ?? false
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
