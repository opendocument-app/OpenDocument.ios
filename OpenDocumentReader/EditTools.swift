import UIKit

/// What the edit tools need of the screen they are on.
protocol EditToolsHost: UIViewController {
    var document: Document? { get }
    var page: DocumentPage { get }

    /// Whether Pro's tools work. Where they do not, the user is told why.
    func unlocks(_ feature: ProFeature) -> Bool
    func offerPass(_ feature: PassViewController.Feature?)
    func openOverview()
    /// The page refused an edit, for one of its own reasons.
    func editRefused(reason: String, inSheet: Bool)
}

/// The strip of tools at work: what a tap or a choice does in the page, and what the page shows on
/// the strip.
final class EditTools: NSObject {

    let bar = EditToolBar()
    weak var host: EditToolsHost?

    /// Whether the selection shows a highlight, or in a sheet a fill, as the page last said.
    private var selectionHasHighlight = false
    /// The text colour of the selection as the page last said, nil where the runs disagree.
    private var selectionColor: String?
    /// Which tool the system colour picker was opened for.
    private var colorPickerTool: EditToolBar.Tool?
    /// The signature in use here, which holds for this document even if it is not kept.
    var signature: [[Double]]?

    var page: DocumentPage? { host?.page }
    var isEditing: Bool { host?.document?.edit == true }

    override init() {
        super.init()

        bar.layout = nil
        bar.advancedEditing = Features.advancedEditing
        bar.trialDays = Trial.shared.daysLeft
        bar.onTap = { [weak self] tool in self?.tapped(tool) }
        bar.onBadgeTap = { [weak self] in self?.proBadgeTapped() }
        bar.onChoice = { [weak self] tool, choice in self?.chose(tool, choice) }
        bar.onPalette = { [weak self] tool, source in self?.held(tool, from: source) }
    }

    /// The feature Pro is offered for.
    private var proFeature: ProFeature {
        switch bar.layout {
        case .pdf: return .pdf
        case .sheet, .values: return .sheet
        case .presentation: return .slides
        case .text, .drawing, .markdown, nil: return .formatting
        }
    }

    // MARK: - the edit

    /// An edit begins, with nothing selected and nothing armed.
    func begin() {
        // the count as it is now, before the layout builds the strip
        bar.trialDays = Trial.shared.daysLeft
        selectionHasHighlight = false
        selectionColor = nil
        disarm()
    }

    func disarm() {
        showArmedPen(nil)
        showArmedMarker(nil)
    }

    /// The tools for what the page takes. Markdown keeps bold, but no colour.
    func layout(for capabilities: DocumentPage.Capabilities) -> EditToolBar.Layout? {
        let formats = capabilities.abilities.formats
        if host?.document?.isPlainText == true { return nil }
        if capabilities.hasSheets { return formats.isEmpty ? .values : .sheet }
        if host?.document?.isPresentation == true { return .presentation }
        if host?.document?.isDrawing == true { return .drawing }

        return formats.contains("color") ? .text : .markdown
    }

    /// The table's tools come and go with the caret.
    func findTable() {
        guard bar.layout == .text else { return }

        page?.findTable { [weak self] isInTable in
            guard let self, self.bar.layout == .text else { return }

            self.bar.isInTable = isInTable
        }
    }

    /// Puts what the selection shows on the tools. The bar of a highlight or a fill follows it; the
    /// text colour's bar keeps the colour a tap applies.
    func show(_ selection: PageSelection) {
        for tool in [
            EditToolBar.Tool.bold, .italic, .underline, .strikethrough, .raised, .lowered, .bullets, .numbering,
        ] {
            bar.setPressed(tool, selection.styles.contains(tool))
        }
        // a cell has a fill where text has a highlight, and a strip shows one of the two tools
        selectionHasHighlight = selection.paint != nil
        bar.setPressed(.highlight, selectionHasHighlight)
        bar.setPressed(.fill, selectionHasHighlight)
        if let paint = selection.paint {
            setHighlightColor(UIColor(hex: paint))
        }
        selectionColor = selection.color
        bar.setFontSize(selection.size)
        bar.setAlignment(selection.alignment)
        bar.setListLevel(selection.listLevel)
        bar.setList(style: selection.listStyle, restarts: selection.restartsNumbering)
        bar.setFont(selection.font)
    }

    // MARK: - taps

    /// The gate is on the tool, not the mode: what Lite does not sell offers
    /// Pro, and the highlighter beside it works in every edition.
    private func tapped(_ tool: EditToolBar.Tool) {
        guard tool.isFree || host?.unlocks(proFeature) == true else { return }

        switch tool {
        case .bold, .italic, .underline, .strikethrough, .raised, .lowered, .bullets, .numbering:
            page?.toggle(tool)
        case .textColor:
            // where the colour would show no change, the tap opens the palette: before one is
            // picked, as the bar starts near black, and on text that has it
            let hex = bar.color(of: .textColor).hexString
            if !bar.hasPickedColor(of: .textColor) || hex == selectionColor {
                bar.openPalette(.textColor)
            } else {
                page?.format([.color: hex])
            }
        case .highlight, .fill:
            // off where the selection shows one, else on in the current colour
            page?.format([paint(of: tool): selectionHasHighlight ? nil : bar.color(of: tool).hexString])
        case .markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw, .markErase:
            pressMarker(tool, recolor: false)
        case .outdent, .indent:
            page?.shiftIndent(out: tool == .outdent)
        case .restart:
            page?.format([.listStart: bar.restartsNumbering == true ? nil : 1])
        case .draw, .erase:
            pressPen(tool)
        case .picture:
            // a slide and a drawing take one without a caret
            if host?.document?.isPresentation == true || host?.document?.isDrawing == true {
                pickPicture()
            } else {
                atTheCaret { [weak self] in self?.pickPicture() }
            }
        case .comment:
            atTheCaret { [weak self] in self?.askForComment() }
        case .pages, .slideOverview:
            host?.openOverview()
        case .sign:
            pressSignature()
        default:
            break
        }
    }

    /// The capsule in front of the Pro tools: during the trial the counter, which leads to the pass;
    /// after it the gate, as a dimmed tool does.
    private func proBadgeTapped() {
        if Trial.shared.daysLeft != nil {
            host?.offerPass(nil)
        } else {
            _ = host?.unlocks(proFeature)
        }
    }

    /// The colour behind the text: a cell has a fill, and text has a highlight.
    private func paint(of tool: EditToolBar.Tool) -> DocumentPage.Format {
        tool == .fill ? .fill : .highlight
    }

    /// The colour the highlight button turns on; the selection's own where it has one. In a sheet
    /// the fill button takes its place, and this colour.
    private func setHighlightColor(_ color: UIColor) {
        bar.setColor(.highlight, color)
        bar.setColor(.fill, color)
    }

    /// What a tool holds besides its tap.
    private func held(_ tool: EditToolBar.Tool, from source: UIView) {
        if tool == .sign {
            drawSignature()
        } else {
            showPalette(for: tool, from: source)
        }
    }

    /// The palette from the colour tool that was held. The page's own colours join once it has
    /// listed them.
    private func showPalette(for tool: EditToolBar.Tool, from source: UIView) {
        guard host?.presentedViewController == nil else { return }

        let palette = ColorPalette(title: tool.label, noneLabel: tool.noneLabel) { [weak self] choice in
            self?.chose(tool, choice)
        }
        palette.popoverPresentationController?.sourceView = source
        palette.popoverPresentationController?.sourceRect = source.bounds
        host?.present(palette, animated: true)

        page?.readColors { [weak palette] in palette?.showPageColors($0) }
    }

    /// A tap on a marker, or a new colour for it (`recolor`).
    private func pressMarker(_ tool: EditToolBar.Tool, recolor: Bool) {
        page?.pressMarker(tool, color: bar.color(of: tool), recolor: recolor) { [weak self] in
            self?.showArmedMarker($0)
        }
    }

    /// Arms the pen or the eraser of a document, or puts it down where it is armed.
    private func pressPen(_ tool: EditToolBar.Tool, keepsArmed: Bool = false) {
        page?.pressPen(tool, color: bar.color(of: .draw), keepsArmed: keepsArmed) { [weak self] in
            self?.showArmedPen($0)
        }
    }

    func showArmedPen(_ armed: String?) {
        for tool in [EditToolBar.Tool.draw, .erase] {
            bar.setPressed(tool, tool.pageName == armed)
        }
    }

    func showArmedMarker(_ armed: String?) {
        for tool in EditToolBar.Layout.marks {
            bar.setPressed(tool, tool.pageName != nil && tool.pageName == armed)
        }
    }

    private func chose(_ tool: EditToolBar.Tool, _ choice: EditToolBar.Choice) {
        switch (tool, choice) {
        case (.fontSize, .size(let size)):
            page?.format([.size: "\(size)pt"])
        case (.textColor, .color(let hex?)):
            bar.setColor(.textColor, UIColor(hex: hex))
            page?.format([.color: hex])
        case (.font, .font(let name)):
            page?.format([.font: name])
        case (.listStyle, .listStyle(let style)):
            // outside a list of its kind, the style starts one
            let isBullet = style.format == nil
            var formats: [DocumentPage.Format: Any?] = [.listLabel: style.label]
            if !bar.isPressed(isBullet ? .bullets : .numbering) {
                formats[.list] = isBullet ? "unordered" : "ordered"
            }
            page?.format(formats)
        case (.draw, .color(let hex?)):
            bar.setColor(.draw, UIColor(hex: hex))
            pressPen(.draw, keepsArmed: true)
        case (.align, .align(let alignment)):
            page?.format([.align: alignment.rawValue])
        case (.highlight, .color(let hex)), (.fill, .color(let hex)):
            // a colour becomes the one the button turns on; none takes it off
            if let hex {
                setHighlightColor(UIColor(hex: hex))
            }
            page?.format([paint(of: tool): hex])
        case (.markHighlight, .color(let hex)), (.markUnderline, .color(let hex)),
            (.markStrikeOut, .color(let hex)), (.markSquiggly, .color(let hex)), (.markDraw, .color(let hex)):
            if let hex {
                bar.setColor(tool, UIColor(hex: hex))
            }
            pressMarker(tool, recolor: true)
        case (_, .structure(let structure)):
            if bar.layout == .text { page?.changeTable(structure) } else { page?.changeSheet(structure) }
        case (_, .table(.add)):
            atTheCaret { [weak self] in self?.page?.insertTable() }
        case (_, .table(.delete)):
            page?.removeTable()
        case (_, .slide(let edit)):
            editSlide(edit)
        case (_, .customColor):
            colorPickerTool = tool

            let picker = UIColorPickerViewController()
            picker.delegate = self
            picker.supportsAlpha = false
            picker.selectedColor = bar.color(of: tool)
            host?.present(picker, animated: true)
        default:
            break
        }
    }
}

extension EditTools: UIColorPickerViewControllerDelegate {

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        guard let tool = colorPickerTool else { return }
        colorPickerTool = nil

        let hex = viewController.selectedColor.hexString
        ColorPalette.remember(hex)
        chose(tool, .color(hex))
    }
}
