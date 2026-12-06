import StoreKit
import UIKit

/// Offers the yearly pass, with the Pro app beside it for a single payment. Lite only. From the
/// gate, `featureMessage` says what the user just tried; nil from every other way in. The Pro
/// trial's start and end screens are built the same way.
final class PassViewController: UIViewController, UIAdaptivePresentationControllerDelegate,
    SKStoreProductViewControllerDelegate
{

    /// What the user just tried, from the gate. Also the name analytics reports it under.
    struct Feature {
        let name: String
        let message: String
    }

    /// What the sheet is for.
    enum Mode {
        /// The pass, from the gate with what the user tried, or from "Support the app".
        case offer(Feature?)
        /// The Pro trial has started. Shown once; a swipe closes it too.
        case trialStart
        /// The Pro trial is over. No "Not now": it stays until one of its answers is picked.
        case trialEnd
    }

    private let mode: Mode

    private var feature: Feature? {
        if case .offer(let feature) = mode {
            return feature
        }

        return nil
    }

    /// After the sheet is gone: open the Pro app on the App Store.
    var onGetPro: (() -> Void)?

    /// After the end screen is gone: the user picked ads.
    var onChooseAds: (() -> Void)?

    private let subscribeButton = UIButton(type: .system)
    private let restoreButton = UIButton(type: .system)

    init(mode: Mode) {
        self.mode = mode

        super.init(nibName: nil, bundle: nil)

        modalPresentationStyle = .pageSheet
        sheetPresentationController?.prefersGrabberVisible = true

        switch mode {
        case .offer:
            sheetPresentationController?.detents = [.medium(), .large()]
        case .trialStart:
            sheetPresentationController?.detents = [.medium()]
            // a swipe counts as seen, like "Got it"
            presentationController?.delegate = self
        case .trialEnd:
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = false
            // neither a swipe nor a tap outside closes it
            isModalInPresentation = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows the sheet over `host`, and reports it the way OpenDocument.droid does.
    static func present(from host: UIViewController, feature: Feature?, onGetPro: @escaping () -> Void) {
        if let feature {
            AnalyticsManager.shared.report("pro_gate_shown", parameters: ["feature": feature.name])
        } else {
            AnalyticsManager.shared.report("pass_shown")
        }

        let sheet = PassViewController(mode: .offer(feature))
        sheet.onGetPro = onGetPro

        host.present(sheet, animated: true)
    }

    /// The Pro trial's start screen over `host`.
    static func presentTrialStart(from host: UIViewController) {
        host.present(PassViewController(mode: .trialStart), animated: true)
    }

    /// The Pro trial's end screen over `host`.
    static func presentTrialEnd(from host: UIViewController, onChooseAds: @escaping () -> Void) {
        Trial.shared.reportEndShown()

        let sheet = PassViewController(mode: .trialEnd)
        sheet.onChooseAds = onChooseAds

        host.present(sheet, animated: true)
    }

    /// Whether this is one of the trial's screens, which go if the user turns out to hold Pro.
    var isTrialScreen: Bool {
        switch mode {
        case .trialStart, .trialEnd: return true
        case .offer: return false
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        var rows: [UIView]
        switch mode {
        case .offer:
            rows = offerRows()
        case .trialStart:
            rows = trialStartRows()
        case .trialEnd:
            rows = trialEndRows()
        }

        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(4, after: subscribeButton)
        if let adsButton {
            stack.setCustomSpacing(4, after: adsButton)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -24),
        ])

        if case .trialStart = mode {
            return
        }

        // the button is up from the start, and shows the price once the App Store gives one
        Task { [weak self] in
            guard let product = await Pass.shared.loadProduct(), let self else { return }

            self.subscribeButton.configuration?.title = String(
                format: NSLocalizedString("pass_buy", comment: ""), product.displayPrice)
        }
    }

    private var adsButton: UIButton?

    private func header(_ text: String) -> UILabel {
        let titleLabel = label(text, font: .preferredFont(forTextStyle: .title2).bold, color: .label)
        titleLabel.accessibilityTraits = .header

        return titleLabel
    }

    private func body(_ text: String, color: UIColor = .label) -> UILabel {
        label(text, font: .preferredFont(forTextStyle: .body), color: color)
    }

    private static var privacyLine: String {
        NSLocalizedString(
            "trial_privacy",
            value: "What you read and edit is not tracked. Your documents never leave your device.",
            comment: "")
    }

    /// The pass. During the trial the title is the counter, and a line says what subscribing keeps.
    private func offerRows() -> [UIView] {
        let trialDays = Trial.shared.daysLeft

        let heading: String
        if feature != nil {
            heading = NSLocalizedString("pro_feature_title", comment: "")
        } else if let trialDays {
            heading = Trial.counter(days: trialDays)
        } else {
            heading = NSLocalizedString("pass_title", comment: "")
        }

        var rows: [UIView] = [header(heading)]
        if let feature {
            rows.append(body(feature.message))
        }
        if trialDays != nil {
            rows.append(
                body(
                    NSLocalizedString(
                        "trial_pass_line", value: "Subscribe now to keep Pro after the trial. Your year starts today.",
                        comment: "")))
        }

        var notNow = UIButton.Configuration.plain()
        notNow.title = NSLocalizedString("not_now", comment: "")
        let notNowButton = UIButton(configuration: notNow)
        notNowButton.addTarget(self, action: #selector(notNowTapped), for: .touchUpInside)

        rows.append(body(NSLocalizedString("pass_why", comment: ""), color: .secondaryLabel))
        rows += buyRows()
        rows += [notNowButton, linkRow()]

        return rows
    }

    /// What the trial gives, and that the app stays free after it.
    private func trialStartRows() -> [UIView] {
        var gotIt = UIButton.Configuration.filled()
        gotIt.title = NSLocalizedString("trial_got_it", value: "Got it", comment: "")
        gotIt.buttonSize = .large
        let gotItButton = UIButton(configuration: gotIt)
        gotItButton.addTarget(self, action: #selector(gotItTapped), for: .touchUpInside)

        return [
            header(NSLocalizedString("trial_start_title", value: "7 days of Pro, free", comment: "")),
            body(
                NSLocalizedString(
                    "trial_start_body", value: "All editing tools and no ads for 7 days. No payment, no sign-up.",
                    comment: "")),
            body(
                NSLocalizedString(
                    "trial_start_after",
                    value: "After that the app stays free. Ads or a purchase pay for its development.", comment: "")),
            body(Self.privacyLine, color: .secondaryLabel),
            gotItButton,
        ]
    }

    /// The purchase sheet with "Support us with ads" in place of "Not now".
    private func trialEndRows() -> [UIView] {
        var ads = UIButton.Configuration.bordered()
        ads.title = NSLocalizedString("trial_choose_ads", value: "Support us with ads", comment: "")
        ads.buttonSize = .large
        let button = UIButton(configuration: ads)
        button.addTarget(self, action: #selector(chooseAdsTapped), for: .touchUpInside)
        adsButton = button

        return [
            header(NSLocalizedString("trial_end_title", value: "Your Pro trial is over", comment: "")),
            body(
                NSLocalizedString(
                    "trial_end_body", value: "The app stays free. Ads or a purchase pay for its development.",
                    comment: "")),
            body(Self.privacyLine, color: .secondaryLabel),
        ] + buyRows() + [
            button,
            label(
                NSLocalizedString(
                    "trial_ads_note",
                    value:
                        "Free. One small banner, never full screen. Ads come from Google and its partners, who may ask for your consent next.",
                    comment: ""),
                font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel, centered: true),
            linkRow(),
        ]
    }

    /// Subscribe with its terms, and the Pro app for a single payment.
    private func buyRows() -> [UIView] {
        var subscribe = UIButton.Configuration.filled()
        subscribe.title = NSLocalizedString("pass_buy_no_price", comment: "")
        subscribe.buttonSize = .large
        subscribeButton.configuration = subscribe
        subscribeButton.addTarget(self, action: #selector(subscribeTapped), for: .touchUpInside)

        var pro = UIButton.Configuration.bordered()
        pro.title = NSLocalizedString("pass_get_pro", comment: "")
        pro.buttonSize = .large
        let proButton = UIButton(configuration: pro)
        proButton.addTarget(self, action: #selector(getProTapped), for: .touchUpInside)

        return [
            subscribeButton,
            label(
                NSLocalizedString("pass_terms", comment: ""), font: .preferredFont(forTextStyle: .footnote),
                color: .secondaryLabel, centered: true),
            proButton,
        ]
    }

    /// The App Store asks for these next to a subscription.
    private func linkRow() -> UIView {
        restoreButton.configuration = smallLink(NSLocalizedString("pass_restore", comment: ""))
        restoreButton.addTarget(self, action: #selector(restoreTapped), for: .touchUpInside)
        let termsButton = UIButton(configuration: smallLink(NSLocalizedString("pass_terms_of_use", comment: "")))
        termsButton.addTarget(self, action: #selector(termsTapped), for: .touchUpInside)
        let privacyButton = UIButton(configuration: smallLink(NSLocalizedString("pass_privacy_policy", comment: "")))
        privacyButton.addTarget(self, action: #selector(privacyTapped), for: .touchUpInside)

        let links = UIStackView(arrangedSubviews: [restoreButton, termsButton, privacyButton])
        links.axis = .horizontal
        links.distribution = .equalCentering

        return links
    }

    private func label(_ text: String, font: UIFont, color: UIColor, centered: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = centered ? .center : .natural

        return label
    }

    private func smallLink(_ title: String) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.buttonSize = .mini
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .caption1)

            return attributes
        }

        return configuration
    }

    // MARK: - actions

    private func reportGateTapped() {
        // the gate's purchase, under the name OpenDocument.droid reports it
        if let feature {
            AnalyticsManager.shared.report("pro_gate_tapped", parameters: ["feature": feature.name])
        }
    }

    @objc private func subscribeTapped() {
        AnalyticsManager.shared.report("pass_tapped", parameters: ["feature": feature?.name ?? "none"])
        reportGateTapped()

        subscribeButton.configuration?.showsActivityIndicator = true
        subscribeButton.isEnabled = false

        // the trial's end screen waits until the App Store has answered on this purchase
        Trial.shared.purchaseStarted()

        Task { [weak self] in
            let outcome = await Pass.shared.purchase()

            if outcome == .pending {
                Trial.shared.purchasePending()
            } else {
                Trial.shared.purchaseEnded()
            }

            guard let self else { return }

            self.subscribeButton.configuration?.showsActivityIndicator = false
            self.subscribeButton.isEnabled = true

            switch outcome {
            case .unlocked:
                // the screen below says thank you, see Pass.didUnlock. A trial screen may be gone
                // already: the pass answers it
                if self.presentingViewController != nil, !self.isBeingDismissed {
                    self.dismiss(animated: true)
                }
            case .notNow:
                break
            case .pending:
                // the end screen waits for the approval, and the app is usable meanwhile
                if case .trialEnd = self.mode {
                    self.dismiss(animated: true)
                }
            case .unavailable:
                self.say(NSLocalizedString("pass_unavailable", comment: ""))
            }
        }
    }

    @objc private func getProTapped() {
        reportGateTapped()

        // the end screen stays under the Pro app's page: it is not answered by a look at it
        if case .trialEnd = mode {
            showProApp()

            return
        }

        let onGetPro = self.onGetPro
        dismiss(animated: true) {
            onGetPro?()
        }
    }

    /// The Pro app's page over the end screen, up at once so nothing else can be tapped while it
    /// loads. If it does not load, it goes and the end screen is there.
    private func showProApp() {
        AnalyticsManager.shared.report(AnalyticsConstants.eventAddToCart)

        let store = SKStoreProductViewController()
        store.delegate = self
        present(store, animated: true)

        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: Constants.proAppStoreId]) {
            loaded, error in
            if let error {
                CrashManager.shared.log(error)
            }

            guard !loaded else { return }

            DispatchQueue.main.async {
                store.dismiss(animated: true)
            }
        }
    }

    func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
        viewController.dismiss(animated: true)
    }

    @objc private func notNowTapped() {
        dismiss(animated: true)
    }

    @objc private func gotItTapped() {
        Trial.shared.setIntroShown()

        dismiss(animated: true)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        Trial.shared.setIntroShown()
    }

    @objc private func chooseAdsTapped() {
        AnalyticsManager.shared.report("trial_chose_ads")

        let onChooseAds = self.onChooseAds
        dismiss(animated: true) {
            onChooseAds?()
        }
    }

    @objc private func restoreTapped() {
        AnalyticsManager.shared.report("pass_restore_tapped")

        restoreButton.isEnabled = false

        Task { [weak self] in
            let restored = await Pass.shared.restore()

            guard let self else { return }

            self.restoreButton.isEnabled = true

            if restored {
                // the screen below says that the purchase is restored, see Pass.didUnlock
                self.dismiss(animated: true)
            } else {
                self.say(NSLocalizedString("pass_nothing_to_restore", comment: ""))
            }
        }
    }

    @objc private func termsTapped() {
        open("https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")
    }

    @objc private func privacyTapped() {
        open("https://opendocument.app/privacy")
    }

    private func open(_ address: String) {
        guard let url = URL(string: address) else { return }

        UIApplication.shared.open(url)
    }

    private func say(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default))

        present(alert, animated: true)
    }
}

extension UIFont {
    fileprivate var bold: UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }

        return UIFont(descriptor: descriptor, size: 0)
    }
}
