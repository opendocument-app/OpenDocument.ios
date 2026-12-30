import Foundation

/// The state of a file on disk, to notice that it changed.
struct FileStamp: Codable, Equatable {
    var size: Int
    var modified: Date

    init?(of file: URL) {
        let opened = file.startAccessingSecurityScopedResource()
        defer { if opened { file.stopAccessingSecurityScopedResource() } }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
            let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date
        else { return nil }

        self.size = size
        self.modified = modified
    }

    static func == (one: FileStamp, other: FileStamp) -> Bool {
        one.size == other.size && abs(one.modified.timeIntervalSince(other.modified)) < 0.001
    }
}

/// Unsaved changes of a document, kept beside its file and never in it.
struct Checkpoint: Codable, Equatable {
    var id = UUID()
    /// The document's file name, and where the file lives.
    var name: String
    var path: String
    var bookmark: Data?
    /// The original as the changes know it.
    var original: FileStamp?
    var kind: DocumentKind
    var position: ReadingPosition?
    var time: Date
    /// The document with the changes in it, inside the checkpoint's folder. Nil until one was kept.
    var file: String?

    /// The original, or nil where it is gone.
    func locateOriginal() -> URL? {
        var isStale = false
        if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) {
            return url
        }
        let url = ReadingPositions.file(at: path)

        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The time for a message: with the date, unless it is today.
    var timeText: String { Self.text(for: time) }

    /// Says that the changes are still here, and from when.
    var keptNotice: String { String(format: NSLocalizedString("changes_kept", comment: ""), timeText) }

    static func text(for time: Date) -> String {
        DateFormatter.localizedString(
            from: time, dateStyle: Calendar.current.isDateInToday(time) ? .none : .medium, timeStyle: .short)
    }
}

/// The checkpoints in the app's private storage, a folder each.
final class Checkpoints {

    static let shared = Checkpoints(
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Checkpoints", isDirectory: true))

    /// How long one is kept that nobody restores or discards.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    private static let infoName = "checkpoint.json"
    private static let payloadName = "changes.json"

    private let folder: URL
    private let lock = NSLock()
    /// How many documents and autosaves have each one open.
    private var holders: [UUID: Int] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    /// The checkpoint belongs to a document that is open now: it is not offered, and only that
    /// document removes it.
    func hold(_ id: UUID) {
        lock.withLock { holders[id, default: 0] += 1 }
    }

    func release(_ id: UUID) {
        lock.withLock { holders[id] = holders[id].flatMap { $0 > 1 ? $0 - 1 : nil } }
    }

    private func isHeld(_ id: UUID) -> Bool { lock.withLock { holders[id] != nil } }

    /// Newest first.
    func all() -> [Checkpoint] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []

        return folders.compactMap(read).sorted { $0.time > $1.time }
    }

    /// What a session that ended early left to restore: of `file`, or of any.
    func left(of file: URL? = nil) -> [Checkpoint] {
        let path = file.map(ReadingPositions.key(of:))

        return all().filter { checkpoint in
            guard let kept = url(of: checkpoint) else { return false }

            return !isHeld(checkpoint.id) && FileManager.default.fileExists(atPath: kept.path)
                // the file may have another name since
                && (path == nil || checkpoint.path == path
                    || checkpoint.locateOriginal().map(ReadingPositions.key(of:)) == path)
        }
    }

    func url(of checkpoint: Checkpoint) -> URL? {
        checkpoint.file.map(folder(of: checkpoint.id).appendingPathComponent)
    }

    /// Where the newest state of `checkpoint` is, also after it was kept again.
    func latest(of checkpoint: Checkpoint) -> URL? {
        url(of: read(folder(of: checkpoint.id)) ?? checkpoint)
    }

    /// The checkpoint as it is on disk; nil where nothing was kept yet.
    func kept(_ id: UUID) -> Checkpoint? {
        read(folder(of: id)).flatMap { $0.file == nil ? nil : $0 }
    }

    /// Runs `write` for the new state and drops the one before only once the new one is complete.
    func keep(_ checkpoint: Checkpoint, write: (URL) throws -> Void) throws -> Checkpoint {
        let own = try makeFolder(of: checkpoint.id)
        let suffix = (checkpoint.name as NSString).pathExtension
        let name = UUID().uuidString + (suffix.isEmpty ? "" : "." + suffix)
        // the extension stays last, which tells odrcore the format
        let unfinished = own.appendingPathComponent("unfinished-" + name)
        do {
            try write(unfinished)
            try FileManager.default.moveItem(at: unfinished, to: own.appendingPathComponent(name))
        } catch {
            try? FileManager.default.removeItem(at: unfinished)
            throw error
        }

        var kept = checkpoint
        kept.file = name
        do {
            try writeInfo(kept)
        } catch {
            try? FileManager.default.removeItem(at: own.appendingPathComponent(name))
            throw error
        }
        for old in (try? FileManager.default.contentsOfDirectory(at: own, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != name && old.lastPathComponent != Self.infoName {
            try? FileManager.default.removeItem(at: old)
        }

        return kept
    }

    /// Changes that could not be applied, beside the last good state.
    func keep(payload: String, of checkpoint: Checkpoint) throws {
        let own = try makeFolder(of: checkpoint.id)
        if read(own) == nil {
            try writeInfo(checkpoint)
        }
        try Data(payload.utf8).write(to: own.appendingPathComponent(Self.payloadName), options: .atomic)
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(of: id))
    }

    /// Nobody wants it, unless a document has it open by now.
    func discard(_ checkpoint: Checkpoint) {
        if !isHeld(checkpoint.id) { remove(checkpoint.id) }
    }

    /// Drops what is too old, and the copies a killed app left in the temporary folder.
    func cleanUp(now: Date = Date()) {
        for checkpoint in all() where now.timeIntervalSince(checkpoint.time) > Self.lifetime {
            discard(checkpoint)
        }
        removeUnfinished(before: now.addingTimeInterval(-24 * 60 * 60))
        OpenedFile.removeLeftovers()
    }

    /// Folders of an app that was killed before their first checkpoint was complete.
    private func removeUnfinished(before: Date) {
        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for own in folders where read(own) == nil {
            let changed = try? own.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let changed, changed < before, UUID(uuidString: own.lastPathComponent).map(isHeld) != true else {
                continue
            }
            try? FileManager.default.removeItem(at: own)
        }
    }

    private func folder(of id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func makeFolder(of id: UUID) throws -> URL {
        let own = folder(of: id)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var root = folder
        try root.setResourceValues(values)

        return own
    }

    private func writeInfo(_ checkpoint: Checkpoint) throws {
        try JSONEncoder().encode(checkpoint).write(
            to: folder(of: checkpoint.id).appendingPathComponent(Self.infoName), options: .atomic)
    }

    private func read(_ folder: URL) -> Checkpoint? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.infoName)) else { return nil }

        return try? JSONDecoder().decode(Checkpoint.self, from: data)
    }
}
