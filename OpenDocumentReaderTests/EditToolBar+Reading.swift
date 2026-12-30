import UIKit

@testable import OpenDocumentReader

/// What the strip shows, as the tests ask for it.
extension EditToolBar {

    /// The alignment the strip shows as the selection's.
    var alignment: Alignment? {
        selectionAlignment
    }

    /// What the size tool says.
    var fontSizeTitle: String? {
        selectionSize
    }

    /// Whether the row carries the Pro badge.
    var showsProBadge: Bool {
        proBadgeText != nil
    }

    /// What the Pro capsule says, if the row carries it.
    var proBadgeText: String? {
        badge?.text
    }

    /// The buttons the row shows for `tool`, an alignment or a row edit included.
    private func buttons(of tool: Tool) -> [EditToolButton] {
        buttons.filter { $0.key.tool == tool }.map(\.value)
    }

    /// Whether `tool` carries the Pro dot.
    func hasProDot(_ tool: Tool) -> Bool {
        buttons(of: tool).contains(where: \.hasDot)
    }

    /// Whether the row shows `tool`.
    func shows(_ tool: Tool) -> Bool {
        !buttons(of: tool).isEmpty
    }

    /// Whether the row shows the button that opens `group`.
    func shows(_ group: Group) -> Bool {
        buttons[.group(group)] != nil
    }

    /// How many alignments the row offers.
    var alignmentCount: Int {
        buttons(of: .align).count
    }

    /// Whether a long press on `tool` opens the palette.
    func opensPalette(_ tool: Tool) -> Bool {
        buttons[.tool(tool)]?.gestureRecognizers?.contains { $0 is UILongPressGestureRecognizer } ?? false
    }

    /// Whether `tool` is dimmed, which says it is Pro's.
    func isDimmed(_ tool: Tool) -> Bool {
        buttons(of: tool).contains { $0.alpha < 1 }
    }

    /// Whether the button that opens `group` is drawn as on.
    func isPressed(group: Group) -> Bool {
        buttons[.group(group)]?.isSelected ?? false
    }
}
