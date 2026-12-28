import Foundation

/// Where the reader was in a document: a tab, and the place in it.
struct ReadingPosition: Codable, Equatable {

    /// What odrcore's `odr.getPosition()` answers: how much of the text comes before the reader in
    /// a text, the page and the point on it elsewhere. It holds in any layout and at any size.
    struct Place: Codable, Equatable {
        var text: Int?
        var page: Int?
        var x: Double?
        var y: Double?
    }

    var tab: Int
    var place: Place

    init(tab: Int, place: Place) {
        self.tab = tab
        self.place = place
    }

    private enum OldKeys: String, CodingKey {
        case page, fraction
    }

    /// Version 1.55 and before kept the page, or how far down the whole of it was.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tab = try values.decode(Int.self, forKey: .tab)
        if let place = try values.decodeIfPresent(Place.self, forKey: .place) {
            self.place = place

            return
        }

        let old = try decoder.container(keyedBy: OldKeys.self)
        if let page = try old.decodeIfPresent(Int.self, forKey: .page) {
            place = Place(page: page)
        } else {
            place = Place(page: 0, y: try old.decodeIfPresent(Double.self, forKey: .fraction))
        }
    }

    /// `url` opening at `page`, in odrcore's own `#page=N`.
    static func url(_ url: URL, at page: Int?) -> URL {
        guard let page, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.fragment = "page=\(page + 1)"

        return components.url ?? url
    }
}

extension ReadingPosition.Place {
    init?(_ answer: [String: Any]) {
        self.init(
            text: answer["text"] as? Int, page: answer["page"] as? Int, x: answer["x"] as? Double,
            y: answer["y"] as? Double)
        guard text != nil || page != nil else { return nil }
    }

    var forThePage: [String: Any] {
        let values: [String: Any?] = ["text": text, "page": page, "x": x, "y": y]

        return values.compactMapValues { $0 }
    }

    /// The page to open at, or nil at the first one and in a text.
    var pageToOpen: Int? { page.flatMap { $0 > 0 ? $0 : nil } }

    /// Where every page opens.
    var isTop: Bool { (text ?? page ?? 0) == 0 && (y ?? 0) <= 0 && (x ?? 0) <= 0 }
}

/// Where the reader left each document, by path. Only the latest `limit` are kept.
enum ReadingPositions {

    private static let key = "reading_positions"
    static let limit = 100

    private struct Entry: Codable {
        var path: String
        var position: ReadingPosition
    }

    static func position(of file: URL) -> ReadingPosition? {
        let path = key(of: file)

        return entries().first { $0.path == path }?.position
    }

    static func remember(_ position: ReadingPosition, of file: URL) {
        let path = key(of: file)
        var entries = entries().filter { $0.path != path }
        entries.insert(Entry(path: path, position: position), at: 0)

        guard let data = try? JSONEncoder().encode(Array(entries.prefix(limit))) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// A file in the app's container is kept by its path from home: the container moves when the
    /// app updates.
    static func key(of file: URL) -> String {
        let path = file.resolvingSymlinksInPath().path
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"

        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }

    /// The file `key` stands for.
    static func file(at key: String) -> URL {
        key.hasPrefix("~/")
            ? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(String(key.dropFirst(2)))
            : URL(fileURLWithPath: key)
    }

    /// Newest first.
    private static func entries() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }

        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
