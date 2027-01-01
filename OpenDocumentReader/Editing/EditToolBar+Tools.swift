import UIKit

/// The tools of the strip, and what they are picked and grouped by.
extension EditToolBar {

    /// One tool of the strip.
    enum Tool: CaseIterable {
        case bold, italic, underline, strikethrough
        case textColor, highlight, fill, fontSize, align
        case raised, lowered, font
        case bullets, numbering, outdent, indent, listStyle, restart
        case picture, comment, table
        case draw, erase
        case rows, columns
        case slides
        case markHighlight, markUnderline, markStrikeOut, markSquiggly, markDraw, markErase
        case sign, pages, slideOverview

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
            case .font: return "textformat"
            case .listStyle: return "list.bullet.indent"
            case .restart: return "arrow.counterclockwise"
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
            case .markDraw, .draw: return "scribble.variable"
            case .markErase, .erase: return "eraser"
            case .sign: return "signature"
            case .pages, .slideOverview: return "doc.on.doc"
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
            case .font: return NSLocalizedString("edit_font", comment: "")
            case .listStyle: return NSLocalizedString("edit_list_style", comment: "")
            case .restart: return NSLocalizedString("edit_restart_numbering", comment: "")
            case .picture: return NSLocalizedString("edit_insert_picture", comment: "")
            case .comment: return NSLocalizedString("edit_insert_comment", comment: "")
            case .table: return NSLocalizedString("tool_group_table", comment: "")
            case .rows: return NSLocalizedString("edit_rows", comment: "")
            case .columns: return NSLocalizedString("edit_columns", comment: "")
            case .slides, .slideOverview: return NSLocalizedString("tool_group_slides", comment: "")
            case .markHighlight: return NSLocalizedString("mark_highlight", comment: "")
            case .markUnderline: return NSLocalizedString("mark_underline", comment: "")
            case .markStrikeOut: return NSLocalizedString("mark_strike_out", comment: "")
            case .markSquiggly: return NSLocalizedString("mark_squiggly", comment: "")
            case .markDraw, .draw: return NSLocalizedString("mark_draw", comment: "")
            case .markErase, .erase: return NSLocalizedString("mark_eraser", comment: "")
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
            case .markErase: return "eraser"
            case .draw: return "pen"
            case .erase: return "eraser"
            case .sign: return "stamp"
            default: return nil
            }
        }

        /// What a locked strip still works: the highlighter, under its three names, and the
        /// overview, which locks its own changes.
        var isFree: Bool {
            [.highlight, .fill, .markHighlight, .pages, .slideOverview].contains(self)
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
            case .markDraw, .draw: return "#1e88e5"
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
        /// a drawing, whose pages take pictures and text boxes, but no table or comment
        case drawing
        /// a text that keeps only bold, italic, strikethrough and lists, as markdown does
        case markdown
        /// a spreadsheet, whose cells take a style
        case sheet
        /// a sheet whose cells take no style, such as a csv
        case values
        /// a pdf, which takes marks
        case pdf

        static let marks: [Tool] = [
            .markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw, .markErase, .sign,
        ]

        /// What the alignment buttons offer: a cell cannot be justified.
        var alignments: [Alignment] {
            self == .sheet ? [.left, .center, .right] : Alignment.allCases
        }
    }

    /// Tools that fold behind one button.
    enum Group {
        /// Aa: strikethrough, a raised or lowered text, the font, its size and the alignment
        case text
        /// bullets, numbers, their style, and the indents
        case lists
        /// a picture, a table, a comment, a drawing's text box, and the pen
        case insert
        /// the pen and the eraser of a sheet, which has nothing else to insert
        case draw
        /// rows and columns; in a text, while the caret is in a table
        case table
        /// the three lines a pdf's text takes
        case lines
        /// adding, deleting and moving slides
        case slides

        var label: String {
            switch self {
            case .text: return NSLocalizedString("tool_group_text", comment: "")
            case .lists: return NSLocalizedString("tool_group_lists", comment: "")
            case .insert: return NSLocalizedString("tool_group_insert", comment: "")
            case .draw: return NSLocalizedString("mark_draw", comment: "")
            case .lines: return NSLocalizedString("tool_group_lines", comment: "")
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
        case add, textBox, earlier, later, delete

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

    /// How the items of a list are marked, as `listLabel` of the page names it.
    struct ListStyle: Equatable {
        let title: String
        /// The number format; nil for a bullet, which is its own title.
        let format: String?

        static let numbers = [
            ListStyle(title: "1, 2, 3", format: "decimal"),
            ListStyle(title: "01, 02, 03", format: "decimal_zero"),
            ListStyle(title: "a, b, c", format: "letter_lower"),
            ListStyle(title: "A, B, C", format: "letter_upper"),
            ListStyle(title: "i, ii, iii", format: "roman_lower"),
            ListStyle(title: "I, II, III", format: "roman_upper"),
        ]
        static let bullets = ["•", "◦", "▪", "–", "✓"].map { ListStyle(title: $0, format: nil) }

        /// As the page takes it.
        var label: [String: String] { format.map { ["format": $0] } ?? ["bullet": title] }

        init(title: String, format: String?) {
            self.title = title
            self.format = format
        }

        /// From the page's answer; nil for a label the menu does not list.
        init?(_ label: [String: Any]) {
            if let format = label["format"] as? String {
                guard let style = Self.numbers.first(where: { $0.format == format }) else { return nil }
                self = style
            } else if let bullet = label["bullet"] as? String {
                self.init(title: bullet, format: nil)
            } else {
                return nil
            }
        }
    }

    /// What the page takes, from `odr.getCapabilities()`.
    struct Abilities: Equatable {
        /// Also those that Lite's scope refuses.
        var gestures: Set<String>
        var formats: Set<String>
    }

    /// A pick the strip passes on.
    enum Choice {
        /// `#rrggbb`, or nil for no highlight
        case color(String?)
        /// the system picker, for a colour the palette does not list
        case customColor
        /// in points
        case size(Int)
        case font(String)
        case listStyle(ListStyle)
        case align(Alignment)
        case structure(Structure)
        case slide(SlideEdit)
        case table(TableEdit)
    }

    /// Custom wavy-underline icon; SF Symbols has no equivalent.
    fileprivate static let squigglyImage: UIImage = {
        let size = CGSize(width: 22, height: 22)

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
                at: CGPoint(x: (size.width - measured.width) / 2, y: 15.5 - measured.height - font.descender))

            UIColor.black.setStroke()
            wave.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }()
}
