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

    /// Asks the page. With `insisting` it answers even while something is being typed.
    var ask: ((_ insisting: Bool, @escaping (Answer) -> Void) -> Void)?
    /// The opened file to apply the changes to, and the place to come back to.
    var openedFile: (() -> OpenedFile?)?
    var original: (() -> FileStamp?)?
    var position: ((@escaping (ReadingPosition?) -> Void) -> Void)?
    /// Changes since then could not be kept. Called once until a checkpoint works again.
    var onFailure: ((Date) -> Void)?
    /// A checkpoint works again, or nothing is left to keep.
    var onRecovery: (() -> Void)?

    /// How long the last checkpoint took.
    private(set) var duration: TimeInterval = 0
    private(set) var isKeeping = false {
        didSet {
            guard !isKeeping else { return }

            // once what follows from the end has happened
            whenKept.forEach { DispatchQueue.main.async(execute: $0) }
            whenKept = []
        }
    }
    /// What waits for the checkpoint that is being written.
    private var whenKept: [() -> Void] = []

    deinit {
        whenKept.forEach { $0() }
    }

    private var isDirty = false
    private var firstChange = Date.distantPast
    private var lastChange = Date.distantPast
    private var lastEnd = Date.distantPast
    /// A failure waits until then, unless something changes.
    private var retryAt = Date.distantPast
    private var lastKept: Date?
    /// What the last checkpoint holds: the changes, and how many saves before them.
    private var lastKeptChanges: (payload: String, saves: Int)?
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
        store.hold(checkpoint.id)
    }

    private static func bookmark(of file: URL) -> Data? {
        let opened = file.startAccessingSecurityScopedResource()
        defer { if opened { file.stopAccessingSecurityScopedResource() } }

        return try? file.bookmarkData()
    }

    /// The checkpoint, once one was kept.
    var id: UUID { checkpoint.id }

    /// The document lives in another file from now on.
    func moved(to file: URL) {
        checkpoint.name = file.lastPathComponent
        checkpoint.path = ReadingPositions.key(of: file)
        checkpoint.bookmark = Self.bookmark(of: file)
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
        lastKeptChanges = nil
        lastKept = nil
        recover()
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
        queue.async { [store] in store.release(id) }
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
            whenKept.append { [weak self] in
                if let self { self.keepForReturn(then) } else { then(nil) }
            }

            return
        }

        keep(leaving: true) { [weak self] in
            guard let self else { return then(nil) }
            // told and not recovered: the checkpoint is not all of it
            let isWhole = !self.isDirty && !self.hasTold && self.checkpoint.file != nil
            then(isWhole ? self.checkpoint : nil)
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
        guard isDirty || leaving, leaving || !isKeeping, let ask else {
            then?()

            return
        }

        timer?.invalidate()
        let asked = Date()
        guard let opened = openedFile?() else {
            if isDirty { failed(asked: asked) }
            then?()

            return
        }

        isKeeping = true
        let generation = generation
        let saves = opened.saves
        // a composition can stay open for as long as nobody types a space
        let isOverdue = isDirty && asked >= firstChange.addingTimeInterval(Self.limit)
        ask(leaving || isOverdue) { [weak self] answer in
            guard let self, generation == self.generation else {
                self?.isKeeping = false
                self?.schedule()
                then?()

                return
            }

            if case .failed = answer {
                self.isKeeping = false
                if self.isDirty { self.failed(asked: asked) }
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
            let isKept = self.lastKeptChanges.map { $0 == (payload, saves.count) } ?? false
            if isKept || (!self.isDirty && Self.isEmpty(payload)) {
                self.isKeeping = false
                self.isDirty = self.lastChange > asked
                self.schedule()
                then?()

                return
            }

            let read = self.position ?? { $0(nil) }
            read { position in
                // a save or a discard may have come while the place was read
                guard generation == self.generation else {
                    self.isKeeping = false
                    self.schedule()
                    then?()

                    return
                }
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
            var isComplete = true
            let result = Result {
                try store.keep(next) { isComplete = try opened.write(applying: saves + [payload], to: $0) }
            }
            if case .failure(let error) = result {
                CrashManager.shared.log(error)
                // the changes of a file with a password are not written in the clear
                if opened.password == nil { try? store.keep(payload: payload, of: next) }
            }
            let took = Date().timeIntervalSince(start)
            let isWhole = isComplete

            DispatchQueue.main.async {
                self.isKeeping = false
                self.duration = took
                self.lastEnd = Date()
                defer {
                    self.schedule()
                    then?()
                }
                guard generation == self.generation else { return }

                switch result {
                case .success(let kept):
                    let first = self.firstChange
                    // a later change has a checkpoint of its own coming
                    self.isDirty = self.lastChange > asked
                    self.firstChange = self.lastChange
                    // its name and place may be others since
                    self.checkpoint.file = kept.file
                    self.checkpoint.time = kept.time
                    self.checkpoint.position = kept.position
                    self.checkpoint.original = kept.original
                    self.lastKeptChanges = (payload, saves.count)
                    if isWhole {
                        self.lastKept = asked
                        self.recover()
                    } else {
                        // odrcore refused some, and a save would drop them too
                        self.tell(since: self.lastKept ?? first)
                    }
                case .failure:
                    self.failed(asked: asked)
                }
            }
        }
    }

    /// Nothing holds these changes yet, so they are tried again.
    private func failed(asked: Date) {
        let first = firstChange
        if lastChange > asked {
            firstChange = lastChange
        } else {
            firstChange = Date()
            retryAt = Date().addingTimeInterval(Self.retry)
        }
        isDirty = true
        schedule()
        tell(since: lastKept ?? first)
    }

    private func tell(since: Date) {
        guard !hasTold else { return }
        hasTold = true
        onFailure?(since)
    }

    private func recover() {
        guard hasTold else { return }
        hasTold = false
        onRecovery?()
    }
}
