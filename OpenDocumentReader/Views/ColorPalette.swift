import UIKit

/// The one palette of the colour tools, as on Android: the colours picked last, the colours on
/// the page, and forty colours in eight hues. A popover from the tool that was held.
final class ColorPalette: UIViewController, UIPopoverPresentationControllerDelegate {

    /// A colour and what it is read out as.
    struct Swatch {
        let hex: String
        let name: String
    }

    private static let recentKey = "edit_recent_colors"
    private static let recentCount = 8
    private static let columns = 5
    private static let swatchSize: CGFloat = 44

    /// The row that paints nothing, for the tools that paint behind the text.
    private let noneLabel: String?
    private let picked: (EditToolBar.Choice) -> Void

    private let content = UIStackView()

    /// Where the page's own colours go once the page has listed them.
    private let pageSection = UIStackView()

    init(title: String, noneLabel: String?, picked: @escaping (EditToolBar.Choice) -> Void) {
        self.noneLabel = noneLabel
        self.picked = picked

        super.init(nibName: nil, bundle: nil)

        self.title = title
        modalPresentationStyle = .popover
        popoverPresentationController?.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    /// A popover on the phone too, not a sheet over the document.
    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        .none
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        content.axis = .vertical
        content.spacing = 4
        content.translatesAutoresizingMaskIntoConstraints = false
        content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])

        let recent = Self.recent()
        if !recent.isEmpty {
            addSection("color_recent", recent.map { Swatch(hex: $0, name: $0) }, to: content)
        }

        pageSection.axis = .vertical
        pageSection.spacing = 4
        content.addArrangedSubview(pageSection)

        addSection("color_palette", Self.palette, to: content)

        if let noneLabel {
            content.addArrangedSubview(
                makeRow(noneLabel, symbol: "circle.slash") { [weak self] in self?.choose(.color(nil)) })
        }
        content.addArrangedSubview(
            makeRow(NSLocalizedString("color_custom", comment: ""), symbol: "paintpalette") { [weak self] in
                self?.choose(.customColor)
            })

        fitContent()
    }

    /// As tall as the sections, up to where the popover scrolls.
    private func fitContent() {
        let width = CGFloat(Self.columns) * Self.swatchSize + 24
        let height = content.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        preferredContentSize = CGSize(width: width, height: min(height, 520))
    }

    /// Adds the page's own colours, up to 32 of them, once the page has listed them.
    func showPageColors(_ hexes: [String]) {
        guard isViewLoaded, pageSection.arrangedSubviews.isEmpty else { return }

        var seen = Set<String>()
        let swatches = hexes.map { $0.lowercased() }.filter { seen.insert($0).inserted }.prefix(32)
        guard !swatches.isEmpty else { return }

        addSection("color_document", swatches.map { Swatch(hex: $0, name: $0) }, to: pageSection)
        fitContent()
    }

    private func addSection(_ title: String, _ swatches: [Swatch], to stack: UIStackView) {
        let label = UILabel()
        label.text = NSLocalizedString(title, comment: "")
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.accessibilityTraits = .header
        stack.addArrangedSubview(label)
        stack.setCustomSpacing(6, after: label)

        for start in stride(from: 0, to: swatches.count, by: Self.columns) {
            let row = UIStackView()
            row.axis = .horizontal
            for swatch in swatches[start..<min(start + Self.columns, swatches.count)] {
                row.addArrangedSubview(makeSwatch(swatch))
            }
            row.addArrangedSubview(UIView())
            stack.addArrangedSubview(row)
        }

        if let last = stack.arrangedSubviews.last {
            stack.setCustomSpacing(12, after: last)
        }
    }

    private func makeSwatch(_ swatch: Swatch) -> UIView {
        let button = UIButton(
            primaryAction: UIAction { [weak self] _ in self?.choose(.color(swatch.hex)) })
        button.accessibilityLabel = swatch.name

        let dot = UIView()
        dot.isUserInteractionEnabled = false
        dot.backgroundColor = UIColor(hex: swatch.hex)
        dot.layer.cornerRadius = 16
        dot.layer.borderWidth = 1
        dot.layer.borderColor = UIColor.separator.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.swatchSize),
            button.heightAnchor.constraint(equalToConstant: Self.swatchSize),
            dot.widthAnchor.constraint(equalToConstant: 32),
            dot.heightAnchor.constraint(equalToConstant: 32),
            dot.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])

        return button
    }

    private func makeRow(_ title: String, symbol: String, action: @escaping () -> Void) -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4)

        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.contentHorizontalAlignment = .leading

        return button
    }

    private func choose(_ choice: EditToolBar.Choice) {
        if case .color(let hex?) = choice {
            Self.remember(hex)
        }

        // after the popover is gone, as the system picker takes its place
        dismiss(animated: true) { [picked] in picked(choice) }
    }

    /// The colours picked last, newest first.
    static func recent() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    }

    static func remember(_ hex: String) {
        let hex = hex.lowercased()
        let recent = [hex] + Self.recent().filter { $0 != hex }
        UserDefaults.standard.set(Array(recent.prefix(recentCount)), forKey: recentKey)
    }

    /// Android's forty: eight hues, each from very light to very dark.
    static let palette: [Swatch] = {
        let hues: [(String, [String])] = [
            ("color_gray", ["#ffffff", "#bdbdbd", "#757575", "#424242", "#000000"]),
            ("color_red", ["#ffcdd2", "#ef9a9a", "#e53935", "#c62828", "#7f0000"]),
            ("color_orange", ["#ffe0b2", "#ffb74d", "#fb8c00", "#ef6c00", "#8a3800"]),
            ("color_yellow", ["#fff59d", "#ffee58", "#ffeb3b", "#c0a600", "#756500"]),
            ("color_green", ["#c5e1a5", "#a5d6a7", "#43a047", "#2e7d32", "#145218"]),
            ("color_blue", ["#b3e5fc", "#90caf9", "#1e88e5", "#1565c0", "#0d3773"]),
            ("color_purple", ["#e1bee7", "#ce93d8", "#8e24aa", "#6a1b9a", "#38006b"]),
            ("color_pink", ["#f8bbd0", "#f48fb1", "#d81b60", "#ad1457", "#6a0032"]),
        ]
        let shades = ["color_lightest", "color_light", "color_standard", "color_dark", "color_darkest"]

        return hues.flatMap { hue, hexes in
            hexes.enumerated().map { shade, hex in
                let name: String
                switch hex {
                case "#ffffff": name = NSLocalizedString("color_white", comment: "")
                case "#000000": name = NSLocalizedString("color_black", comment: "")
                default:
                    name = String(
                        format: NSLocalizedString(shades[shade], comment: ""), NSLocalizedString(hue, comment: ""))
                }

                return Swatch(hex: hex, name: name)
            }
        }
    }()
}
