import UIKit

/// A line that says something without stopping the reader, with what to do about it.
final class NoticeBar: UIView {

    private let label = UILabel()
    private let buttons = UIStackView()
    private let row = UIStackView()

    var text: String? { label.text }
    private(set) var actions: [(title: String, run: () -> Void)] = []

    init() {
        super.init(frame: .zero)

        backgroundColor = .secondarySystemBackground
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttons.spacing = 24

        // in a column the buttons stay at the trailing edge
        let ending = UIStackView(arrangedSubviews: [UIView(), buttons])
        ending.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(label)
        row.addArrangedSubview(ending)
        row.axis = .vertical
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ text: String, actions: [(title: String, run: () -> Void)]) {
        label.text = text
        self.actions = actions
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, action) in actions.enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(action.title, for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: index == 0 ? .headline : .body)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.addAction(UIAction { [weak self] _ in self?.tap(index) }, for: .touchUpInside)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            buttons.addArrangedSubview(button)
        }
        isHidden = false
        UIAccessibility.post(notification: .layoutChanged, argument: label)
    }

    /// Runs the action at `index`. The line goes first.
    func tap(_ index: Int) {
        let action = actions[index]
        hide()
        action.run()
    }

    func hide() {
        isHidden = true
        actions = []
    }

    /// Side by side, or below each other where it is narrow.
    override func layoutSubviews() {
        let axis: NSLayoutConstraint.Axis = bounds.width < 560 ? .vertical : .horizontal
        if row.axis != axis { row.axis = axis }
        super.layoutSubviews()
    }
}
