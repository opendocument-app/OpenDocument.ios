import UIKit

/// One button of the strip: an icon or letters over a slot. Every button has the slot, holding
/// something or not, so the icons sit on one line. In the slot is the colour the tool applies, or
/// what it reads on the selection.
final class EditToolButton: UIButton {

    static let size = CGSize(width: 44, height: 36)

    private static let iconSize: CGFloat = 22
    private static let slotHeight: CGFloat = 10
    /// What the colour bar keeps clear of the icon: `underline` draws a line
    /// of its own along its foot.
    private static let barGap: CGFloat = 3
    /// What a tool that only offers Pro is drawn at, against the free one
    /// beside it.
    private static let lockedAlpha: CGFloat = 0.45
    private static let dotSize: CGFloat = 6

    let item: EditToolRow.Item

    /// What a tool drawn as letters says: the font and the list style.
    var letters: String? {
        get { (glyph as? UILabel)?.text }
        set { (glyph as? UILabel)?.text = newValue }
    }
    /// The number under the icon of the size tool.
    var caption: String? {
        get { captionLabel?.text }
        set { captionLabel?.text = newValue }
    }
    /// The colour the next tap applies, for a tool that shows one.
    var color: UIColor? {
        get { colorBar?.backgroundColor }
        set { colorBar?.backgroundColor = newValue }
    }
    /// Whether the Pro dot is on it.
    private(set) var hasDot = false

    private let glyph: UIView
    private var captionLabel: UILabel?
    private var colorBar: UIView?

    /// `isMarked` puts the dot on a Pro tool, and `isLocked` dims it.
    init(item: EditToolRow.Item, isMarked: Bool, isLocked: Bool) {
        self.item = item
        glyph = Self.makeGlyph(for: item)
        super.init(frame: .zero)

        configure()
        // the dot says the tool is Pro's, and has to be spoken too
        if isMarked {
            addDot()
            accessibilityLabel = String(
                format: NSLocalizedString("tool_pro_description", value: "%@, Pro", comment: ""), item.label)
        }
        // a tool that only offers Pro is dimmed, so the free one is the one that stands out
        alpha = isLocked ? Self.lockedAlpha : 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    /// Filled while pressed, which is what says the tool is on.
    override func updateConfiguration() {
        configuration?.background.backgroundColor = isSelected ? tintColor : .clear

        let color: UIColor = isSelected ? .white : isEnabled ? tintColor : .tertiaryLabel
        (glyph as? UIImageView)?.tintColor = color
        (glyph as? UILabel)?.textColor = color
    }

    private static func makeGlyph(for item: EditToolRow.Item) -> UIView {
        let letters = UILabel()
        letters.textAlignment = .center
        switch item {
        case .tool(.font), .tool(.listStyle):
            letters.font = .systemFont(ofSize: 14)
            letters.lineBreakMode = .byTruncatingTail

            return letters
        case .group(.text):
            // Aa is letters, as on every platform
            letters.text = "Aa"
            letters.font = .systemFont(ofSize: 17, weight: .medium)

            return letters
        default:
            let icon = UIImageView(image: item.image)
            icon.contentMode = .scaleAspectFit

            return icon
        }
    }

    private var glyphWidth: CGFloat {
        switch item {
        case .tool(.font), .tool(.listStyle): return item.width - 16
        case .group(.text): return Self.iconSize + 8
        default: return Self.iconSize
        }
    }

    private func configure() {
        var configuration = UIButton.Configuration.plain()
        // a circle where the tool is as wide as it is high
        configuration.cornerStyle = .capsule
        configuration.background.backgroundInsets = NSDirectionalEdgeInsets(
            top: 0, leading: 4, bottom: 0, trailing: 4)
        configuration.contentInsets = .zero
        self.configuration = configuration

        accessibilityLabel = item.label
        accessibilityIdentifier = "edit-tool-\(item.identifier)"

        glyph.isUserInteractionEnabled = false
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)

        let slot = UILayoutGuide()
        addLayoutGuide(slot)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: item.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),

            glyph.widthAnchor.constraint(equalToConstant: glyphWidth),
            glyph.heightAnchor.constraint(equalToConstant: Self.iconSize),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.topAnchor.constraint(
                equalTo: topAnchor, constant: (Self.size.height - Self.iconSize - Self.slotHeight) / 2),

            slot.topAnchor.constraint(equalTo: glyph.bottomAnchor),
            slot.heightAnchor.constraint(equalToConstant: Self.slotHeight),
            slot.leadingAnchor.constraint(equalTo: leadingAnchor),
            slot.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        switch item {
        case .tool(let tool) where tool.showsColor: addColorBar(in: slot)
        case .tool(.fontSize): addCaption(in: slot)
        case .group: addGroupMark()
        default: break
        }
    }

    /// The colour the next tap applies, shown in the slot.
    private func addColorBar(in slot: UILayoutGuide) {
        let bar = UIView()
        bar.isUserInteractionEnabled = false
        bar.layer.cornerRadius = 1
        bar.layer.borderWidth = 0.5
        bar.layer.borderColor = UIColor.separator.cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        NSLayoutConstraint.activate([
            bar.widthAnchor.constraint(equalToConstant: 20),
            bar.heightAnchor.constraint(equalToConstant: 4),
            bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            bar.topAnchor.constraint(equalTo: slot.topAnchor, constant: Self.barGap),
        ])

        colorBar = bar
    }

    /// What the tool reads on the selection, in the slot under its icon.
    private func addCaption(in slot: UILayoutGuide) {
        let caption = UILabel()
        caption.isUserInteractionEnabled = false
        caption.font = .systemFont(ofSize: 10)
        caption.textColor = .secondaryLabel
        caption.textAlignment = .center
        caption.translatesAutoresizingMaskIntoConstraints = false
        addSubview(caption)

        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            caption.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            caption.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
        ])

        captionLabel = caption
    }

    /// A filled bottom right corner, drawn because no symbol has this shape.
    private static let groupMark: UIImage = {
        let size = CGSize(width: 6, height: 6)

        return UIGraphicsImageRenderer(size: size).image { _ in
            let corner = UIBezierPath()
            corner.move(to: CGPoint(x: size.width, y: 0))
            corner.addLine(to: CGPoint(x: size.width, y: size.height))
            corner.addLine(to: CGPoint(x: 0, y: size.height))
            corner.close()
            UIColor.black.setFill()
            corner.fill()
        }.withRenderingMode(.alwaysTemplate)
    }()

    /// The small corner that says a button opens more tools.
    private func addGroupMark() {
        let mark = UIImageView(image: Self.groupMark)
        mark.tintColor = .secondaryLabel
        mark.isUserInteractionEnabled = false
        mark.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mark)

        NSLayoutConstraint.activate([
            mark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            mark.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    /// The mark on a Pro tool, in the capsule's colour. It never changes meaning: dimmed says
    /// locked.
    private func addDot() {
        let dot = UIView()
        dot.isUserInteractionEnabled = false
        dot.backgroundColor = tintColor
        dot.layer.cornerRadius = Self.dotSize / 2
        dot.accessibilityIdentifier = "edit-tool-pro-dot"
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)

        hasDot = true

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: Self.dotSize),
            dot.heightAnchor.constraint(equalToConstant: Self.dotSize),
            dot.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            dot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }
}
