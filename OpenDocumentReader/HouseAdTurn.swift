import Foundation

/// Which documents start with the house ad: the first banner of every fifth document a banner is
/// asked for. The count is kept on the device. The same rule as OpenDocument.droid's `HouseAdTurn`.
struct HouseAdTurn {

    /// The house ad takes the first banner of every fifth document.
    static let every = 5

    /// One banner's time, the rate the unit refreshes at.
    static let length: TimeInterval = 60

    private static let key = "houseAdDocuments"

    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private var endsAt: TimeInterval?
    private var pausedLeft: TimeInterval?

    init(
        defaults: UserDefaults = .standard,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.defaults = defaults
        self.clock = clock
    }

    mutating func pause() {
        guard let endsAt else { return }
        pausedLeft = max(0, endsAt - clock())
        self.endsAt = nil
    }

    /// Remaining foreground time; nil when no house banner is scheduled.
    mutating func resume() -> TimeInterval? {
        guard let pausedLeft else { return nil }
        self.pausedLeft = nil
        endsAt = clock() + pausedLeft
        return pausedLeft
    }

    mutating func end() {
        endsAt = nil
        pausedLeft = nil
    }

    /// A document counts where consent lets a banner be asked for.
    static func counts(bannerAllowed: Bool) -> Bool {
        bannerAllowed
    }

    /// Counts a document; true when it starts with the house ad's turn.
    mutating func documentOpened() -> Bool {
        let opened = defaults.integer(forKey: Self.key) + 1
        defaults.set(opened, forKey: Self.key)

        guard opened % Self.every == 0 else { return false }
        endsAt = clock() + Self.length
        pausedLeft = nil
        return true
    }
}
