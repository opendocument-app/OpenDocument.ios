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

    private static func remove() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }

        try FileManager.default.removeItem(at: file)
    }
}

/// A sheet to sign on with a finger or a pencil. Done hands over the strokes, and needs some.
final class SignatureViewController: UIViewController {

    private let onKeepingChange: () -> Void
    private let onDone: ([[Double]]) -> Void
    let pad = SignaturePad()

    init(onKeepingChange: @escaping () -> Void, onDone: @escaping ([[Double]]) -> Void) {
        self.onKeepingChange = onKeepingChange
        self.onDone = onDone

        super.init(nibName: nil, bundle: nil)

        title = NSLocalizedString("sign_title", comment: "")
        // a stroke downwards is no swipe to close
        isModalInPresentation = true
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .secondarySystemBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let done = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.onDone(self.pad.strokes)
            })
        let clear = UIBarButtonItem(
            title: NSLocalizedString("sign_clear", comment: ""),
            primaryAction: UIAction { [weak self] _ in self?.pad.clear() })
        navigationItem.rightBarButtonItems = [done, clear]

        pad.onChange = { [weak pad] in
            let isSigned = pad?.strokes.isEmpty == false
            done.isEnabled = isSigned
            clear.isEnabled = isSigned
        }
        pad.onChange?()

        pad.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pad)
        let keepingButton = makeKeepingButton()
        view.addSubview(keepingButton)
        let margins = view.layoutMarginsGuide
        // as wide as there is room, in the shape of a signature
        let width = pad.widthAnchor.constraint(equalTo: margins.widthAnchor)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width,
            pad.widthAnchor.constraint(lessThanOrEqualTo: margins.widthAnchor),
            pad.heightAnchor.constraint(equalTo: pad.widthAnchor, multiplier: 0.5),
            pad.centerXAnchor.constraint(equalTo: margins.centerXAnchor),
            pad.topAnchor.constraint(equalTo: margins.topAnchor, constant: 16),
            keepingButton.topAnchor.constraint(equalTo: pad.bottomAnchor, constant: 12),
            keepingButton.centerXAnchor.constraint(equalTo: margins.centerXAnchor),
            keepingButton.widthAnchor.constraint(lessThanOrEqualTo: margins.widthAnchor),
            keepingButton.bottomAnchor.constraint(lessThanOrEqualTo: margins.bottomAnchor, constant: -8),
        ])
    }

    /// Where the signature is kept. A choice counts at once, for one kept already too.
    private func makeKeepingButton() -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.titleAlignment = .center
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(
            options: .singleSelection,
            children: Signature.Keeping.allCases.map { keeping in
                UIAction(title: keeping.label, state: keeping == Signature.keeping ? .on : .off) {
                    [weak self] _ in self?.choose(keeping)
                }
            })
        button.showsMenuAsPrimaryAction = true
        button.changesSelectionAsPrimaryAction = true
        button.translatesAutoresizingMaskIntoConstraints = false
        // the pad gives way on a low screen
        button.setContentCompressionResistancePriority(.required, for: .vertical)

        return button
    }

    func choose(_ keeping: Signature.Keeping) {
        Signature.keeping = keeping
        onKeepingChange()
    }
}

/// White paper with a line to sign on, in the dark too.
final class SignaturePad: UIView {

    /// A stroke is added or all are gone.
    var onChange: (() -> Void)?

    /// Each `[x0, y0, x1, y1, …]`, downwards.
    private(set) var strokes: [[Double]] = []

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

    func begin(at point: CGPoint) {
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

        UIColor(hex: "#191c1e").setStroke()
        for stroke in strokes {
            let path = UIBezierPath()
            path.lineWidth = 3
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: CGPoint(x: stroke[0], y: stroke[1]))
            for index in stride(from: 2, to: stroke.count, by: 2) {
                path.addLine(to: CGPoint(x: stroke[index], y: stroke[index + 1]))
            }
            path.stroke()
        }
    }
}
