import UIKit

/// Keeps checkpoints of one open document while it is edited. It never writes the document's file.
final class Autosave {

    /// What the page answers when it is asked for its changes.
    enum Answer {
        case changes(String)
        /// Something is being typed or drawn.
        case busy
        case failed
    }

    /// The seconds after the last change, and at most after the first one not kept yet.
    static var pause: TimeInterval = 5
    static var limit: TimeInterval = 30
    /// After a failure without a new change.
    static var retry: TimeInterval = 30
    /// The part of the time that keeping may take.
    static let share = 0.1

    private let store: Checkpoints
    private var checkpoint: Checkpoint
    private let queue = DispatchQueue(label: "app.opendocument.autosave", qos: .utility)

    /// Asks the page. With `leaving` it answers even while something is being typed.
    var ask: ((_ leaving: Bool, @escaping (Answer) -> Void) -> Void)?
    /// The opened file to apply the changes to, and the place to come back to.
    var openedFile: (() -> OpenedFile?)?
    var original: (() -> FileStamp?)?
    var position: ((@escaping (ReadingPosition?) -> Void) -> Void)?
    /// Changes since then could not be kept. Called once until a checkpoint works again.
    var onFailure: ((Date) -> Void)?

    /// How long the last checkpoint took.
    private(set) var duration: TimeInterval = 0
    private(set) var isKeeping = false

    private var isDirty = false
    private var firstChange = Date.distantPast
    private var lastChange = Date.distantPast
    private var lastEnd = Date.distantPast
    /// A failure waits until then, unless something changes.
    private var retryAt = Date.distantPast
    private var lastKept: Date?
    private var lastPayload: String?
    private var hasTold = false
    private var timer: Timer?
    /// A save or a discard makes what is still being written worthless.
    private var generation = 0

    init(store: Checkpoints = .shared, of file: URL, kind: DocumentKind, continuing restored: Checkpoint? = nil) {
        self.store = store
        checkpoint =
            restored
            ?? Checkpoint(
                name: file.lastPathComponent, path: ReadingPositions.key(of: file), bookmark: Self.bookmark(of: file),
                kind: kind, time: Date())
        store.setOpen(checkpoint.id, true)
    }

    private static func bookmark(of file: URL) -> Data? {
        let opened = file.startAccessingSecurityScopedResource()
        defer { if opened { file.stopAccessingSecurityScopedResource() } }

        return try? file.bookmarkData()
    }

    /// The document changed. An undo back to the file leaves nothing to keep.
    func changed(isDirty: Bool) {
        guard isDirty else {
            settled()

            return
        }

        lastChange = Date()
        retryAt = .distantPast
        if !self.isDirty {
            self.isDirty = true
            firstChange = lastChange
        }
        schedule()
    }

    /// The changes are in the file, or nobody wants them.
    func settled() {
        generation += 1
        timer?.invalidate()
        isDirty = false
        lastPayload = nil
        lastKept = nil
        let id = checkpoint.id
        checkpoint.file = nil
        queue.async { [store] in store.remove(id) }
    }

    /// The document closes. What is left of it is offered again.
    func end() {
        generation += 1
        timer?.invalidate()
        isDirty = false
        let id = checkpoint.id
        queue.async { [store] in store.setOpen(id, false) }
    }

    /// The app may not come back: keeps what there is now.
    func keepBeforeLeaving() {
        guard ask != nil else { return }

        var task = UIBackgroundTaskIdentifier.invalid
        let finish = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(expirationHandler: finish)
        keep(leaving: true, then: finish)
    }

    /// Keeps everything and hands it over, for a document whose page goes. Nil where it failed.
    func keepForReturn(_ then: @escaping (Checkpoint?) -> Void) {
        // one that is being written may be of an earlier state
        guard !isKeeping else {
            whenIdle { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if let self { self.keepForReturn(then) } else { then(nil) }
                }
            }

            return
        }

        keep(leaving: true) { [weak self] in
            guard let self else { return then(nil) }
            then(self.isDirty || self.checkpoint.file == nil ? nil : self.checkpoint)
        }
    }

    /// Calls `then` on main once every write so far has ended.
    func whenIdle(_ then: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: then) }
    }

    private func schedule() {
        timer?.invalidate()
        guard isDirty, !isKeeping else { return }

        let due = Self.due(firstChange: firstChange, lastChange: lastChange, lastEnd: lastEnd, duration: duration)
        startTimer(after: max(0, max(due, retryAt).timeIntervalSinceNow))
    }

    /// A slow document waits longer, so that keeping it stays a small part of the time.
    static func due(firstChange: Date, lastChange: Date, lastEnd: Date, duration: TimeInterval) -> Date {
        max(
            min(lastChange.addingTimeInterval(pause), firstChange.addingTimeInterval(limit)),
            lastEnd.addingTimeInterval(duration * (1 / share - 1)))
    }

    private func startTimer(after delay: TimeInterval) {
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.keep(leaving: false)
        }
    }

    private func keep(leaving: Bool, then: (() -> Void)? = nil) {
        guard isDirty || leaving, leaving || !isKeeping, let ask, let opened = openedFile?() else {
            then?()

            return
        }

        timer?.invalidate()
        isKeeping = true
        let generation = generation
        let asked = Date()
        let saves = opened.saves
        ask(leaving) { [weak self] answer in
            guard let self, generation == self.generation else {
                self?.isKeeping = false
                self?.schedule()
                then?()

                return
            }

            guard case .changes(let payload) = answer, opened.saves.count == saves.count else {
                self.isKeeping = false
                // the page is busy, or a save took the changes in between
                if self.isDirty { self.startTimer(after: 1) }
                then?()

                return
            }
            // before leaving, the page is also asked for what an open cell holds
            if payload == self.lastPayload || (!self.isDirty && Self.isEmpty(payload)) {
                self.isKeeping = false
                self.isDirty = self.lastChange > asked
                self.schedule()
                then?()

                return
            }

            let read = self.position ?? { $0(nil) }
            read { position in
                self.write(payload, to: opened, after: saves, asked: asked, position: position, then: then)
            }
        }
    }

    private static func isEmpty(_ payload: String) -> Bool {
        let content = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]

        return content?.values.contains { ($0 as? [Any])?.isEmpty == false } != true
    }

    private func write(
        _ payload: String, to opened: OpenedFile, after saves: [String], asked: Date, position: ReadingPosition?,
        then: (() -> Void)?
    ) {
        var next = checkpoint
        next.time = asked
        next.position = position
        next.original = original?()
        let generation = generation

        queue.async { [store] in
            let start = Date()
            let result = Result {
                try store.keep(next) { try opened.write(applying: saves + [payload], to: $0) }
            }
            if case .failure(let error) = result {
                CrashManager.shared.log(error)
                // the changes of a file with a password are not written in the clear
                if opened.password == nil { try? store.keep(payload: payload, of: next) }
            }
            let took = Date().timeIntervalSince(start)

            DispatchQueue.main.async {
                self.isKeeping = false
                self.duration = took
                self.lastEnd = Date()
                defer {
                    self.schedule()
                    then?()
                }
                guard generation == self.generation else { return }

                // a later change has a checkpoint of its own coming
                self.isDirty = self.lastChange > asked
                let first = self.firstChange
                self.firstChange = self.lastChange
                switch result {
                case .success(let kept):
                    self.checkpoint = kept
                    self.lastPayload = payload
                    self.lastKept = asked
                    self.hasTold = false
                case .failure:
                    // nothing holds these changes yet
                    if !self.isDirty {
                        self.isDirty = true
                        self.firstChange = Date()
                        self.retryAt = Date().addingTimeInterval(Self.retry)
                    }
                    guard !self.hasTold else { return }
                    self.hasTold = true
                    self.onFailure?(self.lastKept ?? first)
                }
            }
        }
    }
}
