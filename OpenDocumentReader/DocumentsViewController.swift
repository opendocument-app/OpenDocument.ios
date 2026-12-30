import UIKit
import UniformTypeIdentifiers

/// The open documents, each in a reader of its own, over the document browser. It shows one, or in
/// a wide window two side by side. The one touched last is in front and has the bar.
final class DocumentsViewController: UIViewController {

    /// How many readers stay loaded that are not shown.
    static let hiddenReaders = 2
    /// The narrowest window with room for two.
    static let sideBySideWidth: CGFloat = 800
    /// After this long unseen, a document without unsaved edits closes itself on a phone.
    static let lifetime: TimeInterval = 24 * 60 * 60

    weak var browser: DocumentBrowserViewController?

    /// In the order they were opened, which is the order of the tabs.
    private(set) var documents: [OpenDocument] = []
    private(set) var front: OpenDocument?
    /// On screen from left to right: the front one, and in a wide window maybe a second one.
    private(set) var shown: [OpenDocument] = []

    private let store: URL?
    private let activeLine = UIView()
    private let divider = UIView()

    var isSideBySide: Bool { shown.count == 2 }
    var isWide: Bool { view.bounds.width >= Self.sideBySideWidth }
    var isOnScreen: Bool { viewIfLoaded?.window != nil }

    /// Remembers the open documents in `store`, or nowhere without one.
    init(store: URL?) {
        self.store = store
        super.init(nibName: nil, bundle: nil)

        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true
        load()
        NotificationCenter.default.addObserver(
            self, selector: #selector(unloadHidden), name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sawShown), name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let panes = PanesView()
        panes.other = { [weak self] point in self?.otherView(at: point) }
        view = panes
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        activeLine.backgroundColor = .tintColor
        divider.backgroundColor = .separator
        for line in [divider, activeLine] {
            line.isUserInteractionEnabled = false
            line.isHidden = true
            view.addSubview(line)
        }

        let touch = TouchDown { [weak self] point in
            guard let self, self.otherView(at: point) != nil,
                let other = self.shown.first(where: { $0 !== self.front })
            else { return }

            self.show(other)
        }
        view.addGestureRecognizer(touch)
    }

    // MARK: - opening and showing

    func document(at url: URL) -> OpenDocument? {
        let key = ReadingPositions.key(of: url)
        documents.forEach { $0.findFile() }

        return documents.first { $0.key == key }
    }

    func add(_ document: OpenDocument) {
        documents.append(document)
        changed()
    }

    /// Puts `document` in front: in its own half, or in place of the one that was in front.
    func show(_ document: OpenDocument) {
        loadViewIfNeeded()
        // a page loads before this is presented, and needs its size by then
        if !isOnScreen, let window = browser?.viewIfLoaded?.window { view.frame = window.bounds }
        guard let reader = document.reader ?? reload(document) else { return }

        let old = front
        if !shown.contains(where: { $0 === document }) {
            if let place = shown.firstIndex(where: { $0 === old }) {
                shown[place] = document
            } else {
                shown = [document]
            }
        }
        front = document
        if let old, old !== document { leave(old) }
        shown.forEach { $0.lastSeen = Date() }

        if reader.parent !== self {
            addChild(reader)
            reader.view.frame = view.bounds
            reader.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(reader.view)
            reader.didMove(toParent: self)
        }
        modalPresentationStyle = reader.transitioningDelegate == nil ? .fullScreen : .custom
        transitioningDelegate = reader.transitioningDelegate

        layOut()
        if let old, old !== document { old.reader?.handOverBanner(to: reader) }
        reader.cameToFront()
        updateSystemBars()
        changed()
        unload(keeping: Self.hiddenReaders)
    }

    /// The one seen last before the one in front.
    var previous: OpenDocument? {
        documents.filter { $0 !== front }.max { $0.lastSeen < $1.lastSeen }
    }

    func showPrevious() {
        if let previous { show(previous) }
    }

    func showNext() {
        guard let front, let index = documents.firstIndex(where: { $0 === front }), documents.count > 1 else { return }

        show(documents[(index + 1) % documents.count])
    }

    /// Makes the reader of an unloaded document again.
    private func reload(_ document: OpenDocument) -> DocumentViewController? {
        guard let reader = document.makeReader(in: view.bounds) else { return nil }
        reader.openedOverOthers = isOnScreen

        reader.document?.open { [weak self, weak document, weak reader] success in
            // one that was closed meanwhile is no failure
            guard !success, let self, let document, let reader, document.reader === reader else { return }

            document.reader?.letGo()
            self.remove(document)
            self.showNextOrLeave { self.failureHost.presentFailure(.broken) }
        }

        return reader
    }

    /// Not in front any more, maybe not on screen.
    private func leave(_ document: OpenDocument) {
        guard let reader = document.reader else { return }

        document.lastSeen = Date()
        reader.leftFront(isShown: shown.contains { $0 === document })
    }

    // MARK: - side by side

    var offersSideBySide: Bool { isWide && documents.count > 1 }

    /// The front document and the one seen before it, or only the front one again.
    func toggleSideBySide() {
        guard let front else { return }

        if isSideBySide {
            showOnly(front)
        } else if offersSideBySide, let other = previous {
            if other.reader == nil, reload(other) == nil { return }
            shown = [front, other]
            show(other)
        }
        show(front)
    }

    private func showOnly(_ document: OpenDocument) {
        let others = shown.filter { $0 !== document }
        shown = [document]
        others.forEach(leave)
    }

    /// There is one voice for all of them.
    func stopReadingAloud() {
        for document in documents { document.reader?.readAloud.stop() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        if isSideBySide, !isWide, let front {
            showOnly(front)
            changed()
        }
        layOut()
    }

    /// Both readers fill the window. Each keeps its page in its half, and of the one in front only
    /// the bar and its half show.
    func layOut() {
        guard let front, let frontReader = front.reader else { return }

        for document in documents {
            guard let reader = document.reader, reader.parent === self || document === front else { continue }
            let isShown = shown.contains { $0 === document }
            // it may have had a half, and the window may be narrower now
            if !isShown { reader.setPageArea(leading: 0, trailing: 0, top: 0) }
            reader.view.isHidden = !isShown || (frontReader.isPresenting && document !== front)
        }
        if view.subviews.last(where: { !$0.isHidden && $0 !== activeLine && $0 !== divider }) !== frontReader.view {
            view.bringSubviewToFront(frontReader.view)
        }

        guard isSideBySide, !frontReader.isPresenting else {
            activeLine.isHidden = true
            divider.isHidden = true
            frontReader.view.layer.mask = nil
            frontReader.setPageArea(leading: 0, trailing: 0, top: 0)

            return
        }

        let middle = (view.bounds.width / 2).rounded()
        let top = shown.compactMap { $0.reader?.barBottom }.max() ?? 0
        for (index, document) in shown.enumerated() {
            guard let reader = document.reader else { continue }
            reader.setPageArea(
                leading: index == 0 ? 0 : middle, trailing: index == 0 ? view.bounds.width - middle : 0,
                top: top - reader.barBottom)
            if document !== front { reader.view.layer.mask = nil }
        }

        let isFirst = shown[0] === front
        let half = CGRect(
            x: isFirst ? 0 : middle, y: top, width: isFirst ? middle : view.bounds.width - middle,
            height: view.bounds.height - top)
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: view.bounds.width, height: top))
        path.addRect(half)
        let mask = frontReader.view.layer.mask as? CAShapeLayer ?? CAShapeLayer()
        if mask.path != path { mask.path = path }
        frontReader.view.layer.mask = mask

        view.bringSubviewToFront(divider)
        view.bringSubviewToFront(activeLine)
        divider.isHidden = false
        divider.frame = CGRect(x: middle - 0.5, y: top, width: 1, height: view.bounds.height - top)
        activeLine.isHidden = false
        activeLine.frame = CGRect(x: half.minX, y: top, width: half.width, height: 3)
    }

    /// The half that is not in front, where `point` is in it.
    private func otherView(at point: CGPoint) -> UIView? {
        guard isSideBySide, let front, front.reader?.isPresenting != true,
            let other = shown.first(where: { $0 !== front })?.reader, let top = front.reader?.barBottom,
            point.y > max(top, other.barBottom)
        else { return nil }

        let isInFirst = point.x < view.bounds.width / 2

        return isInFirst == (shown[0] === front) ? nil : other.view
    }

    // MARK: - closing

    /// Closes `document`, and asks first where it has unsaved edits. The question goes over it.
    func close(_ document: OpenDocument) {
        guard document.hasUnsavedEdits else {
            // the list that asked for it stays
            if let reader = document.reader { return reader.closeCurrentDocument(goesHome: false) }
            remove(document)
            showNextOrLeave {}

            return
        }

        // from the browser's list the way back leads to the browser
        let goesHome = !isOnScreen
        if document.reader == nil { document.takeChanges() }
        let ask = { [weak document] in
            document?.reader?.requestClose(goesHome: goesHome)
            return
        }
        if isOnScreen, shown.contains(where: { $0 === document }) { ask() } else { pick(document, then: ask) }
    }

    /// The reader has closed its document. `goesHome` is Back, which leaves the others open.
    func closed(_ reader: DocumentViewController, goesHome: Bool, then finish: @escaping (_ isHome: Bool) -> Void) {
        guard let document = documents.first(where: { $0.reader === reader }) else { return finish(true) }

        // one that is not in front, or not any more, takes nobody home
        guard goesHome, document === front, isOnScreen, presentingViewController != nil else {
            remove(document)
            showNextOrLeave { finish(!self.isOnScreen) }

            return
        }

        stopReadingAloud()
        dismiss(animated: true) {
            self.remove(document)
            finish(true)
        }
    }

    private func remove(_ document: OpenDocument) {
        documents.removeAll { $0 === document }
        shown.removeAll { $0 === document }
        document.forget()
        let reader = document.reader
        document.reader = nil
        if front === document {
            front = shown.first
            if let next = front?.reader ?? (isOnScreen ? previous?.reader : nil) { reader?.handOverBanner(to: next) }
        }
        reader.map(detach)
        changed()
        browser?.updateBarButtons()
    }

    /// It could not come on screen.
    func closeUnshown(_ document: OpenDocument) {
        document.reader?.letGo()
        remove(document)
    }

    func detach(_ reader: DocumentViewController) {
        reader.willMove(toParent: nil)
        reader.viewIfLoaded?.removeFromSuperview()
        reader.removeFromParent()
    }

    private func showNextOrLeave(_ then: @escaping () -> Void) {
        // UIKit drops a dismissal while the readers still come up
        if isBeingPresented, let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.showNextOrLeave(then) }

            return
        }

        if let next = front ?? previous, isOnScreen {
            show(next)
            then()
        } else if isOnScreen, presentingViewController != nil {
            dismiss(animated: true, completion: then)
        } else {
            then()
        }
    }

    /// A phone closes what nobody looked at for a day, unless it has unsaved edits.
    func closeUnseen(now: Date = Date(), isPhone: Bool = UIDevice.current.userInterfaceIdiom == .phone) {
        guard isPhone else { return }

        for document in documents
        where !(isOnScreen && shown.contains { $0 === document })
            && now.timeIntervalSince(document.lastSeen) > Self.lifetime && !document.hasUnsavedEdits
        {
            document.reader?.letGo()
            remove(document)
        }
    }

    /// The app may not come back, and what is on screen was seen until now.
    @objc private func sawShown() {
        guard isOnScreen else { return }

        shown.forEach { $0.lastSeen = Date() }
        save()
    }

    // MARK: - memory

    @objc private func unloadHidden() {
        unload(keeping: 0)
    }

    private func unload(keeping count: Int) {
        let hidden = documents.filter { document in
            document.reader != nil && !shown.contains { $0 === document }
        }.sorted { $0.lastSeen > $1.lastSeen }

        for document in hidden.dropFirst(count) {
            let reader = document.reader
            document.unload { [weak self] isUnloaded in
                if isUnloaded { reader.map { self?.detach($0) } }
            }
        }
    }

    // MARK: - what the readers show of it

    /// The list, a name or a dot changed.
    func changed() {
        documents.forEach { $0.followReader() }
        front?.reader?.showOpenDocuments()
        save()
    }

    func presentList(from source: UIView?) {
        let host: UIViewController = isOnScreen ? self : browser ?? self
        let list = OpenDocumentsList(of: self, offersFiles: isOnScreen)
        let navigation = UINavigationController(rootViewController: list)
        if let source, traitCollection.horizontalSizeClass == .regular {
            navigation.modalPresentationStyle = .popover
            navigation.popoverPresentationController?.sourceView = source
            navigation.popoverPresentationController?.sourceRect = source.bounds
        } else if #available(iOS 15.0, *) {
            navigation.sheetPresentationController?.detents = [.medium(), .large()]
        }
        host.present(navigation, animated: true)
    }

    /// Shows `document`, from the browser too.
    func pick(_ document: OpenDocument, then: (() -> Void)? = nil) {
        show(document)
        guard !isOnScreen, documents.contains(where: { $0 === document }) else {
            then?()

            return
        }

        browser?.present(self, animated: true, completion: then)
    }

    // MARK: - another file

    private var picking: FilePick?

    func openAnotherFile() {
        let pick = FilePick { [weak self] url in
            self?.picking = nil
            if let url { self?.browser?.presentDocument(at: url) }
        }
        picking = pick
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.types)
        picker.delegate = pick
        present(picker, animated: true)
    }

    /// The types the app says it opens.
    private static let types: [UTType] = {
        let declared = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let types = declared.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }

        return types.isEmpty ? [.item] : types
    }()

    private final class FilePick: NSObject, UIDocumentPickerDelegate {
        private let picked: (URL?) -> Void

        init(_ picked: @escaping (URL?) -> Void) {
            self.picked = picked
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            // it goes away first, or it would be in the way of the document
            DispatchQueue.main.async { self.picked(urls.first) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            picked(nil)
        }
    }

    // MARK: - over the next start

    private struct Entry: Codable {
        var path: String
        var bookmark: Data?
        var kind: DocumentKind
        var lastSeen: Date
    }

    private func save() {
        guard let store else { return }

        let entries = documents.map { document in
            Entry(
                path: document.key, bookmark: document.bookmark, kind: document.kind,
                lastSeen: document.lastSeen)
        }
        try? FileManager.default.createDirectory(
            at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: store, options: .atomic)
    }

    private func load() {
        guard let store, let data = try? Data(contentsOf: store),
            let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return }

        documents = entries.compactMap { entry in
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

    // MARK: - the window

    /// Over what a message goes: the readers while they are up, else the browser.
    var failureHost: UIViewController { isOnScreen ? self : browser ?? self }

    func updateSystemBars() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        browser?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            browser?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    override var childForStatusBarHidden: UIViewController? { front?.reader }
    override var childForStatusBarStyle: UIViewController? { front?.reader }
    override var childForHomeIndicatorAutoHidden: UIViewController? { front?.reader }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        front?.reader?.supportedInterfaceOrientations ?? super.supportedInterfaceOrientations
    }

    /// The keys of a tab, as in a browser.
    override var keyCommands: [UIKeyCommand]? {
        guard front?.reader?.isPresenting != true else { return nil }

        return [
            UIKeyCommand(input: "w", modifierFlags: .command, action: #selector(closeFront)),
            UIKeyCommand(input: "\t", modifierFlags: .control, action: #selector(nextByKey)),
        ]
    }

    @objc private func closeFront() {
        if let front { close(front) }
    }

    @objc private func nextByKey() {
        showNext()
    }
}

/// Sends a touch in the other half to the reader under the one in front.
private final class PanesView: UIView {
    var other: ((CGPoint) -> UIView?)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let other = other?(point) {
            return other.hitTest(convert(point, to: other), with: event)
        }

        return super.hitTest(point, with: event)
    }
}

/// Tells where a touch began, and leaves the touch alone.
private final class TouchDown: UIGestureRecognizer {
    private let began: (CGPoint) -> Void

    init(_ began: @escaping (CGPoint) -> Void) {
        self.began = began
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { began(touch.location(in: view)) }
        state = .failed
    }
}
