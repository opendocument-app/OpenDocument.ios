import UIKit

/// The pages of a pdf, the slides of a presentation or the sheets of a workbook, to jump to and,
/// during an edit, to move, turn, add and delete, one at a time. It fills a phone, and stands
/// beside the page in a wide window.
final class OverviewViewController: UIViewController {

    enum Kind {
        case pages, slides, sheets

        var title: String {
            switch self {
            case .pages: return NSLocalizedString("tool_group_pages", comment: "")
            case .slides: return NSLocalizedString("tool_group_slides", comment: "")
            case .sheets: return NSLocalizedString("tool_group_sheets", comment: "")
            }
        }

        var symbol: String {
            switch self {
            case .pages: return "doc.on.doc"
            case .slides: return "rectangle.stack"
            case .sheets: return "tablecells"
            }
        }

        /// The changes it has, in the order of its tools.
        var edits: [Edit] {
            switch self {
            case .pages: return [.turn, .add, .earlier, .later, .delete]
            case .slides, .sheets: return [.add, .earlier, .later, .delete]
            }
        }
    }

    enum Edit: CaseIterable {
        case turn, add, earlier, later, delete
    }

    /// One place of the document as it is now.
    struct Entry: Equatable {
        /// What its picture goes by, which a move keeps; nil for one without.
        var key: String?
        /// The degrees it was turned by here, clockwise.
        var turn = 0
        /// The name of a sheet.
        var name: String?
    }

    let kind: Kind
    private(set) var entries: [Entry] = []
    private(set) var current = 0

    /// Whether changes are offered: during an edit of what the page lets change.
    private(set) var canChange = false
    /// Whether a change only offers Pro.
    private(set) var isLocked = false

    var onJump: ((Int) -> Void)?
    /// A page the tools act on from now, with the overview still open.
    var onPick: ((Int) -> Void)?
    var onEdit: ((Edit, Int) -> Void)?
    var onMove: ((Int, Int) -> Void)?
    /// A page was held to move it, where that is Pro's.
    var onLocked: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClose: (() -> Void)?

    /// Makes the pictures; without it every page shows its number.
    var pictures: PagePictures? {
        didSet {
            oldValue?.webView.removeFromSuperview()
            pictures?.onPicture = { [weak self] key in self?.showPicture(of: key) }
            if isViewLoaded { placePictures() }
        }
    }

    /// Hides the web view the pictures are taken from.
    private let cover = UIView()

    private func placePictures() {
        guard let pictures else { return }

        view.insertSubview(pictures.webView, at: 0)
        collectionView.reloadData()
    }

    private let stack = UIStackView()
    private let bar = UIStackView()
    private let tools = UIStackView()
    private var toolButtons: [Edit: UIButton] = [:]
    private lazy var undoButton = makeButton("arrow.uturn.backward", NSLocalizedString("edit_undo", comment: "")) {
        [weak self] in self?.onUndo?()
    }
    private lazy var redoButton = makeButton("arrow.uturn.forward", NSLocalizedString("edit_redo", comment: "")) {
        [weak self] in self?.onRedo?()
    }
    private let layout = UICollectionViewFlowLayout()
    private(set) lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private static let gap: CGFloat = 12

    init(kind: Kind) {
        self.kind = kind

        super.init(nibName: nil, bundle: nil)

        title = kind.title
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .secondarySystemBackground
        view.accessibilityIdentifier = "overview"

        let label = UILabel()
        label.text = kind.title
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits = .header
        let done = UIButton(
            configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.onClose?() })
        done.setTitle(NSLocalizedString("edit_done", comment: ""), for: .normal)
        done.accessibilityIdentifier = "overview-done"
        done.setContentCompressionResistancePriority(.required, for: .horizontal)
        bar.addArrangedSubview(label)
        bar.addArrangedSubview(done)
        bar.isLayoutMarginsRelativeArrangement = true
        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 4)

        for edit in kind.edits {
            let button = makeButton(symbol(of: edit), self.label(of: edit)) { [weak self] in
                guard let self else { return }
                self.onEdit?(edit, self.current)
            }
            button.accessibilityIdentifier = "overview-\(edit)"
            toolButtons[edit] = button
            tools.addArrangedSubview(button)
        }
        tools.addArrangedSubview(undoButton)
        tools.addArrangedSubview(redoButton)
        tools.distribution = .fillEqually

        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.alwaysBounceVertical = true
        collectionView.register(OverviewCell.self, forCellWithReuseIdentifier: OverviewCell.reuseIdentifier)
        collectionView.addGestureRecognizer(
            UILongPressGestureRecognizer(target: self, action: #selector(dragged(_:))))
        layout.minimumInteritemSpacing = Self.gap
        layout.minimumLineSpacing = kind == .sheets ? 4 : Self.gap
        layout.sectionInset = UIEdgeInsets(top: 8, left: Self.gap, bottom: 16, right: Self.gap)

        cover.backgroundColor = view.backgroundColor
        cover.frame = view.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cover)
        view.clipsToBounds = true

        for part in [bar, tools, collectionView] { stack.addArrangedSubview(part) }
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tools.heightAnchor.constraint(equalToConstant: 44),
        ])
        placePictures()
        showTools()
    }

    override func accessibilityPerformEscape() -> Bool {
        onClose?()

        return true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        // the collection has its width only then
        stack.layoutIfNeeded()
        let size = cellSize
        if layout.itemSize != size, size.width > 0 {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        scrollToCurrent(animated: false)
    }

    /// Two pages side by side at least, each about as wide as a thumb is long.
    private var cellSize: CGSize {
        let width = collectionView.bounds.width - 2 * Self.gap
        guard kind != .sheets else { return CGSize(width: width, height: 48) }

        let columns = max(2, (width / 130).rounded(.down))
        let cell = ((width - (columns - 1) * Self.gap) / columns).rounded(.down)
        let shape: CGFloat = kind == .slides ? 0.6 : 1.42

        return CGSize(width: cell, height: (cell * shape).rounded() + OverviewCell.captionHeight)
    }

    // MARK: - what it shows

    /// The document as it is now. The page keeps the current one in view.
    func show(_ entries: [Entry], current: Int) {
        let moved = entries.count != self.entries.count || current != self.current
        self.entries = entries
        self.current = min(max(current, 0), max(entries.count - 1, 0))
        guard isViewLoaded else { return }

        // a page under the finger is not taken from it
        if !isDragging {
            collectionView.reloadData()
        }
        showTools()
        if moved { scrollToCurrent(animated: true) }
    }

    func offerChanges(_ canChange: Bool, locked: Bool) {
        self.canChange = canChange
        isLocked = locked
        if isViewLoaded {
            showTools()
            collectionView.reloadData()
        }
    }

    /// Where a sheet of choices for the edit points at.
    func anchor(of edit: Edit) -> UIView { toolButtons[edit] ?? view }

    func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
    }

    private func showTools() {
        tools.isHidden = !canChange
        for (edit, button) in toolButtons {
            button.isEnabled = isLocked || offers(edit, at: current)
            button.alpha = isLocked ? 0.45 : 1
        }
        undoButton.isHidden = isLocked
        redoButton.isHidden = isLocked
    }

    /// The first has nowhere to go up, the last nowhere down, and one stays.
    func offers(_ edit: Edit, at index: Int) -> Bool {
        guard canChange, entries.indices.contains(index) else { return false }

        switch edit {
        case .turn: return kind == .pages
        case .add: return true
        case .earlier: return index > 0
        case .later: return index < entries.count - 1
        case .delete: return entries.count > 1
        }
    }

    private func scrollToCurrent(animated: Bool) {
        guard entries.indices.contains(current), !isDragging,
            collectionView.numberOfItems(inSection: 0) == entries.count
        else { return }

        let path = IndexPath(item: current, section: 0)
        if !collectionView.indexPathsForVisibleItems.contains(path) {
            collectionView.scrollToItem(at: path, at: .centeredVertically, animated: animated)
        }
    }

    private func showPicture(of key: String) {
        for path in collectionView.indexPathsForVisibleItems
        where entries.indices.contains(path.item) && entries[path.item].key == key {
            (collectionView.cellForItem(at: path) as? OverviewCell)?.picture = pictures?.picture(of: key)
        }
    }

    /// Asks for what is on screen first, and lets go of what is far from it.
    private func followScrolling() {
        guard let pictures else { return }

        let visible = collectionView.indexPathsForVisibleItems.map(\.item).sorted()
        guard let first = visible.first, let last = visible.last else { return }

        let near = max(first - visible.count, 0)..<max(first, last) + visible.count + 1
        let keys = { (items: [Int]) in
            items.compactMap { self.entries.indices.contains($0) ? self.entries[$0].key : nil }
        }
        pictures.want(keys(visible) + keys(near.filter { !visible.contains($0) }))
    }

    // MARK: - moving

    private var isDragging = false

    @objc private func dragged(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: collectionView)
        switch gesture.state {
        case .began:
            guard canChange, let path = collectionView.indexPathForItem(at: point) else { return }
            guard !isLocked else {
                onLocked?()

                return
            }
            isDragging = collectionView.beginInteractiveMovementForItem(at: path)
        case .changed:
            collectionView.updateInteractiveMovementTargetPosition(point)
        case .ended:
            isDragging = false
            collectionView.endInteractiveMovement()
        default:
            isDragging = false
            collectionView.cancelInteractiveMovement()
        }
    }

    // MARK: - its buttons

    private func makeButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16))
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label

        return button
    }

    private func symbol(of edit: Edit) -> String {
        switch edit {
        case .turn: return "rotate.right"
        case .add: return kind == .pages ? "doc.badge.plus" : kind == .slides ? "plus.rectangle" : "plus"
        case .earlier: return "arrow.up"
        case .later: return "arrow.down"
        case .delete: return "trash"
        }
    }

    func label(of edit: Edit) -> String {
        let key: String
        switch (kind, edit) {
        case (_, .turn): key = "page_rotate"
        case (.pages, .add): key = "page_add"
        case (.pages, .earlier): key = "page_move_earlier"
        case (.pages, .later): key = "page_move_later"
        case (.pages, .delete): key = "page_delete"
        case (.slides, .add): key = "tool_add_slide"
        case (.slides, .earlier): key = "tool_move_slide_earlier"
        case (.slides, .later): key = "tool_move_slide_later"
        case (.slides, .delete): key = "tool_delete_slide"
        case (.sheets, .add): key = "sheet_new"
        case (.sheets, .earlier): key = "sheet_move_left"
        case (.sheets, .later): key = "sheet_move_right"
        case (.sheets, .delete): key = "sheet_delete"
        }

        return NSLocalizedString(key, comment: "")
    }
}

extension OverviewViewController: UICollectionViewDataSource, UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching
{
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        entries.count
    }

    func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: OverviewCell.reuseIdentifier, for: indexPath)
        guard let cell = cell as? OverviewCell else { return cell }

        let entry = entries[indexPath.item]
        cell.show(
            number: indexPath.item + 1, name: entry.name, turn: entry.turn, isCurrent: indexPath.item == current,
            kind: kind)
        cell.picture = entry.key.flatMap { pictures?.picture(of: $0) }
        // what a drag and the tools do, for VoiceOver
        cell.accessibilityCustomActions = kind.edits.filter { offers($0, at: indexPath.item) }.map { edit in
            UIAccessibilityCustomAction(name: label(of: edit)) { [weak self] _ in
                self?.onEdit?(edit, indexPath.item)

                return true
            }
        }

        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        // while editing, only the page picked already is one to go to
        let picks = canChange && current != indexPath.item
        current = indexPath.item
        for path in collectionView.indexPathsForVisibleItems {
            (collectionView.cellForItem(at: path) as? OverviewCell)?.isCurrent = path.item == current
        }
        showTools()
        (picks ? onPick : onJump)?(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
        canChange && !isLocked
    }

    func collectionView(
        _ collectionView: UICollectionView, moveItemAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath
    ) {
        let entry = entries.remove(at: sourceIndexPath.item)
        entries.insert(entry, at: destinationIndexPath.item)
        onMove?(sourceIndexPath.item, destinationIndexPath.item)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        followScrolling()
    }

    func collectionView(
        _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath
    ) {
        // the visible paths are known once this pass is over
        DispatchQueue.main.async { [weak self] in self?.followScrolling() }
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        followScrolling()
    }
}

/// A page on its sheet of paper with its number below, or the row of a sheet.
final class OverviewCell: UICollectionViewCell {
    static let reuseIdentifier = "OverviewCell"
    static let captionHeight: CGFloat = 22

    private let paper = UIView()
    private let imageView = UIImageView()
    private let blankNumber = UILabel()
    private let caption = UILabel()
    private var turn = 0
    private var kind = OverviewViewController.Kind.pages

    var picture: UIImage? {
        didSet {
            imageView.image = picture
            blankNumber.isHidden = picture != nil || kind == .sheets
            setNeedsLayout()
        }
    }

    var isCurrent = false {
        didSet {
            paper.layer.borderWidth = isCurrent ? 3 : 0.5
            paper.layer.borderColor = (isCurrent ? tintColor : UIColor.separator).cgColor
            caption.textColor = isCurrent ? tintColor : .label
            accessibilityTraits = isCurrent ? [.button, .selected] : .button
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        isAccessibilityElement = true
        paper.clipsToBounds = true
        paper.layer.cornerRadius = 4
        imageView.contentMode = .scaleAspectFit
        blankNumber.font = .preferredFont(forTextStyle: .title2)
        blankNumber.textColor = .gray
        blankNumber.textAlignment = .center
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.textAlignment = .center
        contentView.addSubview(paper)
        paper.addSubview(blankNumber)
        paper.addSubview(imageView)
        contentView.addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    func show(number: Int, name: String?, turn: Int, isCurrent: Bool, kind: OverviewViewController.Kind) {
        self.kind = kind
        self.turn = turn
        self.isCurrent = isCurrent
        blankNumber.text = "\(number)"
        caption.text = kind == .sheets ? name : "\(number)"
        caption.font = .preferredFont(forTextStyle: kind == .sheets ? .body : .caption1)
        caption.textAlignment = kind == .sheets ? .natural : .center
        paper.backgroundColor = kind == .sheets ? .systemBackground : .white
        let said = kind == .sheets ? name : "\(number)"
        accessibilityLabel = said
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        guard kind != .sheets else {
            paper.frame = contentView.bounds
            caption.frame = contentView.bounds.insetBy(dx: 14, dy: 0)
            imageView.frame = .zero

            return
        }

        var room = contentView.bounds
        room.size.height -= Self.captionHeight
        caption.frame = CGRect(x: 0, y: room.maxY, width: room.width, height: Self.captionHeight)

        // the paper takes the shape of the page, on its side after a quarter turn
        let sideways = turn % 180 != 0
        var shape = picture?.size ?? (kind == .slides ? CGSize(width: 16, height: 9) : CGSize(width: 210, height: 297))
        if sideways { shape = CGSize(width: shape.height, height: shape.width) }
        let scale = min(room.width / max(shape.width, 1), room.height / max(shape.height, 1))
        let size = CGSize(width: shape.width * scale, height: shape.height * scale)
        paper.frame = CGRect(
            x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
        blankNumber.frame = paper.bounds
        imageView.transform = .identity
        imageView.bounds = CGRect(
            origin: .zero, size: sideways ? CGSize(width: size.height, height: size.width) : size)
        imageView.center = CGPoint(x: paper.bounds.midX, y: paper.bounds.midY)
        imageView.transform = CGAffineTransform(rotationAngle: CGFloat(turn % 360) * .pi / 180)
    }
}
