import UIKit

/// What the strip holds and in which order: the layout's tools without those the page refuses, and
/// the groups that fold where there is no room.
struct EditToolRow {

    /// One button of the strip.
    enum Item: Hashable {
        case tool(EditToolBar.Tool)
        case align(EditToolBar.Alignment)
        case structure(EditToolBar.Structure)
        case slide(EditToolBar.SlideEdit)
        case table(EditToolBar.TableEdit)
        case group(EditToolBar.Group)
        case back
        /// the text size stepper, either side of the size
        case smaller, larger
        /// a thin line between groups
        case divider

        /// The tool an item works with: what it is dimmed and dotted for, and what a locked tap
        /// offers Pro for. Nil for an item that only moves about the strip.
        var tool: EditToolBar.Tool? {
            switch self {
            case .tool(let tool): return tool
            case .align: return .align
            case .structure(let structure): return structure.tool
            case .slide: return .slides
            case .table: return .table
            case .smaller, .larger: return .fontSize
            case .group, .back, .divider: return nil
            }
        }

        var label: String {
            switch self {
            case .tool(let tool): return tool.label
            case .align(let alignment): return alignment.label
            case .structure(let structure): return structure.label
            case .slide(let edit): return edit.label
            case .table(let edit): return edit.label
            case .group(let group): return group.label
            case .back: return NSLocalizedString("tool_group_back", comment: "")
            case .smaller: return NSLocalizedString("tool_size_smaller", comment: "")
            case .larger: return NSLocalizedString("tool_size_larger", comment: "")
            case .divider: return ""
            }
        }

        var image: UIImage? {
            switch self {
            case .tool(let tool): return tool.image
            case .align(let alignment): return UIImage(systemName: alignment.symbol)
            case .structure(let structure): return UIImage(systemName: structure.symbol)
            case .slide(let edit): return UIImage(systemName: edit.symbol)
            case .table(let edit): return UIImage(systemName: edit.symbol)
            case .group(.lists): return UIImage(systemName: EditToolBar.Tool.bullets.symbol)
            case .group(.insert): return UIImage(systemName: "plus")
            case .group(.draw): return UIImage(systemName: EditToolBar.Tool.draw.symbol)
            case .group(.lines): return UIImage(systemName: EditToolBar.Tool.markUnderline.symbol)
            case .group(.table): return UIImage(systemName: "tablecells")
            case .group(.slides): return UIImage(systemName: EditToolBar.Tool.slides.symbol)
            case .back: return UIImage(systemName: "chevron.backward")
            case .smaller: return UIImage(systemName: "minus")
            case .larger: return UIImage(systemName: "plus")
            case .group(.text), .divider: return nil
            }
        }

        var identifier: String {
            switch self {
            // the pen and the eraser of a pdf and of a document are one tool to a test
            case .tool(let tool): return tool.symbol
            case .align(let alignment): return alignment.symbol
            case .structure(let structure): return "\(structure)"
            case .slide(let edit): return "slide-\(edit)"
            case .table(let edit): return "table-\(edit)"
            case .group(let group): return "group-\(group)"
            case .back: return "back"
            case .smaller: return "smaller"
            case .larger: return "larger"
            case .divider: return "divider"
            }
        }

        var width: CGFloat {
            switch self {
            case .divider: return 1
            case .tool(.font): return 108
            case .tool(.listStyle): return 72
            default: return EditToolButton.size.width
            }
        }
    }

    /// The tools between two lines. With a group, they fold behind its button.
    struct Section {
        var group: EditToolBar.Group?
        var items: [Item]
    }

    let layout: EditToolBar.Layout
    /// What the page takes; nil offers all.
    let abilities: EditToolBar.Abilities?
    /// Whether the Pro tools work.
    let advancedEditing: Bool
    /// Whether the caret is in a table of a text.
    let isInTable: Bool
    /// Whether the strip is a phone's: every group folds, and the rarer choices are in menus.
    let compact: Bool

    /// The groups to fold: all of them on a phone, else the least used until the row fits `room`.
    func folded(toFit room: CGFloat, spacing: CGFloat) -> [EditToolBar.Group] {
        let order = foldOrder
        guard !compact else { return order }

        for count in 0..<order.count {
            let folded = Array(order.prefix(count))
            let width = items(folding: folded).reduce(0) { $0 + $1.width + spacing }
            if width <= room { return folded }
        }

        return order
    }

    /// The groups the strip has now, the least used first.
    private var foldOrder: [EditToolBar.Group] {
        let order: [EditToolBar.Group]
        switch layout {
        case .text, .presentation, .drawing: order = [.insert, .lists, .table, .slides, .text]
        case .sheet: order = [.draw, .table, .text]
        case .pdf: order = [.lines]
        case .markdown, .values: order = []
        }
        let present = sections.compactMap(\.group)

        return order.filter(present.contains)
    }

    func items(folding folded: [EditToolBar.Group]) -> [Item] {
        var row: [Item] = []
        // the line stands between two groups that are open, or one and what is beside it
        var needsLine = false
        for section in sections {
            let button = section.group.flatMap { folded.contains($0) ? $0 : nil }
            if !row.isEmpty, needsLine || button == nil {
                row.append(.divider)
            }
            row += button.map { [.group($0)] } ?? section.items
            needsLine = button == nil
        }

        return row
    }

    /// Everything the strip holds, in its order, without what the page refuses.
    var sections: [Section] {
        let structures = EditToolBar.Structure.allCases.map(Item.structure)
        let quick: [Item] = [
            .tool(layout == .sheet ? .fill : .highlight), .tool(.textColor), .tool(.bold), .tool(.italic),
            .tool(.underline),
        ]
        let stepper: [Item] = compact ? [.tool(.fontSize)] : [.smaller, .tool(.fontSize), .larger]
        let alignments = layout.alignments.map(Item.align)
        // a phone has the style and the restart on a long press of Numbered list
        let lists: [Item] =
            [.tool(.bullets), .tool(.numbering), .tool(.outdent), .tool(.indent)]
            + (compact ? [] : [.tool(.listStyle), .tool(.restart)])
        let script: [Item] = [.tool(.strikethrough), .tool(.raised), .tool(.lowered)]
        let text = Section(
            group: .text,
            items: compact
                ? script + stepper + alignments + [.tool(.font)] : script + [.tool(.font)] + stepper + alignments)
        let pen: [Item] = [.tool(.draw), .tool(.erase)]

        let all: [Section]
        switch layout {
        case .text:
            all = [
                Section(items: quick), text, Section(group: .lists, items: lists),
                Section(group: .table, items: isInTable ? structures + [.table(.delete)] : []),
                Section(group: .insert, items: [.tool(.picture), .table(.add), .tool(.comment)] + pen),
            ]
        case .presentation:
            all = [
                Section(items: quick), text, Section(group: .lists, items: lists),
                Section(group: .slides, items: EditToolBar.SlideEdit.allCases.map(Item.slide)),
                Section(group: .insert, items: [.tool(.picture)] + pen),
                Section(items: [.tool(.slideOverview)]),
            ]
        case .drawing:
            all = [
                Section(items: quick), text, Section(group: .lists, items: lists),
                Section(group: .insert, items: [.tool(.picture), .slide(.textBox)] + pen),
            ]
        case .sheet:
            all = [
                Section(items: quick),
                Section(group: .text, items: [.tool(.strikethrough)] + stepper + alignments),
                Section(group: .table, items: structures), Section(group: .draw, items: pen),
            ]
        case .markdown:
            all = [
                Section(items: [.tool(.bold), .tool(.italic), .tool(.strikethrough)]),
                Section(items: [.tool(.bullets), .tool(.numbering), .tool(.outdent), .tool(.indent)]),
            ]
        case .values:
            all = [Section(items: structures)]
        case .pdf:
            all = [
                Section(items: [.tool(.markHighlight)]),
                Section(
                    group: .lines, items: [.tool(.markUnderline), .tool(.markStrikeOut), .tool(.markSquiggly)]),
                Section(items: [.tool(.markDraw), .tool(.markErase), .tool(.sign)]),
                Section(items: [.tool(.pages)]),
            ]
        }

        return all.map { Section(group: $0.group, items: $0.items.filter(isTaken)) }.filter { !$0.items.isEmpty }
    }

    /// Whether the page has a use for the item. Lite's scope refuses what Pro adds, and the strip
    /// shows that dimmed.
    func isTaken(_ item: Item) -> Bool {
        guard let abilities, layout != .pdf else { return true }

        let format = { (key: String) in abilities.formats.contains(key) }
        let gesture = { (name: String) in !advancedEditing || abilities.gestures.contains(name) }
        switch item {
        case .tool(let tool):
            switch tool {
            case .textColor: return format("color")
            case .highlight: return format("highlight")
            case .fill: return format("fill")
            case .fontSize: return format("size")
            case .raised, .lowered: return format("position")
            case .font: return format("font")
            case .bullets, .numbering: return format("list")
            case .listStyle: return format("listLabel")
            case .restart: return format("listStart")
            case .outdent, .indent: return abilities.gestures.contains("shiftIndent")
            case .picture: return gesture("insertImage")
            case .comment: return gesture("insertComment")
            case .draw, .erase: return gesture("setTool")
            default: return true
            }
        case .smaller, .larger: return format("size")
        case .align: return format("align")
        case .table(.add): return gesture("insertTable")
        case .slide(.add): return gesture("insertSlide")
        case .slide(.delete): return gesture("removeSlide")
        case .slide(.earlier), .slide(.later): return gesture("moveSlide")
        case .slide(.textBox): return gesture("insertTextBox")
        default: return true
        }
    }
}
