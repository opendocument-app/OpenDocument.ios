import Foundation

/// What this build links, asked by name rather than by bundle id.
enum Features {

    /// The ad banner and the consent form in front of it: Lite only.
    static var withAds: Bool { LINKS_ADS }

    /// Whether a document shows the ad banner: Lite, until the yearly pass is active, and not
    /// during the Pro trial or before its end screen is answered.
    static var showsAds: Bool { withAds && !Pass.shared.isActive && !Trial.shared.holdsAds }

    /// Formatting, paragraph changes and pdf marks: Pro, or Lite with the yearly pass or during the
    /// Pro trial. The Lite edit screenshot turns them off, because it is taken from the Pro build.
    static var advancedEditing: Bool {
        (ADVANCED_EDITING || Pass.shared.isActive || Trial.shared.unlocksPro) && ScreenshotMode.screen != .editLite
    }
}
