import GoogleMobileAds
import UIKit

/// The banner in the slot above the document, and the consent form in front of it. The controller
/// owns the slot and the house ad that fills it when nothing else does.
final class AdSlot: NSObject, BannerViewDelegate {

    /// Nothing filled the slot, so the house ad can have it.
    var onNoAd: (() -> Void)?

    /// An ad arrived after all - on a later document, or once the network came back.
    var onAd: (() -> Void)?

    private let bannerView = BannerView()
    private weak var host: UIViewController?

    /// The width the banner was last asked for at. Nil until consent settles and ``load()``
    /// makes the first request.
    private var requestedWidth: CGFloat?

    /// Whether a banner has ever filled.
    private var hasAd = false

    /// The pending ask for a slot that did not fill.
    private var retry: DispatchWorkItem?

    private var retryDelay = AdSlot.firstRetryDelay

    /// Asks for the first banner once the house ad's turn is over.
    private var houseTurnEnd: DispatchWorkItem?
    private var houseTurn = HouseAdTurn()

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(pauseHouseTurn), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resumeHouseTurn), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func pauseHouseTurn() {
        houseTurnEnd?.cancel()
        houseTurn.pause()
    }

    @objc private func resumeHouseTurn() {
        if let remaining = houseTurn.resume() {
            scheduleHouseTurnEnd(after: remaining)
        }
    }

    private func scheduleHouseTurnEnd(after delay: TimeInterval) {
        houseTurnEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.houseTurn.end()
            self.load()
        }
        houseTurnEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 10s, 20s, 40s, then the 60s the unit refreshes at. Not shorter: the sdk throttles a burst
    /// of failed requests itself.
    private static let firstRetryDelay: TimeInterval = 10
    private static let maxRetryDelay: TimeInterval = 60

    deinit {
        retry?.cancel()
        houseTurnEnd?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    /// Puts the banner in `slot` and gathers consent. Once per controller: the form is modal, so a
    /// second call on reappearance would bring it back.
    func start(in slot: UIView, from viewController: UIViewController) {
        host = viewController

        attach(to: slot)

        bannerView.delegate = self
        bannerView.adUnitID = "ca-app-pub-8161473686436957/8123543897"
        bannerView.rootViewController = viewController

        ConsentManager.manager.gatherConsentAndTracking(from: viewController) { [weak self] canRequestAds in
            guard let self else { return }

            // a document counts for the house ad only where a banner may be asked for
            guard canRequestAds else {
                self.reportNoAd()
                return
            }

            guard self.houseTurn.documentOpened() else {
                self.load()
                return
            }

            // its turn lasts one banner; then a banner shows once one fills
            self.reportNoAd()

            if UIApplication.shared.applicationState != .active {
                self.houseTurn.pause()
            } else {
                self.scheduleHouseTurnEnd(after: HouseAdTurn.length)
            }
        }
    }

    /// Takes the banner along to the slot of another reader, without asking for a new one.
    func move(to slot: UIView, from viewController: UIViewController) {
        host = viewController
        bannerView.rootViewController = viewController
        bannerView.removeFromSuperview()
        attach(to: slot)
    }

    private func attach(to slot: UIView) {
        bannerView.translatesAutoresizingMaskIntoConstraints = false

        slot.addSubview(bannerView)

        // centred rather than pinned: the banner sizes itself from adSize
        NSLayoutConstraint.activate([
            bannerView.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            bannerView.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
        ])
    }

    /// Asks for a banner sized to the slot as it is now: an anchored adaptive banner keeps the
    /// shape it was requested at. Never the first request - that one waits for consent.
    func resize() {
        guard requestedWidth != nil else { return }

        load()
    }

    private func load() {
        guard Features.showsAds, let view = host?.view else { return }

        let width = view.frame.inset(by: view.safeAreaInsets).size.width

        // a transition that left the width alone needs no new ad
        guard width > 0, width != requestedWidth else { return }
        requestedWidth = width

        bannerView.adSize = currentOrientationAnchoredAdaptiveBanner(width: width)

        retry?.cancel()
        retryDelay = AdSlot.firstRetryDelay

        bannerView.load(Request())
    }

    /// Retry unfilled banners, scheduling the next attempt before sending this request.
    private func scheduleRetry() {
        retry?.cancel()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }

            self.retryDelay = min(self.retryDelay * 2, AdSlot.maxRetryDelay)
            self.scheduleRetry()

            self.bannerView.load(Request())
        }

        retry = work

        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: work)
    }

    private func reportNoAd() {
        bannerView.isHidden = true

        onNoAd?()
    }

    func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
        CrashManager.shared.log("ad failed to load: \(error.localizedDescription)")

        // the sdk keeps refreshing an ad that is up; only an empty slot needs asking
        guard !hasAd else { return }

        reportNoAd()
        scheduleRetry()
    }

    func bannerViewDidReceiveAd(_ bannerView: BannerView) {
        retry?.cancel()
        retryDelay = AdSlot.firstRetryDelay
        hasAd = true

        bannerView.isHidden = false

        onAd?()
    }
}
