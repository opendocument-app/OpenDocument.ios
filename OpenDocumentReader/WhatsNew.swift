import UIKit

/// Which release's What's new was seen. ``number`` is raised by hand, only for a release a user
/// would notice; a bug-fix release keeps it and shows nothing.
enum WhatsNew {

    static let number = 1

    private static let seenKey = "whats_new_seen"
    private static let hintedKey = "whats_new_hinted"

    /// At every launch, after the opened count: a new install has nothing to catch up on, and
    /// stores ``number``. An update from before this screen stored nothing, and is due.
    static func noteLaunch(defaults: UserDefaults = .standard) {
        if defaults.object(forKey: seenKey) == nil,
            defaults.integer(forKey: StoreReviewHelper.UserDefaultsKeys.APP_OPENED_COUNT) <= 1
        {
            markSeen(defaults: defaults)
        }
    }

    static func isDue(defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: seenKey) < number
    }

    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.set(number, forKey: seenKey)
    }

    /// Whether the hint over a document from another app is due: once per ``number``. The pages
    /// stay due after it, for a launch from the icon.
    static func isHintDue(defaults: UserDefaults = .standard) -> Bool {
        isDue(defaults: defaults) && defaults.integer(forKey: hintedKey) < number
    }

    static func markHinted(defaults: UserDefaults = .standard) {
        defaults.set(number, forKey: hintedKey)
    }
}

/// The pages after an update: one change each, Next in the same place on every page, and Done on
/// the last. No close and no skip, and a swipe down does not close it. Asked for, from Settings or
/// the hint over a document, the same pages come with a way back.
final class WhatsNewViewController: UIViewController {

    private struct Page {
        let title: String
        let body: String
        /// The glyphs the picture shows in a row, as on the screen they are about.
        let symbols: [String]
    }

    /// This release's changes, one page each. Written per release, with ``WhatsNew/number``.
    private static let pages = [
        Page(
            title: NSLocalizedString("whats_new_tools_title", comment: ""),
            body: NSLocalizedString("whats_new_tools_body", comment: ""),
            symbols: ["highlighter", "character", "bold", "italic", "underline", "textformat"]),
        Page(
            title: NSLocalizedString("whats_new_new_title", comment: ""),
            body: NSLocalizedString("whats_new_new_body", comment: ""),
            symbols: ["plus", "doc.text", "tablecells", "play.rectangle"]),
        Page(
            title: NSLocalizedString("menu_read_aloud", comment: ""),
            body: NSLocalizedString("whats_new_read_body", comment: ""),
            symbols: ["backward.end", "pause", "forward.end", "speaker.wave.2"]),
    ]

    private let onRequest: Bool
    private var page = 0

    private let art = UIStackView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let dots = UIPageControl()
    private let nextButton = UIButton(configuration: .filled())

    /// The pages by themselves after an update; `onRequest` shows them in a navigation controller,
    /// pushed or presented, with a way back.
    init(onRequest: Bool) {
        self.onRequest = onRequest

        super.init(nibName: nil, bundle: nil)

        title = NSLocalizedString("whats_new", comment: "")
        if !onRequest {
            modalPresentationStyle = .fullScreen
            isModalInPresentation = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    /// Shows the pages over `host` once they are due.
    static func presentIfDue(from host: UIViewController) {
        guard WhatsNew.isDue() else { return }

        host.present(WhatsNewViewController(onRequest: false), animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        StoreReviewHelper.deferredThisLaunch = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        // the screen's name, where no navigation bar says it
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .subheadline).withTraits(.traitBold)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true
        label.isHidden = onRequest

        art.axis = .horizontal
        art.spacing = 14
        art.alignment = .center
        let artPanel = UIView()
        artPanel.backgroundColor = .secondarySystemBackground
        artPanel.layer.cornerRadius = 20
        artPanel.isAccessibilityElement = false
        art.translatesAutoresizingMaskIntoConstraints = false
        artPanel.addSubview(art)

        titleLabel.font = .preferredFont(forTextStyle: .title1).withTraits(.traitBold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        bodyLabel.font = .preferredFont(forTextStyle: .body)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = .secondaryLabel
        bodyLabel.numberOfLines = 0

        dots.numberOfPages = Self.pages.count
        dots.currentPageIndicatorTintColor = view.tintColor
        dots.pageIndicatorTintColor = .tertiaryLabel
        dots.isUserInteractionEnabled = false

        nextButton.configuration?.cornerStyle = .large
        nextButton.configuration?.buttonSize = .large
        nextButton.addAction(UIAction { [weak self] _ in self?.nextTapped() }, for: .touchUpInside)

        let text = UIStackView(arrangedSubviews: [label, artPanel, titleLabel, bodyLabel])
        text.axis = .vertical
        text.spacing = 12
        text.setCustomSpacing(20, after: label)
        text.setCustomSpacing(24, after: artPanel)

        let scroll = UIScrollView()
        scroll.addSubview(text)
        let bottom = UIStackView(arrangedSubviews: [dots, nextButton])
        bottom.axis = .vertical
        bottom.spacing = 12
        for view in [scroll, text, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(scroll)
        view.addSubview(bottom)

        let margins = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -16),
            text.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            text.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            text.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            text.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),

            artPanel.heightAnchor.constraint(equalToConstant: 160),
            art.centerXAnchor.constraint(equalTo: artPanel.centerXAnchor),
            art.centerYAnchor.constraint(equalTo: artPanel.centerYAnchor),

            bottom.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])

        show(0)
    }

    private func show(_ index: Int) {
        page = index
        let change = Self.pages[index]

        for view in art.arrangedSubviews {
            view.removeFromSuperview()
        }
        for symbol in change.symbols {
            let glyph = UIImageView(
                image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .title1)))
            glyph.tintColor = .label
            art.addArrangedSubview(glyph)
        }

        titleLabel.text = change.title
        bodyLabel.text = change.body
        dots.currentPage = index
        dots.accessibilityValue = String(
            format: NSLocalizedString("whats_new_page", comment: ""), index + 1, Self.pages.count)

        let last = index == Self.pages.count - 1
        nextButton.configuration?.title = NSLocalizedString(last ? "whats_new_done" : "whats_new_next", comment: "")

        // VoiceOver starts the new page at its title
        UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
    }

    /// Next, or Done on the last page.
    func nextTapped() {
        if page < Self.pages.count - 1 {
            show(page + 1)

            return
        }

        WhatsNew.markSeen()
        if onRequest, navigationController?.viewControllers.first !== self {
            navigationController?.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    /// The pages over `host`, asked for: Close or Done goes back to it.
    static func presentOnRequest(from host: UIViewController) {
        let pages = WhatsNewViewController(onRequest: true)
        pages.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak pages] _ in pages?.dismiss(animated: true) })
        host.present(UINavigationController(rootViewController: pages), animated: true)
    }

    /// For the tests: the page shown, and what its button says.
    var pageState: (index: Int, title: String?, button: String?) {
        (page, titleLabel.text, nextButton.configuration?.title)
    }
}

extension UIFont {

    fileprivate func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
