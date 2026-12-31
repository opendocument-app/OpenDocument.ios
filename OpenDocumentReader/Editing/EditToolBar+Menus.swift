import UIKit

/// The choices behind the size, the font and the list style.
extension EditToolBar {

    /// The families most computers have; the selection's own joins them in the menu.
    private static let fonts = [
        "Arial", "Calibri", "Cambria", "Courier New", "Georgia", "Liberation Sans", "Liberation Serif",
        "Times New Roman", "Verdana",
    ]

    private static let fontSizes = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48]

    /// One size up or down the list from the selection's, from 12 where the runs disagree.
    func step(up: Bool) {
        let current = selectionSize.flatMap(Double.init) ?? 12
        let next = up ? Self.fontSizes.first { Double($0) > current } : Self.fontSizes.last { Double($0) < current }

        if let next {
            onChoice?(.fontSize, .size(next))
        }
    }

    /// The fourteen sizes, as plain numbers, with the one the text is in marked.
    func sizeMenu() -> UIMenu {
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

    /// The families, with the selection's own on top where it is another.
    func fontMenu() -> UIMenu {
        let own = font.map { Self.fonts.contains($0) ? [] : [$0] } ?? []

        return UIMenu(
            title: Tool.font.label,
            children: (own + Self.fonts).map { name in
                UIAction(title: name, state: name == font ? .on : .off) { [weak self] _ in
                    self?.onChoice?(.font, .font(name))
                }
            })
    }

    func listStyleMenu(_ styles: [[ListStyle]], restarts: Bool = false) -> UIMenu? {
        // what the page does not take is not offered
        var sections: [UIMenuElement] =
            row?.isTaken(.tool(.listStyle)) != true
            ? []
            : styles.map { styles in
                UIMenu(
                    options: .displayInline,
                    children: styles.map { style in
                        UIAction(title: style.title, state: style == listStyle ? .on : .off) { [weak self] _ in
                            self?.onChoice?(.listStyle, .listStyle(style))
                        }
                    })
            }
        if restarts, row?.isTaken(.tool(.restart)) == true {
            let restart = UIAction(
                title: Tool.restart.label, image: Tool.restart.image,
                attributes: restartsNumbering == nil ? .disabled : [],
                state: restartsNumbering == true ? .on : .off
            ) { [weak self] _ in self?.onTap?(.restart) }
            sections.append(UIMenu(options: .displayInline, children: [restart]))
        }

        return sections.isEmpty ? nil : UIMenu(title: Tool.listStyle.label, children: sections)
    }

    static func points(_ size: String) -> String {
        String(format: NSLocalizedString("edit_font_size_points", comment: ""), size)
    }
}
