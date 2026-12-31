import UIKit

/// The reader's signature: strokes of `x, y` pairs, as the page's stamp takes them. The reader
/// chooses whether it is kept; a kept one is in a file that is locked with the device.
enum Signature {

    enum Keeping: String, CaseIterable {
        case documentOnly, device, backups

        var label: String {
            switch self {
            case .documentOnly: return NSLocalizedString("sign_keep_document", comment: "")
            case .device: return NSLocalizedString("sign_keep_device", comment: "")
            case .backups: return NSLocalizedString("sign_keep_backups", comment: "")
            }
        }
    }

    static let keepingKey = "signature_keeping"

    /// The pen's blue on all four platforms, so a signature on a printout looks signed.
    static let ink = "#0d3773"

    /// On this device alone unless the reader says otherwise.
    static var keeping: Keeping {
        get { UserDefaults.standard.string(forKey: keepingKey).flatMap(Keeping.init) ?? .device }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: keepingKey) }
    }

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("signature.json")
    }

    static func load() -> [[Double]]? {
        guard let data = try? Data(contentsOf: file),
            let strokes = try? JSONDecoder().decode([[Double]].self, from: data), !strokes.isEmpty
        else { return nil }

        return strokes
    }

    /// Keeps `strokes` as ``keeping`` says, in place of the one before. When that fails none is kept:
    /// neither the replaced one nor one that backups would take against the reader's choice.
    static func save(_ strokes: [[Double]]) throws {
        guard keeping != .documentOnly else {
            try remove()

            return
        }

        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(strokes).write(to: file, options: [.atomic, .completeFileProtection])

            // each write makes a new file, which backups take
            var values = URLResourceValues()
            values.isExcludedFromBackup = keeping != .backups
            var file = file
            try file.setResourceValues(values)
        } catch {
            try? remove()

            throw error
        }
    }

    /// A new choice for the kept signature: it moves, or goes when it is for one document only.
    static func keep(as choice: Keeping) throws {
        keeping = choice
        if let strokes = load() {
            try save(strokes)
        }
    }

    /// Forgets the kept signature. The ones placed in PDFs are part of those files.
    static func remove() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }

        try FileManager.default.removeItem(at: file)
    }
}

/// A sheet to sign on with a finger or a pencil. Done hands over the strokes, and needs some. On a
/// phone the pad also fills the screen, by turning the phone sideways or with its corner button.
final class SignatureViewController: UIViewController {

    /// The sheet a full-screen pad came from, and whether turning the phone opened it.
    private struct Sheet {
        weak var controller: SignatureViewController?
        let byTurning: Bool
    }

    private let onKeepingChange: () -> Void
    private let onDone: ([[Double]]) -> Void
    private let sheet: Sheet?
    let pad = SignaturePad()
    private let keepingButton = UIButton(configuration: .plain())

    convenience init(onKeepingChange: @escaping () -> Void, onDone: @escaping ([[Double]]) -> Void) {
        self.init(onKeepingChange: onKeepingChange, onDone: onDone, sheet: nil)
    }

    private init(
        onKeepingChange: @escaping () -> Void, onDone: @escaping ([[Double]]) -> Void, sheet: Sheet?
    ) {
        self.onKeepingChange = onKeepingChange
        self.onDone = onDone
        self.sheet = sheet

        super.init(nibName: nil, bundle: nil)

        title = NSLocalizedString("sign_title", comment: "")
        // a stroke downwards is no swipe to close
        isModalInPresentation = true
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    var isFullScreen: Bool { sheet != nil }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .secondarySystemBackground

        let done = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.onDone(self.pad.strokes)
            })
        let clearAction = UIAction(title: NSLocalizedString("sign_clear", comment: "")) { [weak self] _ in
            self?.pad.clear()
        }
        // full screen, Clear sits with the keep menu at the bottom, within reach
        let clearButton = UIButton(configuration: .plain(), primaryAction: clearAction)
        let clearItem = UIBarButtonItem(primaryAction: clearAction)
        if isFullScreen {
            navigationItem.rightBarButtonItem = done
        } else {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            navigationItem.rightBarButtonItems = [done, clearItem]
        }

        pad.onChange = { [weak pad] in
            let isSigned = pad?.strokes.isEmpty == false
            done.isEnabled = isSigned
            clearItem.isEnabled = isSigned
            clearButton.isEnabled = isSigned
        }
        pad.onChange?()

        setUpKeepingButton()
        let note = UILabel()
        note.text = NSLocalizedString("sign_ink", comment: "")
        note.font = .preferredFont(forTextStyle: .footnote)
        note.adjustsFontForContentSizeCategory = true
        note.textColor = .secondaryLabel
        note.textAlignment = .center
        note.numberOfLines = 0

        let below = UIStackView(arrangedSubviews: isFullScreen ? [clearButton, keepingButton] : [keepingButton])
        below.spacing = 8
        let footer = UIStackView(arrangedSubviews: [below, note])
        footer.axis = .vertical
        footer.alignment = .center
        footer.spacing = 4

        for subview in [pad, footer] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        // the pad gives way on a low screen
        footer.setContentCompressionResistancePriority(.required, for: .vertical)
        let margins = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            pad.centerXAnchor.constraint(equalTo: margins.centerXAnchor),
            pad.widthAnchor.constraint(lessThanOrEqualTo: margins.widthAnchor),
            footer.topAnchor.constraint(equalTo: pad.bottomAnchor, constant: 12),
            footer.centerXAnchor.constraint(equalTo: margins.centerXAnchor),
            footer.widthAnchor.constraint(lessThanOrEqualTo: margins.widthAnchor),
            footer.bottomAnchor.constraint(lessThanOrEqualTo: margins.bottomAnchor, constant: -8),
        ])
        if isFullScreen {
            // the whole screen is the pad
            NSLayoutConstraint.activate([
                pad.widthAnchor.constraint(equalTo: margins.widthAnchor),
                pad.topAnchor.constraint(equalTo: margins.topAnchor, constant: 8),
                footer.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -8),
            ])
        } else {
            // as wide as there is room, in the shape of a signature
            let width = pad.widthAnchor.constraint(equalTo: margins.widthAnchor)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                width,
                pad.heightAnchor.constraint(equalTo: pad.widthAnchor, multiplier: 0.5),
                pad.topAnchor.constraint(equalTo: margins.topAnchor, constant: 16),
            ])
        }

        // tablets have room in the sheet
        if traitCollection.userInterfaceIdiom == .phone {
            addCornerButton()
        }
    }

    private var hasAppeared = false

    /// A phone held sideways already gets the full screen at once.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        defer { hasAppeared = true }
        if !hasAppeared, traitCollection.userInterfaceIdiom == .phone,
            view.window?.windowScene?.interfaceOrientation.isLandscape == true
        {
            openFullScreen(byTurning: true)
        }
    }

    /// Where the signature is kept. A choice counts at once, for one kept already too.
    private func setUpKeepingButton() {
        keepingButton.configuration?.titleAlignment = .center
        keepingButton.showsMenuAsPrimaryAction = true
        keepingButton.changesSelectionAsPrimaryAction = true
        showKeeping()
    }

    /// The choice as it is now, which the other pad may have changed.
    private func showKeeping() {
        keepingButton.menu = UIMenu(
            options: .singleSelection,
            children: Signature.Keeping.allCases.map { keeping in
                UIAction(title: keeping.label, state: keeping == Signature.keeping ? .on : .off) {
                    [weak self] _ in self?.choose(keeping)
                }
            })
    }

    func choose(_ keeping: Signature.Keeping) {
        Signature.keeping = keeping
        onKeepingChange()
    }

    /// In the pad's top corner: to full screen, and back.
    private func addCornerButton() {
        let symbol = isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        let button = UIButton(
            configuration: .plain(),
            primaryAction: UIAction(image: UIImage(systemName: symbol)) { [weak self] _ in
                guard let self else { return }
                if self.isFullScreen {
                    self.backToSheet()
                } else {
                    self.openFullScreen(byTurning: false)
                }
            })
        button.tintColor = .systemGray
        button.accessibilityLabel = NSLocalizedString("menu_fullscreen", comment: "")
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: pad.topAnchor, constant: 4),
            button.trailingAnchor.constraint(equalTo: pad.trailingAnchor, constant: -4),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    func openFullScreen(byTurning: Bool) {
        guard !isFullScreen, presentedViewController == nil else { return }

        let full = SignatureViewController(
            onKeepingChange: onKeepingChange, onDone: onDone, sheet: Sheet(controller: self, byTurning: byTurning))
        full.pad.take(pad.strokes, drawnIn: pad.bounds.size)
        let navigation = UINavigationController(rootViewController: full)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    /// The sheet again, with what was drawn here.
    func backToSheet() {
        guard let controller = sheet?.controller else { return }

        controller.pad.take(pad.strokes, drawnIn: pad.bounds.size)
        controller.showKeeping()
        dismiss(animated: true)
    }

    /// Sideways, a phone's pad fills the screen. Turned back, the sheet returns, if turning opened it.
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        guard traitCollection.userInterfaceIdiom == .phone else { return }

        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self, let scene = self.view.window?.windowScene else { return }

            if self.isFullScreen {
                if self.sheet?.byTurning == true, scene.interfaceOrientation.isPortrait {
                    self.backToSheet()
                }
            } else if scene.interfaceOrientation.isLandscape {
                self.openFullScreen(byTurning: true)
            }
        }
    }
}

/// White paper with a line to sign on, in the dark too. A drawing keeps its shape and its place on
/// the line when the pad changes size.
final class SignaturePad: UIView {

    /// A stroke is added or all are gone.
    var onChange: (() -> Void)?

    /// Each `[x0, y0, x1, y1, …]`, downwards.
    private(set) var strokes: [[Double]] = []

    /// The size the strokes are drawn for.
    private var strokesSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .white
        layer.cornerRadius = 12
        clipsToBounds = true
        isMultipleTouchEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = NSLocalizedString("sign_title", comment: "")
        // VoiceOver hands the finger through, or nothing could be drawn
        accessibilityTraits = .allowsDirectInteraction
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    func clear() {
        strokes = []
        setNeedsDisplay()
        onChange?()
    }

    /// What another pad of `size` holds, fitted into this one.
    func take(_ strokes: [[Double]], drawnIn size: CGSize) {
        self.strokes = strokes
        strokesSize = size
        fit()
        setNeedsDisplay()
        onChange?()
    }

    func begin(at point: CGPoint) {
        fit()
        // a tap leaves a dot
        strokes.append([point.x, point.y, point.x, point.y])
        setNeedsDisplay()
        onChange?()
    }

    func move(to point: CGPoint) {
        guard !strokes.isEmpty else { return }

        strokes[strokes.count - 1] += [point.x, point.y]
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        fit()
    }

    /// How wide the largest area in the shape of the sheet's pad is: what a drawing scales by, so
    /// that it comes back from another pad as it went.
    private static func band(_ size: CGSize) -> CGFloat {
        min(size.width, size.height * 2)
    }

    /// Scales the strokes to the pad as it is now, about the middle of the line.
    private func fit() {
        let size = bounds.size
        guard size.width > 0, size.height > 0, size != strokesSize else { return }
        defer { strokesSize = size }
        guard strokesSize.width > 0, strokesSize.height > 0 else { return }

        let old = strokesSize
        let scale = Self.band(size) / Self.band(old)
        strokes = strokes.map { stroke in
            stroke.indices.map { index in
                index % 2 == 0
                    ? (stroke[index] - old.width / 2) * scale + size.width / 2
                    : (stroke[index] - old.height * 0.75) * scale + size.height * 0.75
            }
        }
        setNeedsDisplay()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.first.map { begin(at: $0.location(in: self)) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }

        // the points between two frames, which keep a quick curve round
        for touch in event?.coalescedTouches(for: touch) ?? [touch] {
            move(to: touch.location(in: self))
        }
    }

    override func draw(_ rect: CGRect) {
        UIColor(white: 0.8, alpha: 1).setStroke()
        let line = UIBezierPath()
        line.move(to: CGPoint(x: 20, y: bounds.height * 0.75))
        line.addLine(to: CGPoint(x: bounds.width - 20, y: bounds.height * 0.75))
        line.stroke()

        SignatureView.stroke(strokes, lineWidth: 3)
    }
}

/// A kept signature to look at, fitted into the view.
final class SignatureView: UIView {

    var strokes: [[Double]] = [] {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .white
        layer.cornerRadius = 12
        clipsToBounds = true
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = NSLocalizedString("mark_sign", comment: "")
        accessibilityTraits = .image
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func draw(_ rect: CGRect) {
        let xs = strokes.flatMap { stroke in stride(from: 0, to: stroke.count, by: 2).map { stroke[$0] } }
        let ys = strokes.flatMap { stroke in stride(from: 1, to: stroke.count, by: 2).map { stroke[$0] } }
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return }

        let room = bounds.insetBy(dx: 16, dy: 16)
        let scale = min(room.width / max(right - left, 1), room.height / max(bottom - top, 1))
        let offset = CGPoint(
            x: room.midX - (left + right) / 2 * scale, y: room.midY - (top + bottom) / 2 * scale)
        let fitted = strokes.map { stroke in
            stroke.indices.map { $0 % 2 == 0 ? stroke[$0] * scale + offset.x : stroke[$0] * scale + offset.y }
        }
        Self.stroke(fitted, lineWidth: 3)
    }

    /// Draws `strokes` in the signature's ink.
    static func stroke(_ strokes: [[Double]], lineWidth: CGFloat) {
        UIColor(hex: Signature.ink).setStroke()
        for stroke in strokes where stroke.count >= 2 {
            let path = UIBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: CGPoint(x: stroke[0], y: stroke[1]))
            for index in stride(from: 2, to: stroke.count - 1, by: 2) {
                path.addLine(to: CGPoint(x: stroke[index], y: stroke[index + 1]))
            }
            path.stroke()
        }
    }
}
