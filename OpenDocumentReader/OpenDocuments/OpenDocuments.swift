import Foundation

/// Which documents are open and which of them are shown, remembered over the next start. Knows
/// nothing of how they are on screen.
final class OpenDocuments {

    /// In the order they were opened, which is the order of the tabs.
    private(set) var all: [OpenDocument]
    private(set) var front: OpenDocument?
    /// On screen from left to right: the front one, and in a wide window maybe a second one.
    private(set) var shown: [OpenDocument] = []

    private let store: URL?

    /// Remembers them in `store`, or nowhere without one.
    init(store: URL?) {
        self.store = store
        all = Self.load(from: store)
    }

    var isSideBySide: Bool { shown.count == 2 }

    func isShown(_ document: OpenDocument) -> Bool {
        shown.contains { $0 === document }
    }

    func document(at url: URL) -> OpenDocument? {
        let key = ReadingPositions.key(of: url)
        all.forEach { $0.findFile() }

        return all.first { $0.key == key }
    }

    /// The one seen last before the one in front.
    var previous: OpenDocument? {
        all.filter { $0 !== front }.max { $0.lastSeen < $1.lastSeen }
    }

    /// The tab after the one in front; nil where there is no other.
    var next: OpenDocument? {
        guard let front, let index = all.firstIndex(where: { $0 === front }), all.count > 1 else { return nil }

        return all[(index + 1) % all.count]
    }

    /// Those that hold a reader nobody sees, the one seen last first.
    var loadedButHidden: [OpenDocument] {
        all.filter { $0.reader != nil && !isShown($0) }.sorted { $0.lastSeen > $1.lastSeen }
    }

    // MARK: - changes

    func add(_ document: OpenDocument) {
        all.append(document)
    }

    /// In its own half, or in place of the one that was in front.
    func bringToFront(_ document: OpenDocument) {
        if !isShown(document) {
            if let place = shown.firstIndex(where: { $0 === front }) {
                shown[place] = document
            } else {
                shown = [document]
            }
        }
        front = document
    }

    func show(_ first: OpenDocument, beside second: OpenDocument) {
        shown = [first, second]
    }

    /// Hands back those that are not shown any more.
    func showOnly(_ document: OpenDocument) -> [OpenDocument] {
        let others = shown.filter { $0 !== document }
        shown = [document]

        return others
    }

    /// Where it was in front, the one beside it is now, if any.
    func remove(_ document: OpenDocument) {
        all.removeAll { $0 === document }
        shown.removeAll { $0 === document }
        if front === document { front = shown.first }
    }

    func sawShown() {
        shown.forEach { $0.lastSeen = Date() }
    }

    // MARK: - over the next start

    private struct Entry: Codable {
        var path: String
        var bookmark: Data?
        var kind: DocumentKind
        var lastSeen: Date
    }

    func save() {
        guard let store else { return }

        let entries = all.map { document in
            Entry(
                path: document.key, bookmark: document.bookmark, kind: document.kind,
                lastSeen: document.lastSeen)
        }
        try? FileManager.default.createDirectory(
            at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: store, options: .atomic)
    }

    private static func load(from store: URL?) -> [OpenDocument] {
        guard let store, let data = try? Data(contentsOf: store),
            let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }

        return entries.compactMap { entry in
            var isStale = false
            let url =
                entry.bookmark.flatMap { try? URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &isStale) }
                ?? ReadingPositions.file(at: entry.path)
            // from here on a file of another place can be read
            let document = OpenDocument(url: url, kind: entry.kind, bookmark: entry.bookmark)
            // a file that is gone is not open any more, unless its changes are still here
            guard FileManager.default.fileExists(atPath: url.path) || document.hasUnsavedEdits else { return nil }

            document.lastSeen = entry.lastSeen

            return document
        }
    }
}
