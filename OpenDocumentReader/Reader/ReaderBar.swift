import UIKit

/// The reader's bar: the buttons, which come and go with what the document takes, and between them
/// the document's name, or the tabs or the number of several.
final class ReaderBar {

    /// What the buttons go by.
    struct State: Equatable {
        /// Whether the document on screen can be edited or marked.
        var canEdit = false
        /// Whether it is a pdf that takes marks.
        var canMark = false
        var canSearch = false
        /// Whether its password keeps it from being edited.
        var isLocked = false
        var isEditing = false
        /// Whether the strip of tools is there, which has undo and redo at its end in a wide window.
        var hasTools = false
        /// Whether the window has room for words in the bar.
        var isWide = false
    }

    var state = State() {
        didSet {
            if state != oldValue { update() }
        }
    }

    /// The items that the storyboard has, each with the gap behind it. A button that leaves the bar
    /// takes its gap with it, or what stays drifts off the trailing edge.
    struct Item {
        let button: UIBarButtonItem
        let gap: UIBarButtonItem
    }

    let titleLabel = DocumentTitleLabel()
    let tabs = DocumentTabs()
    let number = DocumentNumber()

    /// What is done to the document; the strip has what is done to the text. All three start off: a
    /// fresh page has nothing to write.
    let undoButton: UIBarButtonItem
    let redoButton: UIBarButtonItem
    let saveButton: UIBarButtonItem

    private let toolBar: UIToolbar
    private let edit: Item
    /// The bar with every button there is.
    private let items: [UIBarButtonItem]
    /// The buttons that are not always there, with their gaps.
    private let search: [UIBarButtonItem]
    private let history: [UIBarButtonItem]
    private let save: [UIBarButtonItem]
    private let onChange: () -> Void

    /// `onChange` lays the bar out again.
    init(
        _ toolBar: UIToolbar, edit: Item, search: Item, reader: DocumentViewController, onChange: @escaping () -> Void
    ) {
        self.toolBar = toolBar
        self.edit = edit
        self.search = [search.button, search.gap]
        self.onChange = onChange

        func item(_ symbol: String, _ label: String, _ action: Selector) -> Item {
            let button = UIBarButtonItem(
                image: UIImage(systemName: symbol), style: .plain, target: reader, action: action)
            button.accessibilityLabel = NSLocalizedString(label, comment: "")
            button.isEnabled = false
            let gap = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
            gap.width = 10

            return Item(button: button, gap: gap)
        }
        let undo = item("arrow.uturn.backward", "edit_undo", #selector(DocumentViewController.undoTapped(_:)))
        let redo = item("arrow.uturn.forward", "edit_redo", #selector(DocumentViewController.redoTapped(_:)))
        let save = item(
            "square.and.arrow.down", "action_edit_save", #selector(DocumentViewController.saveTapped(_:)))
        undoButton = undo.button
        redoButton = redo.button
        saveButton = save.button
        history = [undo.button, undo.gap, redo.button, redo.gap]
        self.save = [save.button, save.gap]

        // after the pencil
        var items = toolBar.items ?? []
        if let pencil = items.firstIndex(where: { $0 === edit.gap }) {
            items.insert(contentsOf: history + self.save, at: pencil + 1)
        }
        self.items = items

        // on the bar rather than in it: a bar item pushes the buttons aside, and the name has to give
        // way to them instead
        toolBar.addSubview(titleLabel)
        for view in [tabs, number] {
            view.isHidden = true
            toolBar.addSubview(view)
        }

        // nothing is editable or searchable until a page says so
        update()
    }

    private func update() {
        updatePencil()
        // words in a wide window: the pen pressed again to stop is easy to miss
        saveButton.image = state.isWide ? nil : UIImage(systemName: "square.and.arrow.down")
        saveButton.title = state.isWide ? NSLocalizedString("action_edit_save", comment: "") : nil

        // a wide strip has undo and redo at its end; plain text has no strip
        let hasHistory = state.canEdit && state.isEditing && !(state.isWide && state.hasTools)
        toolBar.items = items.filter { item in
            if item === edit.button || item === edit.gap { return state.canEdit }
            if history.contains(item) { return hasHistory }
            if save.contains(item) { return state.canEdit && state.isEditing }
            if search.contains(item) { return state.canSearch && !state.isEditing }

            return true
        }
        onChange()
    }

    /// The pencil edits, or marks a pdf, and is the way out again.
    private func updatePencil() {
        let saysDone = state.isWide && state.isEditing
        let pencil = edit.button
        pencil.image = saysDone ? nil : UIImage(systemName: "pencil")
        pencil.title = saysDone ? NSLocalizedString("edit_done", comment: "") : nil
        pencil.accessibilityLabel =
            saysDone ? nil : NSLocalizedString(state.canMark ? "mark_pdf" : "menu_edit", comment: "")
        pencil.isSelected = state.isEditing && !saysDone
        // dimmed rather than hidden, so the reader learns why it does not edit
        pencil.tintColor = state.isLocked ? .tertiaryLabel : nil
        pencil.accessibilityValue = state.isLocked ? NSLocalizedString("action_unavailable", comment: "") : nil
    }

    // MARK: - the middle

    /// Fits the name between Back and the other buttons. From the second open document on, a wide
    /// bar has tabs in its place, and a phone's a number beside it.
    func layOut(openDocuments: Int) {
        let room = roomForTheName()
        let isOneOfSeveral = openDocuments > 1
        let fitsNumber = room.width >= DocumentNumber.size
        tabs.isHidden = !isOneOfSeveral || !state.isWide || !fitsNumber
        tabs.frame = room
        number.isHidden = !isOneOfSeveral || state.isWide || !fitsNumber
        // a phone's bar has no room for the name beside the tools
        titleLabel.isHidden = state.isWide ? isOneOfSeveral : state.isEditing
        titleLabel.frame = room
        guard !number.isHidden else { return }

        titleLabel.frame.size.width = max(0, room.width - DocumentNumber.size)
        // beside the name, which stands in the middle of its room
        let name = min(titleLabel.intrinsicContentSize.width, titleLabel.frame.width)
        let start = titleLabel.isHidden ? room.midX - DocumentNumber.size / 2 : titleLabel.frame.midX + name / 2
        number.frame = CGRect(x: start, y: room.minY, width: DocumentNumber.size, height: room.height)
    }

    private func roomForTheName() -> CGRect {
        let buttons = (toolBar.items ?? []).filter { $0.image != nil || $0.title != nil }
        let start = Self.buttonWidth + Self.titleGap
        // the first is Back; a word takes its letters more than a glyph
        let taken = buttons.dropFirst().reduce(0) { taken, item in
            let word = item.image == nil ? item.title ?? "" : ""
            let letters = (word as NSString).size(
                withAttributes: [.font: UIFont.preferredFont(forTextStyle: .headline)])

            return taken + max(Self.buttonWidth, letters.width + 40)
        }
        let end = toolBar.bounds.width - taken - Self.titleGap

        return CGRect(x: start, y: 0, width: max(0, end - start), height: toolBar.bounds.height)
    }

    /// What one button takes of the bar. From iOS 26 a glass capsule with air
    /// around it, which is wider than the glyph older bars draw.
    private static var buttonWidth: CGFloat {
        if #available(iOS 26.0, *) {
            return 64
        }

        return 48
    }

    /// Kept clear either side of the name, so it never sits against a button.
    private static let titleGap: CGFloat = 16
}
