import UIKit
import WebKit

// taken from: https://developer.apple.com/documentation/uikit/view_controllers/building_a_document_browser-based_app
class DocumentViewController: UIViewController, DocumentDelegate, EditToolsHost {

    private var browserTransition: DocumentBrowserTransitioningDelegate?
    /// Whether the document has been put on screen, which the Pro trial's screens wait for.
    var hasRenderedDocument = false
    /// The navigation that is putting a document on screen, as opposed to the
    /// "loading" or the error page.
    var documentNavigation: WKNavigation?
    /// The message shown until then.
    var messageNavigation: WKNavigation?
    public var transitionController: UIDocumentBrowserTransitionController? {
        didSet {
            if let controller = transitionController {
                modalPresentationStyle = .custom
                browserTransition = DocumentBrowserTransitioningDelegate(withTransitionController: controller)
                transitioningDelegate = browserTransition

            } else {
                modalPresentationStyle = .none
                browserTransition = nil
                transitioningDelegate = nil
            }
        }
    }

    @IBOutlet weak var toolBar: UIToolbar!
    /// The bar and what hangs under it: the editing tools, the progress line.
    @IBOutlet weak var barStack: UIStackView!
    @IBOutlet weak var searchBar: UISearchBar!
    @IBOutlet weak var pageTabBar: PageTabBar!

    @IBOutlet weak var webview: WKWebView!
    @IBOutlet weak var progressBar: UIProgressView!
    @IBOutlet weak var menuButton: UIBarButtonItem!
    /// Where the ad goes. ``AdSlot`` adds the banner as a subview; empty in the paid app.
    @IBOutlet weak var bannerSlot: UIView!
    @IBOutlet weak var bannerSlotHeight: NSLayoutConstraint!
    @IBOutlet weak var barButtonItem: UIBarButtonItem!
    @IBOutlet weak var searchButton: UIBarButtonItem!
    @IBOutlet weak var editButton: UIBarButtonItem!
    /// The gaps behind those two. A button that leaves the bar takes its gap
    /// with it, or what stays drifts off the trailing edge.
    @IBOutlet weak var editButtonSpacer: UIBarButtonItem!
    @IBOutlet weak var searchButtonSpacer: UIBarButtonItem!

    private(set) lazy var bar = ReaderBar(
        toolBar, edit: .init(button: editButton, gap: editButtonSpacer),
        search: .init(button: searchButton, gap: searchButtonSpacer), reader: self
    ) { [weak self] in self?.view.setNeedsLayout() }
    private(set) lazy var search = DocumentSearch(bar: searchBar, page: page, in: view, beside: pageArea)
    lazy var banner = BannerArea(slot: bannerSlot, height: bannerSlotHeight, in: view) { [weak self] in
        AnalyticsManager.shared.report("house_ad_tapped")

        self?.offerPass(nil)
    }
    private(set) lazy var cover = RenderCover(over: webview)
    private(set) lazy var pageTurning = PageTurning(
        page, isOnePageShown: { [weak self] in self?.document?.isSinglePage == true },
        isEditing: { [weak self] in self?.isEditingDocument == true })
    let printer = DocumentPrinter()

    var canEdit: Bool {
        get { bar.state.canEdit }
        set { bar.state.canEdit = newValue }
    }
    var canSearch: Bool {
        get { bar.state.canSearch }
        set {
            bar.state.canSearch = newValue
            if !newValue {
                search.close()
                view.endEditing(true)
            }
        }
    }
    var isEditingDocument = false {
        didSet {
            bar.state.isEditing = isEditingDocument
            updateHistoryGestures()

            if !isEditingDocument {
                showTools(nil)
                takesSheets = false
            }
        }
    }

    /// The strip of tools for what the page takes; nil hides it.
    func showTools(_ layout: EditToolBar.Layout?) {
        editToolBar.layout = layout
        bar.state.hasTools = layout != nil
    }

    /// The strip of tools under the bar while a document is edited.
    let tools = EditTools()
    var editToolBar: EditToolBar { tools.bar }

    /// New, move and delete, at the end of the sheet tabs while a workbook is edited.
    let sheetTools = SheetTools()
    /// The tabs stand under the bar on a phone, and under the page in a wide window.
    var topTabConstraints: [NSLayoutConstraint] = []
    var bottomTabConstraints: [NSLayoutConstraint] = []
    /// The hidden tools keep their width, so the tabs go over them.
    private lazy var tabsReachTheEdge = pageTabBar.trailingAnchor.constraint(equalTo: sheetTools.trailingAnchor)
    private lazy var tabsReachTheTools = pageTabBar.trailingAnchor.constraint(equalTo: sheetTools.leadingAnchor)
    /// Whether the window is wide enough for undo and redo in the strip, and for words in the bar.
    private(set) var isWideWindow = false
    /// Whether the page has room for the overview beside it, also in one half of a window.
    private(set) var isWidePage = false
    /// Where the page is: under the bar, and one half of a window with two documents.
    let pageArea = UILayoutGuide()
    private var pageAreaEdges: [NSLayoutConstraint] = []
    private(set) var pageAreaInsets = NSDirectionalEdgeInsets.zero

    var page: DocumentPage { DocumentPage(webview: webview) }

    /// Whether the page adds, moves and removes sheets, which brings the tools at the tabs.
    var takesSheets = false {
        didSet { updateTabs() }
    }

    /// Whether the current page's editing tools are ready.
    var isEditSessionReady = false

    /// Whether the page holds edits or marks that only it has, which leaving
    /// would lose.
    var hasUnsavedEdits = false {
        didSet {
            bar.saveButton.isEnabled = hasUnsavedEdits
            if hasUnsavedEdits != oldValue { documents?.changed() }
        }
    }

    /// Runs once the edit is ready.
    var whenEditIsReady: (() -> Void)?
    /// The password prompt went away without an answer.
    var waitsForThePassword = false

    private(set) lazy var readAloud = ReadAloud(page: page)

    /// Whether the edit starts as soon as the page is up: a document New just made.
    var editsWhenShown = false
    /// Other documents were on screen as this one opened. Where it does not open, they come back.
    var openedOverOthers = false

    /// Keeps checkpoints while the document is edited - see DocumentViewController+Autosave.
    var autosave: Autosave?
    /// What there is to say about unsaved changes, under the bar.
    let noticeBar = NoticeBar()
    /// Said once the edit is back after the page's process ended.
    var restoredNotice: String?
    /// The document shows its file, because the unsaved changes did not open.
    var restoreFailed = false

    /// Whether another app handed the document over, which gets the hint at What's new.
    var openedFromAnotherApp = false

    /// Whether that app handed over a copy. The first save says that its file stays as it was.
    var receivedAsCopy = false

    /// The hint at What's new while it is up.
    weak var whatsNewHint: WhatsNewHint?

    /// Whether the Pro offer was shown during this edit, so it shows once.
    var hasOfferedProForThisEdit = false

    /// The overview while it is open, and what it needs - see DocumentViewController+Overview.
    var overview: OverviewViewController?
    var overviewConstraints: [NSLayoutConstraint] = []
    /// The page at the window's edge, where no overview stands between them.
    var pageLeading: NSLayoutConstraint?
    /// The page a change leaves as the current one.
    var overviewTarget: Int?
    /// When the overview last moved the page, which then reports a page of its own.
    var overviewJumped = Date.distantPast

    /// The pass came during this edit, and the page still has Lite's editing scope. The scope is
    /// decided while translating, so leaving the edit renders the page again.
    var renderWhenEditEnds = false

    /// How many formula cells of each sheet the edits so far left out of date; said each time a
    /// number grows.
    var staleCells: [Int: Int] = [:]

    /// Whether the page may show old results of formulas. Only a new render takes that back: the
    /// counts go to zero as soon as a save or a copy takes the edits.
    var hasOldResults = false

    /// Puts the page that loads next back into the mode.
    var resumesEditAfterLoad = false
    private lazy var pageTabBarHeight = pageTabBar.heightAnchor.constraint(equalToConstant: 0)

    var isFullscreen = false

    /// The slide show runs, in landscape and without the bar - see ``startPresenting()``.
    var isPresenting = false
    /// The web view's place while reading, and while presenting: all there is under the banner.
    var readingConstraints: [NSLayoutConstraint] = []
    var presentingConstraints: [NSLayoutConstraint] = []
    var readingBackground: UIColor?
    /// The way out of a slide show, which has no bar.
    lazy var stopPresentingButton: UIButton = {
        let button = UIButton(type: .system)
        button.setImage(
            UIImage(
                systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28)),
            for: .normal)
        button.tintColor = .white.withAlphaComponent(0.7)
        button.accessibilityLabel = NSLocalizedString("present_end", comment: "")
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.addTarget(self, action: #selector(stopPresenting), for: .touchUpInside)

        return button
    }()
    /// Where the next page opens, until it has loaded.
    var positionToRestore: ReadingPosition?
    /// Whether the page is on its way to that place.
    var isGoingToPlace = false
    /// The slide on screen while presenting.
    var presentedSlide: Int?

    /// Whether the new render has painted; the cover also waits for the reader's place.
    var isNewRenderPainted = false

    /// odrcore's page, held back while the system has the first go.
    var corePageInReserve: URL?

    /// Whether this document has already ended in a message.
    var hasGivenUp = false

    /// A message raised before this controller was on screen.
    var failureAwaitingTheScreen: FailedToOpen?

    public var document: Document? {
        didSet {
            document?.delegate = self
            if document !== oldValue {
                tools.signature = nil
            }

            // set before the document opens, so its first render is at the reader's place
            if let document, document !== oldValue, let position = ReadingPositions.position(of: document.fileURL) {
                positionToRestore = position
                document.page = position.tab
            }

            if isViewLoaded {
                updateDocumentTitle()
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // first, because views are placed by it
        view.addLayoutGuide(pageArea)

        // Install targets and constraints once.
        pageTabBar.addTarget(self, action: #selector(pageSelected(sender:)), for: .valueChanged)
        webview.navigationDelegate = self
        webview.uiDelegate = self
        webview.scrollView.delegate = self
        updateHistoryGestures()

        setUpEditToolBar()
        barStack.insertArrangedSubview(readAloud.bar, at: 2)
        barStack.insertArrangedSubview(noticeBar, at: 3)
        setUpPageMessages()
        readingBackground = view.backgroundColor

        placeViews()
        // made here, as each puts views and gestures of its own on the screen
        _ = (search, cover, banner, pageTurning)

        // the chevron says where it goes; the words are for VoiceOver, which is
        // the one reader a glyph is no shorter for
        barButtonItem.accessibilityLabel = NSLocalizedString("back_to_documents", comment: "")
        setUpOpenDocuments()
        updateDocumentTitle()

        NotificationCenter.default.addObserver(
            self, selector: #selector(passUnlocked(_:)), name: Pass.didUnlock, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(trialChanged), name: Trial.didChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(reloadWhileReading), name: ReadingSettings.didChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(rememberPosition), name: UIApplication.willResignActiveNotification,
            object: nil)
        // before the app is in the background, where the page may not answer any more
        NotificationCenter.default.addObserver(
            self, selector: #selector(keepBeforeLeaving), name: UIApplication.willResignActiveNotification,
            object: nil)

        setUpMenu()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)

        guard isViewLoaded,
            traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory
        else {
            return
        }

        updatePageTabBarHeight()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        document?.webview = webview

        if !Features.showsAds {
            removeBanner()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        if let outcome = failureAwaitingTheScreen {
            failureAwaitingTheScreen = nil

            close(with: outcome)

            return
        }

        // the consent form is modal, so it has to wait for the window hierarchy - viewWillAppear
        // is too early
        startAds()

        // a document that rendered while the reader came up
        askAgainForThePassword()
        trialScreenMayBeDue()
    }

    /// The banner's size follows the orientation; the consent behind it does not.
    override func viewWillTransition(
        to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)

        guard Features.showsAds else { return }

        // afterwards, not alongside: the slot only has its new width once the rotation settled
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.banner.resize()
        }
    }

    /// Leave room around iOS 26 glass toolbar buttons.
    private static var toolBarMargin: CGFloat {
        if #available(iOS 26.0, *) {
            return 8
        }

        return 0
    }

    /// What the bar takes. A capsule is drawn to the bar's height, so a bar
    /// sized to the glyph alone leaves them touching both edges.
    private static var toolBarHeight: CGFloat {
        if #available(iOS 26.0, *) {
            return 50
        }

        return 44
    }

    private func placeViews() {
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        bannerSlot.translatesAutoresizingMaskIntoConstraints = false
        pageTabBar.translatesAutoresizingMaskIntoConstraints = false
        webview.translatesAutoresizingMaskIntoConstraints = false

        // above everything, the bar included: under it the banner stood
        // between the tools and the page they act on
        bannerSlot.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
        bannerSlot.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        bannerSlot.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor).isActive = true
        // no height here: that is bannerSlotHeight from the storyboard, which
        // BannerArea zeroes, and a second one would fight it

        barStack.topAnchor.constraint(equalTo: bannerSlot.bottomAnchor, constant: Self.toolBarMargin).isActive = true
        toolBar.heightAnchor.constraint(equalToConstant: Self.toolBarHeight).isActive = true

        searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
        searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        searchBar.topAnchor.constraint(equalTo: barStack.bottomAnchor, constant: Self.toolBarMargin).isActive =
            true

        pageAreaEdges = [
            pageArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor),
            pageArea.topAnchor.constraint(equalTo: searchBar.bottomAnchor),
            pageArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        NSLayoutConstraint.activate(pageAreaEdges)

        view.addSubview(sheetTools)
        NSLayoutConstraint.activate([
            pageTabBar.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
            tabsReachTheEdge,
            sheetTools.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor),
            sheetTools.topAnchor.constraint(equalTo: pageTabBar.topAnchor),
            sheetTools.bottomAnchor.constraint(equalTo: pageTabBar.bottomAnchor),
            pageTabBarHeight,
        ])

        // outside the toolbar stack: below search, or below the page
        topTabConstraints = [
            pageTabBar.topAnchor.constraint(equalTo: pageArea.topAnchor),
            webview.topAnchor.constraint(equalTo: pageTabBar.bottomAnchor),
            webview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        bottomTabConstraints = [
            webview.topAnchor.constraint(equalTo: pageArea.topAnchor),
            webview.bottomAnchor.constraint(equalTo: pageTabBar.topAnchor),
            pageTabBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ]
        readingConstraints = [
            webview.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
            webview.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor),
        ]
        pageLeading = readingConstraints[0]
        NSLayoutConstraint.activate(readingConstraints + topTabConstraints)
        presentingConstraints = [
            webview.topAnchor.constraint(equalTo: bannerSlot.bottomAnchor),
            webview.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webview.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webview.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ]

        view.addSubview(stopPresentingButton)
        NSLayoutConstraint.activate([
            stopPresentingButton.topAnchor.constraint(equalTo: bannerSlot.bottomAnchor, constant: 8),
            stopPresentingButton.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
        ])
    }

    /// How far down the bar reaches.
    var barBottom: CGFloat { searchBar.frame.maxY }

    /// Keeps the page off the window's edges, and `top` below the bar.
    func setPageArea(leading: CGFloat, trailing: CGFloat, top: CGFloat) {
        let insets = NSDirectionalEdgeInsets(top: top, leading: leading, bottom: 0, trailing: trailing)
        guard insets != pageAreaInsets else { return }

        pageAreaInsets = insets
        pageAreaEdges[0].constant = leading
        pageAreaEdges[1].constant = trailing
        pageAreaEdges[2].constant = top
        measurePage()
    }

    private func measurePage() {
        let isWide = view.bounds.width - pageAreaInsets.leading - pageAreaInsets.trailing >= EditToolBar.wideWidth
        guard isWide != isWidePage else { return }

        isWidePage = isWide
        placeOverview()
    }

    /// Under the page only where there are tabs: without them the page reaches the window's edge.
    func placeTabs() {
        guard !isPresenting else { return }

        let atBottom = isWideWindow && !pageTabBar.isHidden
        NSLayoutConstraint.deactivate(atBottom ? topTabConstraints : bottomTabConstraints)
        NSLayoutConstraint.activate(atBottom ? bottomTabConstraints : topTabConstraints)
        pageTabBar.fillsWidth = !isWideWindow
    }

    /// Before the browser opens the next document, which may be this one again.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        if isBeingDismissed {
            rememberPosition()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if isBeingDismissed || isMovingFromParent {
            readAloud.stop()
            if document != nil { letGo() }
        }
    }

    @objc func pageSelected(sender: PageTabBar) {
        guard let doc = document, let index = sender.selectedIndex, index != doc.page else { return }

        // the page holds the other sheet, and the edits of this one stay in it
        if doc.sheetsShareOnePage {
            doc.page = index
            return
        }

        guard doc.edit, hasUnsavedEdits else {
            switchPage(to: index)
            return
        }

        sender.selectedIndex = doc.page
        // the edits are only in the page, so leaving it discards them
        confirmLeavingEdits(
            save: {
                self.saveContent { success in
                    if success, !self.hasUnsavedEdits { self.switchPage(to: index, reloading: true) }
                }
            },
            // a failed save left its edits in the open document
            discard: {
                let reloading = doc.hasUnwrittenEdits
                self.dropChanges()
                self.switchPage(to: index, reloading: reloading)
            })
    }

    /// `reloading` renders the file again.
    func switchPage(to index: Int, reloading: Bool = false) {
        guard let doc = document else { return }

        resumesEditAfterLoad = doc.edit
        isEditSessionReady = false
        if reloading {
            doc.reload(page: index)
        } else {
            doc.page = index
        }
        pageTabBar.selectedIndex = doc.page
    }

    override var prefersStatusBarHidden: Bool {
        return isFullscreen || isPresenting
    }

    override var prefersHomeIndicatorAutoHidden: Bool { isPresenting }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isPresenting ? .landscape : super.supportedInterfaceOrientations
    }

    override var keyCommands: [UIKeyCommand]? {
        guard isPresenting else { return super.keyCommands }

        return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(stopPresenting))]
    }

    /// A swipe can go back to an archive listing. In an edit it would bypass the save
    /// prompt, and in a slide show or page-by-page view it competes with page turns.
    func updateHistoryGestures() {
        webview.allowsBackForwardNavigationGestures =
            !isEditingDocument && !isPresenting && document?.isSinglePage != true
    }

    /// Under the bar and above the progress line, so it reads as part of the bar.
    private func setUpEditToolBar() {
        tools.host = self
        editToolBar.onUndo = { [weak self] in
            guard let self else { return }
            self.undoTapped(self.bar.undoButton)
        }
        editToolBar.onRedo = { [weak self] in
            guard let self else { return }
            self.redoTapped(self.bar.redoButton)
        }
        sheetTools.onEdit = { [weak self] edit in self?.editSheet(edit) }
        sheetTools.isHidden = true

        barStack.insertArrangedSubview(editToolBar, at: 1)
    }

    private func updateTabs() {
        let count = pageTabBar.titles.count
        let offersTools = takesSheets && isEditingDocument
        // a single page needs no tab to switch to, but a workbook takes a second sheet
        pageTabBar.isHidden = count <= 1 && !offersTools
        sheetTools.isHidden = !offersTools
        (offersTools ? tabsReachTheEdge : tabsReachTheTools).isActive = false
        (offersTools ? tabsReachTheTools : tabsReachTheEdge).isActive = true
        sheetTools.show(sheet: document?.page ?? 0, of: count)
        updatePageTabBarHeight()
        placeTabs()
    }

    /// The name without its extension, as the document browser lists it.
    func updateDocumentTitle() {
        bar.titleLabel.text = document?.fileURL.deletingPathExtension().lastPathComponent
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let isWide = view.bounds.width >= EditToolBar.wideWidth
        if isWide != isWideWindow {
            isWideWindow = isWide
            bar.state.isWide = isWide
            placeTabs()
            // the tabs of a wide window are the sheets' overview
            if isWide, overview?.kind == .sheets { closeOverview() }
            placeOverview()
        }
        measurePage()

        bar.layOut(openDocuments: documents?.documents.count ?? 0)
        documents?.view.setNeedsLayout()
    }

    @IBAction func searchButton(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_search")
        AnalyticsManager.shared.report(AnalyticsConstants.eventSearch)

        search.open()
    }

    func documentEditingStarted(_ doc: Document) {
        whatsNewHint?.removeFromSuperview()
        readAloud.stop()
        isEditingDocument = true
        beginEditSession()
    }

    func documentEditingEnded(_ doc: Document) {
        page.stopEditing()
        view.endEditing(true)
        // what an open cell held goes with the edit
        if doc.restored == nil { autosave?.settled() }
        isEditingDocument = false
        updateOverview()
        tools.disarm()

        // what waited for the edit to end
        DispatchQueue.main.async { [weak self] in
            self?.trialScreenMayBeDue()
        }
    }

    func documentPagesChanged(_ doc: Document) {
        waitsForThePassword = false
        documents?.changed()
        let pageNames = doc.pageNames

        pageTabBar.titles = pageNames
        pageTabBar.selectedIndex = pageNames.isEmpty ? nil : doc.page

        updateTabs()
        updateOverview()
    }

    func documentSheetChanged(_ doc: Document) {
        readAloud.stop()
        page.show(sheet: doc.page)
        pageTabBar.selectedIndex = doc.page
        updateTabs()
    }

    /// The tab bar scales with the text size, so its height is whatever it
    /// currently needs.
    private func updatePageTabBarHeight() {
        pageTabBarHeight.constant = pageTabBar.isHidden ? 0 : pageTabBar.preferredHeight
    }
}
