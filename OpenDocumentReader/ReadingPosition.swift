import Foundation

/// Where the reader was in a document: a tab, and in it a page or how far down.
struct ReadingPosition: Codable, Equatable {
    var tab: Int
    /// The 0-based page odrcore keeps in the URL as `#page=N`. Past the first it wins over
    /// `fraction`: a page stays where it is while the pages around it are laid out.
    var page: Int?
    var fraction: Double

    /// The page to open at, or nil to scroll to `fraction` instead.
    var pageToOpen: Int? { page.flatMap { $0 > 0 ? $0 : nil } }

    /// The 0-based page a URL's fragment names.
    static func page(ofFragment fragment: String?) -> Int? {
        guard let fragment,
            let match = fragment.range(of: #"(?:^|&)page=\d+(?:&|$)"#, options: .regularExpression)
        else { return nil }

        let number = Int(fragment[match].filter(\.isNumber)) ?? 0

        return number >= 1 ? number - 1 : nil
    }

    /// `url` opening at `page`, in odrcore's own `#page=N`.
    static func url(_ url: URL, at page: Int?) -> URL {
        guard let page, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.fragment = "page=\(page + 1)"

        return components.url ?? url
    }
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
    private static func key(of file: URL) -> String {
        let path = file.resolvingSymlinksInPath().path
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"

        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }

    /// Newest first.
    private static func entries() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }

        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
