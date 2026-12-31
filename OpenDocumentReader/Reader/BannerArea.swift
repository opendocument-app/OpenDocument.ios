import UIKit

/// The slot above the bar. An ad fills it, or the house ad where none loads; without either it takes
/// no room.
final class BannerArea {

    private let slot: UIView
    private let height: NSLayoutConstraint
    /// The height the storyboard gives it.
    private let shownHeight: CGFloat
    /// On top of the slot rather than in the layout chain, so nothing below it moves.
    private let houseAd = HouseAdView()
    private var ad: AdSlot?

    init(slot: UIView, height: NSLayoutConstraint, in view: UIView, onHouseAdTap: @escaping () -> Void) {
        self.slot = slot
        self.height = height
        shownHeight = height.constant

        houseAd.isHidden = true
        houseAd.translatesAutoresizingMaskIntoConstraints = false
        houseAd.onTap = onHouseAdTap
        view.addSubview(houseAd)
        NSLayoutConstraint.activate([
            houseAd.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            houseAd.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            houseAd.topAnchor.constraint(equalTo: slot.topAnchor),
            houseAd.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
        ])
    }

    /// Loads the banner, and asks for the consent in front of it where no answer is on file. Once: a
    /// second call has no effect.
    func start(from controller: UIViewController) {
        guard ad == nil else { return }

        let ad = AdSlot()
        take(ad)
        ad.start(in: slot, from: controller)
    }

    /// Gives the banner to `other` as it is.
    func handOver(to other: BannerArea, of controller: UIViewController) {
        guard let ad, other !== self, other.ad == nil else { return }

        self.ad = nil
        other.take(ad)
        ad.move(to: other.slot, from: controller)
        if !houseAd.isHidden { other.showHouseAd() }
        houseAd.isHidden = true
    }

    private func take(_ ad: AdSlot) {
        ad.onNoAd = { [weak self] in self?.showHouseAd() }
        ad.onAd = { [weak self] in self?.houseAd.isHidden = true }
        self.ad = ad
        slot.isHidden = false
        height.constant = shownHeight
    }

    private func showHouseAd() {
        houseAd.rotate()
        houseAd.isHidden = false

        AnalyticsManager.shared.report("house_ad_shown")
    }

    /// The banner's size follows the width of the slot.
    func resize() {
        ad?.resize()
    }

    /// The paid app and the pass have neither ad. One that waits to retry goes too.
    func remove() {
        ad = nil
        slot.subviews.forEach { $0.removeFromSuperview() }
        houseAd.isHidden = true
        slot.isHidden = true
        height.constant = 0
    }
}
