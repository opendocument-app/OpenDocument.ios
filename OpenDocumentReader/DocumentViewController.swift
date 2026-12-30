import UIKit
import UniformTypeIdentifiers
import WebKit

// taken from: https://developer.apple.com/documentation/uikit/view_controllers/building_a_document_browser-based_app
class DocumentViewController: UIViewController, DocumentDelegate, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler, EditToolsHost
{

    private var browserTransition: DocumentBrowserTransitioningDelegate?
    /// Whether the document has been put on screen, which the Pro trial's screens wait for.
    private(set) var hasRenderedDocument = false
    /// The navigation that is putting a document on screen, as opposed to the
    /// "loading" or the error page. Nothing but a screenshot asks.
    private var documentNavigation: WKNavigation?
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
    private lazy var banner = BannerArea(slot: bannerSlot, height: bannerSlotHeight, in: view) { [weak self] in
        AnalyticsManager.shared.report("house_ad_tapped")

        self?.offerPass(nil)
    }
    private(set) lazy var cover = RenderCover(over: webview)
    private(set) lazy var pageTurning = PageTurning(
        page, isOnePageShown: { [weak self] in self?.document?.isSinglePage == true },
        isEditing: { [weak self] in self?.isEditingDocument == true })
    private let printer = DocumentPrinter()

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
    private var isEditingDocument = false {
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
    private func showTools(_ layout: EditToolBar.Layout?) {
        editToolBar.layout = layout
        bar.state.hasTools = layout != nil
    }

    /// The strip of tools under the bar while a document is edited.
    let tools = EditTools()
    var editToolBar: EditToolBar { tools.bar }

    /// New, move and delete, at the end of the sheet tabs while a workbook is edited.
    let sheetTools = SheetTools()
    /// The tabs stand under the bar on a phone, and under the page in a wide window.
    private var topTabConstraints: [NSLayoutConstraint] = []
    private var bottomTabConstraints: [NSLayoutConstraint] = []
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

    /// Runs once the edit is ready.
    var whenEditIsReady: (() -> Void)?
    /// The password prompt went away without an answer.
    private var waitsForThePassword = false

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
    private(set) weak var whatsNewHint: WhatsNewHint?

    /// Whether the Pro offer was shown during this edit, so it shows once.
    private var hasOfferedProForThisEdit = false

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
    private var renderWhenEditEnds = false

    /// How many formula cells the edits so far left out of date; said each
    /// time the number grows.
    private var staleCells = 0

    /// Puts the page that loads next back into the mode.
    private var resumesEditAfterLoad = false
    private lazy var pageTabBarHeight = pageTabBar.heightAnchor.constraint(equalToConstant: 0)

    private var isFullscreen = false

    /// The slide show runs, in landscape and without the bar - see ``startPresenting()``.
    private(set) var isPresenting = false
    /// The web view's place while reading, and while presenting: all there is under the banner.
    private var readingConstraints: [NSLayoutConstraint] = []
    private var presentingConstraints: [NSLayoutConstraint] = []
    private var readingBackground: UIColor?
    /// The way out of a slide show, which has no bar.
    private lazy var stopPresentingButton: UIButton = {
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
    private var positionToRestore: ReadingPosition?
    /// Whether the page is on its way to that place.
    private var isGoingToPlace = false
    /// The slide on screen while presenting.
    private var presentedSlide: Int?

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

    /// The capsule counts the days, or goes with the pass, during an edit too.
    @objc private func trialChanged() {
        editToolBar.trialDays = Trial.shared.daysLeft
    }

    /// Open served links in this web view and external links in their system app.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }

        if document?.serves(url) == true {
            webView.load(navigationAction.request)
        } else if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }

        return nil
    }

    /// Rendering is lazy, so main-frame HTTP failures count as document failures.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard navigationResponse.isForMainFrame, let doc = document else {
            decisionHandler(.allow)

            return
        }

        if !navigationResponse.canShowMIMEType {
            decisionHandler(.cancel)

            // the system could not draw it after all, so fall back to odrcore's
            if let page = corePageInReserve {
                corePageInReserve = nil

                documentNavigation = webview.load(URLRequest(url: page))

                return
            }

            giveUp(on: doc, with: .unsupported, code: 0)

            return
        }

        corePageInReserve = nil
        // the system's page is not odrcore's, and the place belongs to odrcore's
        if navigationResponse.response.url?.isFileURL == true {
            positionToRestore = nil
        }

        guard let response = navigationResponse.response as? HTTPURLResponse,
            response.statusCode >= 400,
            let url = response.url, doc.serves(url)
        else {
            decisionHandler(.allow)

            return
        }

        decisionHandler(.cancel)

        giveUp(on: doc, with: .broken, code: response.statusCode)
    }

    /// The page never arrived. Only what odrcore serves counts: a link out of a
    /// document that fails is the web's problem.
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        pageFailed(error)
    }

    private func pageFailed(_ error: Error) {
        guard let doc = document, let url = webview.url, doc.serves(url) else { return }
        guard !isOurOwnDoing(error) else { return }

        CrashManager.shared.log(error)

        giveUp(on: doc, with: .broken, code: (error as NSError).code)
    }

    /// Whether the reader stopped this load itself: turning a page cancels the
    /// one before it, and a response answered with `.cancel` lands here too.
    private func isOurOwnDoing(_ error: Error) -> Bool {
        let error = error as NSError

        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return true }

        // WebKitErrorFrameLoadInterruptedByPolicyChange, which has no constant
        return error.domain == "WebKitErrorDomain" && error.code == 102
    }

    /// The page that was read is gone.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        readAloud.stop()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        updateEditButton()
        updateSearchButton()

        if let documentNavigation, navigation === documentNavigation {
            if resumesEditAfterLoad {
                resumesEditAfterLoad = false
                if document?.edit == true { beginEditSession() }
            }

            hasRenderedDocument = true
            overviewRenewed()
            // rendered while presenting: the show uncovers the page itself
            if isPresenting {
                startSlideShow()
            } else {
                uncoverWhenPainted(navigation)
            }

            if ScreenshotMode.screen != nil { stageScreenshotWhenSettled(navigation) }

            if editsWhenShown {
                editsWhenShown = false
                if canEdit, document?.edit == false {
                    editDocument()
                }
            } else {
                offerKeptChanges()
            }

            // a document opened from another app gets the trial's screens once it is up
            trialScreenMayBeDue()
        }
    }

    /// A picture taken while the pages are laid out shows them half empty.
    private func stageScreenshotWhenSettled(_ navigation: WKNavigation) {
        page.waitUntilSettled { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.stageScreenshot()
        }
    }

    /// Puts the document into the state its screenshot is of, and only then
    /// says it is ready. A picture of a search is a picture of its hits.
    private func stageScreenshot() {
        switch ScreenshotMode.screen {
        // Use the text document for the search screenshot.
        case .text:
            let query = ScreenshotMode.query
            // the hits are the picture
            search.search(query) { [weak self] in
                guard let self else { return }

                ScreenshotMode.markReady(self.view)
            }

            return

        case .edit, .editLite:
            // ready once the tools are up, which `beginEditSession` says
            editDocument()

            return

        default:
            break
        }

        ScreenshotMode.markReady(view)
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

    /// The banner. This runs again on every reappearance, and after "Support us with ads".
    func startAds() {
        // one banner per screen: it belongs to the reader in front
        guard Features.showsAds, isInFront, viewIfLoaded?.window != nil else { return }

        banner.start(from: self)
    }

    /// Gives the banner to the reader that comes in front.
    func handOverBanner(to other: DocumentViewController) {
        guard other !== self else { return }

        banner.handOver(to: other.banner, of: other)
    }

    /// Whether a trial screen may go over the document: it has rendered, is not edited, and nothing
    /// else is over it.
    var isReadyForTrialScreen: Bool {
        let outer = parent ?? self

        return hasRenderedDocument && !isEditingDocument && document?.edit != true && !isPresenting
            && presentedViewController == nil
            && !outer.isBeingPresented && !outer.isBeingDismissed && viewIfLoaded?.window != nil
    }

    private func trialScreenMayBeDue() {
        (presentingViewController as? DocumentBrowserViewController)?.showTrialScreenIfDue()
        // a trial screen or a consent form goes first, and the hint waits for the next document
        showWhatsNewHintIfDue()
    }

    /// A hint over a document from another app points at What's new, once per release.
    private func showWhatsNewHintIfDue() {
        guard openedFromAnotherApp, isReadyForTrialScreen, ScreenshotMode.screen == nil,
            !Trial.shared.isScreenPending, !AdPrivacy.isBusy, !AdPrivacy.askedThisLaunch, WhatsNew.isHintDue()
        else { return }

        WhatsNew.markHinted()
        AnalyticsManager.shared.report("whats_new_hint")

        let hint = WhatsNewHint { [weak self] in
            guard let self, self.presentedViewController == nil, !self.isEditingDocument else { return }

            AnalyticsManager.shared.report("whats_new_hint_open")
            WhatsNewViewController.presentOnRequest(from: self)
        }
        whatsNewHint = hint
        hint.show(in: view, at: pageArea)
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
    private func placeTabs() {
        guard !isPresenting else { return }

        let atBottom = isWideWindow && !pageTabBar.isHidden
        NSLayoutConstraint.deactivate(atBottom ? topTabConstraints : bottomTabConstraints)
        NSLayoutConstraint.activate(atBottom ? bottomTabConstraints : topTabConstraints)
        pageTabBar.fillsWidth = !isWideWindow
    }

    /// The paid app and the pass have no ad.
    private func removeBanner() {
        banner.remove()
        placeOverview()
    }

    func openProOnAppStore() {
        // "Pay once" on the end screen leaves it unanswered, so it comes back
        ProAppPage.present(from: self) { [weak self] in self?.trialScreenMayBeDue() }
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
    private func switchPage(to index: Int, reloading: Bool = false) {
        guard let doc = document else { return }

        resumesEditAfterLoad = doc.edit
        isEditSessionReady = false
        if reloading || doc.servesOldPages {
            doc.reload(page: index)
        } else {
            doc.page = index
        }
        pageTabBar.selectedIndex = doc.page
    }

    func toggleFullscreen() {
        isFullscreen.toggle()

        AnalyticsManager.shared.report(isFullscreen ? "menu_fullscreen_enter" : "menu_fullscreen_leave")

        setNeedsStatusBarAppearanceUpdate()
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

    // MARK: - one page at a time

    /// The page plays the slides with their transitions and builds, in landscape: the bar, the
    /// strip and the search go.
    func startPresenting() {
        guard document != nil, !isPresenting else { return }

        AnalyticsManager.shared.report("menu_present")

        readAloud.stop()
        search.close()
        view.endEditing(true)
        closeOverview()
        whatsNewHint?.removeFromSuperview()
        coverPage(with: .black)
        showPresenting(true)
        // the show fills the window, not the part a zoomed page shows
        webview.scrollView.setZoomScale(webview.scrollView.minimumZoomScale, animated: false)
        startSlideShow()
    }

    /// Starts at the slide on screen, and uncovers the page once the show says it runs. A page
    /// still loading has no show yet, and starts one when it is there.
    private func startSlideShow() {
        page.startPresenting { [weak self] started in
            if started == false {
                self?.stopPresenting()
            }
        }
    }

    /// The page stays at the slide shown last.
    @objc func stopPresenting() {
        guard document != nil, isPresenting else { return }

        showPresenting(false)
        page.stopPresenting()
        cover.fade()
        trialScreenMayBeDue()
    }

    /// The show started, moved on, or ended by itself, as Escape does in the page.
    private func slideShowChanged(slide: Int?) {
        presentedSlide = slide
        guard isPresenting else { return }

        if slide != nil {
            cover.fade()
        } else {
            stopPresenting()
        }
    }

    private func showPresenting(_ presenting: Bool) {
        isPresenting = presenting

        if presenting {
            NSLayoutConstraint.deactivate(readingConstraints + topTabConstraints + bottomTabConstraints)
            NSLayoutConstraint.activate(presentingConstraints)
        } else {
            NSLayoutConstraint.deactivate(presentingConstraints)
            NSLayoutConstraint.activate(readingConstraints)
            placeTabs()
        }

        barStack.isHidden = presenting
        stopPresentingButton.isHidden = !presenting
        updateHistoryGestures()
        view.backgroundColor = presenting ? .black : readingBackground

        setNeedsStatusBarAppearanceUpdate()
        documents?.layOut()
        documents?.updateSystemBars()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        presentingViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if presenting {
                view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            } else if UIDevice.current.orientation.isPortrait {
                view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    /// A pdf or a text document one page at a time, or in one column again - see
    /// ``ReadingSettings/pdfPageByPage``.
    func togglePageByPage() {
        AnalyticsManager.shared.report("menu_page_by_page")

        let pageByPage = document?.isSinglePage != true
        let isPdf = document?.isPdf == true
        keepPlace { [weak self] in
            if isPdf {
                ReadingSettings.pdfPageByPage = pageByPage
            } else {
                ReadingSettings.textPageByPage = pageByPage
            }
            self?.document?.reload()
        }
    }

    /// The text of a text document a step larger or smaller, in the page as it is. Past either end
    /// nothing happens.
    func changeTextScale(larger: Bool) {
        let current = ReadingSettings.textScale
        let scales = ReadingSettings.textScales
        guard let scale = larger ? scales.first(where: { $0 > current }) : scales.last(where: { $0 < current })
        else { return }

        AnalyticsManager.shared.report(larger ? "menu_text_larger" : "menu_text_smaller")

        ReadingSettings.textScale = scale
        for reader in documents?.documents.compactMap(\.reader) ?? [self] where reader.document?.isTextDocument == true
        {
            reader.page.scaleText(to: scale)
        }
        showTextScaleInOpenMenu()
    }

    /// The menu stays open for the next step, so its title takes the new size there.
    private func showTextScaleInOpenMenu() {
        guard #available(iOS 16.0, *), let bar = toolBar else { return }

        func replaced(_ element: UIMenuElement) -> UIMenuElement {
            guard let menu = element as? UIMenu else { return element }
            if menu.identifier == Self.textScaleMenuIdentifier {
                return textScaleMenu()
            }

            return menu.replacingChildren(menu.children.map(replaced))
        }
        var views: [UIView] = [bar]
        while let view = views.popLast() {
            views += view.subviews
            for case let interaction as UIContextMenuInteraction in view.interactions {
                interaction.updateVisibleMenu { replaced($0) as? UIMenu ?? $0 }
            }
        }
    }

    /// A swipe can go back to an archive listing. In an edit it would bypass the save
    /// prompt, and in a slide show or page-by-page view it competes with page turns.
    private func updateHistoryGestures() {
        webview.allowsBackForwardNavigationGestures =
            !isEditingDocument && !isPresenting && document?.isSinglePage != true
    }

    /// Toggle editing, confirming unsaved changes before leaving.
    @IBAction func toggleEdit(_ sender: UIBarButtonItem) {
        if isEditingDocument {
            leaveEdit()
        } else {
            editDocument()
        }
    }

    /// Without changes the page on screen is the file, so the mode only goes
    /// off. With them: save, discard, or stay.
    func leaveEdit() {
        guard hasUnsavedEdits else {
            // the pass came during the edit and the Pro tools need a new render, or the file changed
            if renderWhenEditEnds || document?.isChangedOutside == true {
                keepPlace { [weak self] in self?.document?.endEdit(renderingAgain: true) }
            } else {
                document?.endEdit(renderingAgain: false)
            }

            return
        }

        let rendersAgain = rendersAfterSave
        confirmLeavingEdits(
            save: {
                self.saveContent { success in
                    guard success else { return }
                    self.askWhetherToRender(rendersAgain) { rendersAgain in
                        // typed while the save ran
                        guard !self.hasUnsavedEdits else { return self.leaveEdit() }
                        if rendersAgain {
                            self.keepPlace { self.document?.endEdit(renderingAgain: true) }
                        } else {
                            self.document?.endEdit(renderingAgain: false)
                        }
                    }
                }
            },
            discard: { self.discardChanges() })
    }

    private func confirmLeavingEdits(save: @escaping () -> Void, discard: @escaping () -> Void) {
        AnalyticsManager.shared.report("show_alert_unsaved_changes")

        let alert = UIAlertController(
            title: NSLocalizedString("alert_unsaved_changes", comment: ""),
            message: NSLocalizedString("alert_save_now", comment: ""), preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel) { [weak self] _ in
                self?.askAgainForThePassword()
            })
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("no", comment: ""), style: .destructive,
                handler: { _ in
                    AnalyticsManager.shared.report("alert_unsaved_changes_no")

                    discard()
                }))
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("yes", comment: ""), style: .default,
                handler: { _ in
                    AnalyticsManager.shared.report("alert_unsaved_changes_yes")

                    save()
                }))

        present(alert, animated: true)
    }

    /// Saves, and stays in the edit.
    @objc func saveTapped(_ sender: UIBarButtonItem) {
        saveAndStay()
    }

    @objc func undoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_undo")

        document.map { page.undo($0.pageEdits) }
    }

    @objc func redoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_redo")

        document.map { page.redo($0.pageEdits) }
    }

    /// Whether the page differs from the file once it is saved: a pdf's marks
    /// go into the file, formulas are computed, and a pass bought during the
    /// edit unlocks its tools.
    private var rendersAfterSave: Bool {
        bar.state.canMark || staleCells > 0 || renderWhenEditEnds
    }

    /// Whether to render again after a save: where `rendersAfterSave` said so
    /// before it, the page shows edits that were dropped, or a sheet can hold old results.
    private func askWhetherToRender(_ rendersAfterSave: Bool, then: @escaping (Bool) -> Void) {
        let rendersAfterSave = rendersAfterSave || document?.hasDroppedEdits == true
        guard !rendersAfterSave, let document, document.sheetsShareOnePage, document.pageNames.count > 1 else {
            then(rendersAfterSave)
            return
        }

        page.readsAcrossSheets(then)
    }

    func saveAndStay(completion: ((Bool) -> Void)? = nil) {
        // asked before the save, which resets the page's count of old formulas
        let rendersAgain = rendersAfterSave
        saveContent { success in
            guard success else {
                completion?(false)
                return
            }

            self.askWhetherToRender(rendersAgain) { rendersAgain in
                if rendersAgain {
                    // what came since the save stays in the page as it is
                    self.document?.pageHoldsEdits(stopping: true) { holds in
                        if !holds { self.renderAgainInTheEdit() }
                    }
                }

                completion?(true)
            }
        }
    }

    /// Reads the document again and goes on editing it, at the same place.
    func renderAgainInTheEdit() {
        resumesEditAfterLoad = true
        keepPlace { [weak self] in self?.document?.reload() }
    }

    /// Nothing can be asked of the page until it is rendered again.
    func pageDied() {
        isEditSessionReady = false
        readAloud.stop()
    }

    // MARK: - the editing tools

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

    private func setHistory(_ history: PageMessage.History) {
        bar.undoButton.isEnabled = history.canUndo
        bar.redoButton.isEnabled = history.canRedo
        editToolBar.setHistory(canUndo: history.canUndo, canRedo: history.canRedo)
    }

    private func setUpPageMessages() {
        webview.configuration.userContentController.add(
            PageMessageHandler(self), name: PageMessage.handlerName)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url, isDocumentPage(url),
            let message = PageMessage(message)
        else { return }

        switch message {
        case .ready:
            showTheSelectedSheet()
            goToPlace()
        case .editsChanged(let hasEdits, let history): editsChanged(hasEdits: hasEdits, history)
        case .marksChanged(let count, let history): marksChanged(count: count, history)
        case .turned(let page): pageTurned(to: page)
        case .cellsStale(let count): cellsGotStale(count)
        case .searched(let result): search.show(result)
        case .readAloud(let block): readAloud.receive(block)
        case .presenting(let slide): slideShowChanged(slide: slide)
        // a signature disarms itself once it is placed
        case .markerArmed(let marker): tools.showArmedMarker(marker)
        case .editRefused(let reason, let inSheet): editRefused(reason: reason, inSheet: inSheet)
        case .selectionChanged(let selection): tools.show(selection)
        case .caretMoved: tools.findTable()
        }
    }

    private func editsChanged(hasEdits: Bool, _ history: PageMessage.History) {
        hasUnsavedEdits = hasEdits || document?.hasUnwrittenEdits == true
        setHistory(history)
        autosave?.changed(isDirty: hasUnsavedEdits)
        // an undo can bring a sheet back, or take one
        readSheetNames()
        updateOverview()
        renderPicturesSoon()
    }

    private func marksChanged(count: Int, _ history: PageMessage.History) {
        hasUnsavedEdits = count > 0 || document?.hasUnwrittenEdits == true || document?.hasSavedMarks == true
        autosave?.changed(isDirty: hasUnsavedEdits)
        setHistory(history)
        updateOverview()
    }

    private func pageTurned(to page: Int?) {
        // the overview knows the page it went to
        if overviewJumped.timeIntervalSinceNow < -1 { updateOverview(follows: true) }

        guard let document, document.sheetsShareOnePage, let page, page != document.page else { return }

        readAloud.stop()
        document.sheetsChanged(document.pageNames, page: page)
    }

    private func cellsGotStale(_ count: Int) {
        if count > staleCells {
            // the free app computes totals on Save; Pro keeps them live
            let key = Features.advancedEditing ? "edit_cells_stale" : "edit_cells_stale_lite"
            let message = String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), count)
            showToast(message: message, seconds: 3)
        }
        staleCells = count
    }

    /// Turns the mode on in the page already on screen and shows its tools. A
    /// plain text file takes no formatting, so it gets no strip. A csv states
    /// that its cells take no style, so it gets only the row and column tools.
    private func beginEditSession() {
        tools.begin()
        hasOfferedProForThisEdit = false
        hasUnsavedEdits = document?.hasUnwrittenEdits == true
        startAutosave()
        sayWhatIsUnsaved()
        staleCells = 0
        isEditSessionReady = false
        setHistory(.init())

        if document?.isAnnotatable == true {
            showTools(.pdf)
            showToast("mark_hint", seconds: 2)
            editSessionReady()

            return
        }

        page.startEditing { [weak self] capabilities in
            guard let self, self.isEditingDocument else { return }

            let abilities = capabilities.abilities
            self.editToolBar.abilities = abilities
            self.showTools(self.tools.layout(for: capabilities))
            self.tools.findTable()
            // Lite's scope takes no sheet tools, which then offer Pro
            self.sheetTools.isLocked = !self.editToolBar.advancedEditing
            self.takesSheets =
                self.document?.sheetsShareOnePage == true
                && (abilities.gestures.contains("insertSheet") || self.sheetTools.isLocked)
            self.editSessionReady()
        }
    }

    /// Whether the page adds, moves and removes sheets, which brings the tools at the tabs.
    private(set) var takesSheets = false {
        didSet { updateTabs() }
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

    /// The names and the sheet shown, as the page has them after an edit.
    private func readSheetNames() {
        guard takesSheets, let document else { return }

        page.readSheets { [weak self, weak document] names, shown in
            guard let self, let document, document === self.document, document.sheetsShareOnePage else { return }

            let sheet = shown ?? document.page
            if names != document.pageNames || sheet != document.page {
                document.sheetsChanged(names, page: sheet)
            }
        }
    }

    /// A new sheet behind the one shown, or that one moved or gone. Undo takes it back.
    private func editSheet(_ edit: SheetTools.Edit) {
        guard unlocks(.sheet), let document else { return }

        AnalyticsManager.shared.report("edit_sheet_\(edit)")

        let sheet = document.page
        switch edit {
        case .add: page.change(.addSheet(at: sheet + 1))
        case .left: page.change(.moveSheet(from: sheet, to: sheet - 1))
        case .right: page.change(.moveSheet(from: sheet, to: sheet + 1))
        case .delete: page.change(.removeSheet(sheet))
        }
    }

    /// Whether the current page's editing tools are ready.
    private(set) var isEditSessionReady = false

    /// The tools are up, which is what a screenshot of an edit waits for.
    private func editSessionReady() {
        isEditSessionReady = true
        updateOverview()
        if let run = whenEditIsReady {
            whenEditIsReady = nil
            DispatchQueue.main.async(execute: run)
        }

        if ScreenshotMode.screen?.isEdit == true {
            ScreenshotMode.markReady(view)
        }
    }

    /// Whether the page holds edits or marks that only it has, which leaving
    /// would lose.
    private(set) var hasUnsavedEdits = false {
        didSet {
            bar.saveButton.isEnabled = hasUnsavedEdits
            if hasUnsavedEdits != oldValue { documents?.changed() }
        }
    }

    /// The page refused an edit. In Lite, an edit out of scope offers Pro: in
    /// a sheet that edit is a typed formula.
    func editRefused(reason: String, inSheet: Bool) {
        overviewTarget = nil

        if reason == "outOfScope", Features.advancedEditing, renderWhenEditEnds {
            showUnlockedEditing()

            return
        }

        if reason == "outOfScope", !Features.advancedEditing {
            guard !hasOfferedProForThisEdit else { return }
            hasOfferedProForThisEdit = true

            offerPro(inSheet ? .sheet : document?.isPresentation == true ? .slides : .formatting)

            return
        }

        let key: String
        switch reason {
        case "newLine": key = "edit_refused_new_line"
        case "formula": key = "edit_refused_formula"
        case "formulaInput": key = "edit_refused_formula_input"
        case "formulaInvalid": key = "edit_refused_formula_invalid"
        case "array": key = "edit_refused_array"
        case "rich", "shapes": key = "edit_refused_rich"
        case "readOnly": key = "edit_refused_read_only"
        case "range": key = "edit_refused_range"
        case "sheetCut": key = "edit_refused_sheet_cut"
        case "lastPage":
            key = document?.isPresentation == true ? "edit_refused_last_slide" : "edit_refused_last_page"
        default: key = "edit_refused_generic"
        }

        AnalyticsManager.shared.report("edit_refused", parameters: ["reason": reason])

        // the cut sheet is said once, as the edit starts, so it stays longer
        let seconds: Double = reason == "sheetCut" ? 3 : 1.5
        showToast(key, seconds: seconds)
    }

    /// Whether Pro's tools work in the page. Where not, says why: a pass bought during this edit
    /// unlocks them once the page is rendered again, and without one the gate comes.
    func unlocks(_ feature: ProFeature) -> Bool {
        if editToolBar.advancedEditing { return true }

        if Features.advancedEditing {
            showUnlockedEditing()
        } else {
            offerPro(feature)
        }

        return false
    }

    /// Says what Pro is for, and offers the yearly pass and the Pro app. The Lite app's one gate.
    private func offerPro(_ feature: ProFeature) {
        offerPass(PassViewController.Feature(name: "\(feature)", message: feature.message))
    }

    /// The yearly pass, with the Pro app beside it. From the gate, `feature` says what the user
    /// just tried; nil from every other way in.
    func offerPass(_ feature: PassViewController.Feature?) {
        PassViewController.present(from: self, feature: feature) { [weak self] in
            self?.openProOnAppStore()
        }
    }

    /// The pass is active, but the page still has Lite's editing scope.
    private func showUnlockedEditing() {
        renderWhenEditEnds = true

        showToast("pass_on_editing", seconds: 2.5)
    }

    /// Says thank you, or that a purchase is restored. Takes the ads away, and renders the
    /// document again for the Pro editing scope: at once while it is read, and after the edit
    /// otherwise, so that no edit is lost.
    @objc private func passUnlocked(_ notification: Notification) {
        guard viewIfLoaded?.window != nil else { return }

        removeBanner()

        let editing = document?.edit ?? false
        if editing {
            renderWhenEditEnds = true
        } else {
            reloadWhileReading()
        }

        // every open document takes it, and one says so
        guard isInFront else { return }

        let purchased = notification.userInfo?["purchased"] as? Bool ?? false
        AnalyticsManager.shared.report(purchased ? "pass_unlocked" : "pass_restored")

        let key: String
        switch (purchased, editing) {
        case (true, true): key = "pass_unlocked_editing"
        case (true, false): key = "pass_unlocked"
        case (false, true): key = "pass_restored_editing"
        case (false, false): key = "pass_restored"
        }

        // a toast cannot go over the sheet
        PassViewController.close(over: self) { [weak self] in
            guard let self else { return }

            self.showToast(key, seconds: 2.5)
        }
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

    /// Offered for the documents that can be edited, whether or not one is being
    /// edited right now — the button is the way both into an edit and out of it.
    private func updateEditButton() {
        let isTranslatedPage = webview.url.map(isDocumentPage) ?? false
        let isLocked = document?.isLockedByPassword ?? false
        let canMark = isTranslatedPage && (document?.isAnnotatable ?? false)
        bar.state.isLocked = isLocked
        bar.state.canMark = canMark
        bar.state.canEdit = isTranslatedPage && (document?.isEditable ?? false || isLocked || canMark)
        isEditingDocument = document?.edit ?? false
    }

    /// Whether the web view shows the document, not a message or the system's own rendering.
    var showsDocumentPage: Bool { webview.url.map(isDocumentPage) ?? false }

    /// An anchor in the document stays on the same page.
    private func isDocumentPage(_ url: URL) -> Bool {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return document?.result != nil && components?.url == document?.result
    }

    /// Ask the translated page whether it supports search.
    private func updateSearchButton() {
        guard let url = webview.url, isDocumentPage(url) else {
            canSearch = false
            return
        }

        page.canSearch { [weak self] canSearch in
            guard self?.webview.url == url else { return }
            self?.canSearch = canSearch
        }
    }

    @IBAction func searchButton(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_search")
        AnalyticsManager.shared.report(AnalyticsConstants.eventSearch)

        search.open()
    }

    @IBAction func returnToDocuments(_ sender: Any) {
        requestClose()
    }

    /// Back and opening another document share the same choice. Cancel or a failed save
    /// keeps this document open and never starts the next one.
    /// `goesHome`: Back leaves the other open documents behind, and a tab's cross shows the next.
    func requestClose(goesHome: Bool = true, then finish: (() -> Void)? = nil) {
        if let sheet = presentedViewController {
            sheet.dismiss(animated: false) { [weak self] in self?.requestClose(goesHome: goesHome, then: finish) }

            return
        }

        guard holdsUnsavedEdits else {
            closeCurrentDocument(goesHome: goesHome, then: finish)

            return
        }

        confirmLeavingEdits(
            save: {
                self.afterRestoring {
                    self.saveContent { success in
                        guard success else { return }
                        // typed while the save ran
                        guard !self.hasUnsavedEdits else {
                            return self.requestClose(goesHome: goesHome, then: finish)
                        }
                        self.closeCurrentDocument(goesHome: goesHome, then: finish)
                    }
                }
            },
            discard: {
                self.dropChanges()
                self.closeCurrentDocument(goesHome: goesHome, then: finish)
            })
    }

    /// Close and release the document before dismissing the reader, so
    /// viewDidDisappear does not close it a second time.
    func closeCurrentDocument(goesHome: Bool = true, then finish: (() -> Void)? = nil) {
        rememberPosition()
        // a restored document that never got to its edit keeps its changes, as does one that failed
        if !hasGivenUp, document?.restored == nil || document?.edit == true { autosave?.settled() }
        releaseChanges()
        whenEditIsReady = nil
        document?.close()
        document = nil

        let browser = presentingViewController as? DocumentBrowserViewController
        // a file that never showed, or would not open, is no moment to ask for a rating
        let wasRead = hasRenderedDocument && !hasGivenUp
        let closed = { (isHome: Bool) in
            finish?()
            guard isHome else { return }

            // what waited for the document to close; the trial may end here too
            Trial.shared.refresh()
            browser?.showTrialScreenIfDue()
            if wasRead {
                StoreReviewHelper.noteDocumentRead()
                browser?.askForReviewIfEarned()
            }
        }
        if let documents {
            documents.closed(self, goesHome: goesHome, then: closed)
        } else {
            dismiss(animated: true) { closed(true) }
        }
    }

    /// The reader's menu at its button, built as it opens: what to do with the file, reading, the
    /// look of the page as checkmarks, then the edition's own row.
    private func setUpMenu() {
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.menuSections() ?? [])
            }
        ])
    }

    func menuSections() -> [UIMenuElement] {
        let file = UIMenu(
            options: .displayInline,
            children: [
                UIAction(
                    title: NSLocalizedString("menu_share", comment: ""),
                    image: UIImage(systemName: "square.and.arrow.up")
                ) { [weak self] _ in self?.shareDocument() },
                UIAction(
                    title: NSLocalizedString("menu_cloud_print", comment: ""),
                    image: UIImage(systemName: "printer")
                ) { [weak self] _ in self?.printDocument() },
            ])
        // side by side, as on Android's sheet
        if #available(iOS 16.0, *) {
            file.preferredElementSize = .medium
        }

        var reading: [UIMenuElement] = []
        if canReadAloud {
            reading.append(
                UIAction(
                    title: NSLocalizedString("menu_read_aloud", comment: ""),
                    image: UIImage(systemName: "speaker.wave.2")
                ) { [weak self] _ in
                    AnalyticsManager.shared.report("menu_tts")
                    self?.documents?.stopReadingAloud()
                    self?.readAloud.start()
                })
        }
        if document?.isPresentation == true, !isEditingDocument {
            reading.append(
                UIAction(
                    title: NSLocalizedString("menu_present", comment: ""),
                    image: UIImage(systemName: "play.rectangle")
                ) { [weak self] _ in self?.startPresenting() })
        }
        if let overviewKind {
            reading.append(
                UIAction(title: overviewKind.title, image: UIImage(systemName: overviewKind.symbol)) {
                    [weak self] _ in self?.openOverview()
                })
        }
        reading.append(
            UIAction(
                title: NSLocalizedString("menu_fullscreen", comment: ""),
                image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")
            ) { [weak self] _ in self?.toggleFullscreen() })

        // a new render drops an edit, so the look changes while reading
        var look: [UIMenuElement] = []
        if !isEditingDocument {
            // a page on its own has no borders to show
            if document?.isTextDocument == true, document?.isSinglePage != true {
                look.append(
                    lookToggle("menu_page_borders", isOn: ReadingSettings.pageBorders) {
                        ReadingSettings.pageBorders.toggle()
                    })
            }
            if document?.isPdf == true || document?.isTextDocument == true {
                look.append(
                    lookToggle("menu_page_by_page", isOn: document?.isSinglePage == true) { [weak self] in
                        self?.togglePageByPage()
                    })
            }
            if traitCollection.userInterfaceStyle == .dark {
                look.append(
                    lookToggle("menu_documents_light", isOn: ReadingSettings.keepsDocumentsLight) {
                        ReadingSettings.keepsDocumentsLight.toggle()
                    })
            }
        }

        var sections: [UIMenuElement] = [file]
        for group in [openDocumentsMenu(), reading, look] where !group.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: group))
        }
        if document?.isTextDocument == true, !isEditingDocument {
            sections.append(textScaleMenu())
        }

        // saving is the button in the bar; discarding is here
        if isEditingDocument {
            sections.append(
                UIMenu(
                    options: .displayInline,
                    children: [
                        UIAction(
                            title: NSLocalizedString("menu_discard_changes", comment: ""),
                            image: UIImage(systemName: "arrow.uturn.backward"), attributes: .destructive
                        ) { [weak self] _ in self?.discardChanges() }
                    ]))
        }

        // last, as on Android: Lite's pass. Pro has paid already. During the trial it counts the
        // days left
        if Pass.shared.offersSupport {
            sections.append(
                UIMenu(
                    options: .displayInline,
                    children: [
                        UIAction(
                            title: Trial.shared.daysLeft.map(Trial.counter(days:))
                                ?? NSLocalizedString("menu_support", comment: ""),
                            image: UIImage(systemName: "heart")
                        ) { [weak self] _ in
                            AnalyticsManager.shared.report("menu_support")
                            self?.offerPass(nil)
                        }
                    ]))
        }

        return sections
    }

    private static let textScaleMenuIdentifier = UIMenu.Identifier("text-size")

    /// Smaller and larger, side by side, under the size. The menu stays up, as one step is seldom
    /// enough.
    private func textScaleMenu() -> UIMenu {
        func step(_ title: String, _ symbol: String, _ larger: Bool) -> UIAction {
            let action = UIAction(
                title: NSLocalizedString(title, comment: ""), image: UIImage(systemName: symbol)
            ) { [weak self] _ in self?.changeTextScale(larger: larger) }
            if #available(iOS 16.0, *) {
                action.attributes.insert(.keepsMenuPresented)
            }

            return action
        }
        let menu = UIMenu(
            title: NSLocalizedString("text_size", comment: "") + " · "
                + ReadingSettings.percent(ReadingSettings.textScale),
            identifier: Self.textScaleMenuIdentifier,
            options: .displayInline,
            children: [
                step("tool_size_smaller", "textformat.size.smaller", false),
                step("tool_size_larger", "textformat.size.larger", true),
            ])
        if #available(iOS 16.0, *) {
            menu.preferredElementSize = .medium
        }

        return menu
    }

    /// A checkmark row, without an icon: the mark is what it shows.
    private func lookToggle(_ title: String, isOn: Bool, toggle: @escaping () -> Void) -> UIAction {
        let action = UIAction(title: NSLocalizedString(title, comment: "")) { _ in
            toggle()
        }
        action.state = isOn ? .on : .off

        return action
    }

    /// The file as it is on disk, to another app or a contact.
    func shareDocument() {
        guard let url = document?.fileURL else { return }

        AnalyticsManager.shared.report("menu_share")

        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.barButtonItem = menuButton
        present(share, animated: true)
    }

    /// The look or editing scope changed. Keep the page in view across the new render.
    @objc private func reloadWhileReading() {
        guard let document, !isEditingDocument, document.result != nil else { return }

        // before the place is known, so the old page is what stays on screen
        coverPage()
        keepPlace { [weak self] in
            guard let self, let document = self.document else { return }

            self.switchPage(to: document.page, reloading: true)
        }
    }

    /// Not during an edit, nor for a page the system draws.
    var canReadAloud: Bool {
        guard let document, document.hasText, !isEditingDocument else { return false }

        return webview.url.map(isDocumentPage) ?? false
    }

    /// Reads the document off disk again, which drops the edit, and leaves edit
    /// mode with it — the only way back to reading without saving.
    func discardChanges() {
        AnalyticsManager.shared.report("menu_edit_discard")

        dropChanges()
        keepPlace { [weak self] in self?.document?.edit = false }
    }

    func saveContent(completion: ((Bool) -> Void)?) {
        AnalyticsManager.shared.report("menu_edit_save")

        guard let doc = document else {
            completion?(false)

            return
        }

        guard !doc.needsNewPlace else {
            saveToNewPlace(completion: completion)

            return
        }

        doc.save(to: doc.fileURL, for: .forOverwriting) { success in
            guard success else { return self.saySaved(false, completion: completion) }

            // the page goes on taking edits while a save is written
            doc.pageHoldsEdits { holds in
                self.hasUnsavedEdits = holds || doc.hasUnwrittenEdits
                self.autosave?.settled()
                if self.hasUnsavedEdits { self.autosave?.changed(isDirty: true) }
                if doc.edit { self.sayWhatIsUnsaved() }
                self.saySaved(true, completion: completion)
            }
        }
    }

    /// The file is not the one the edits began with, so they go to a place the reader picks, and
    /// the document goes on there.
    private func saveToNewPlace(completion: ((Bool) -> Void)?) {
        exportCopy { [weak self] place in
            guard let self, let document = self.document, let place else {
                completion?(false)

                return
            }

            document.move(to: place)
            self.receivedAsCopy = false
            self.saveContent(completion: completion)
        }
    }

    private func saySaved(_ success: Bool, completion: ((Bool) -> Void)?) {
        let message: String
        let color: UIColor
        var seconds = 1.5
        if success, document?.hasDroppedEdits == true {
            self.receivedAsCopy = false
            message = NSLocalizedString("edits_dropped", comment: "")
            color = .orange
            seconds = 4
        } else if success, self.receivedAsCopy {
            self.receivedAsCopy = false
            message = NSLocalizedString("toast_edit_status_saved_copy", comment: "")
            color = .green
            seconds = 4
        } else if success {
            message = NSLocalizedString("toast_edit_status_saved", comment: "")
            color = .green
        } else {
            message = NSLocalizedString("toast_error_save_failed", comment: "")
            color = .red
        }

        self.showToast(message: message, seconds: seconds, color: color) {
            completion?(success)
        }
    }

    func editDocument() {
        guard document?.isLockedByPassword != true else {
            AnalyticsManager.shared.report("menu_edit_encrypted")
            showToast("edit_refused_encrypted", seconds: 2.5)

            return
        }

        // still on its way to the screen
        guard document?.result != nil else { return }

        AnalyticsManager.shared.report("menu_edit")

        document?.edit = true
    }

    func printDocument() {
        AnalyticsManager.shared.report("menu_print")

        if let document, document.isPrintablePdf, !hasUnsavedEdits {
            printer.print(document, from: webview, asFile: true)
        } else {
            page.preparePrint { [weak self] in
                guard let self else { return }

                self.printer.print(self.document, from: self.webview, asFile: false)
            }
        }
    }

    /// Loading and error pages follow system appearance.
    private func loadMessage(_ body: String) {
        webview.loadHTMLString(
            "<html><head><meta name=\"color-scheme\" content=\"light dark\"></head><body>\(body)</body></html>",
            baseURL: nil)
    }

    func documentUpdateContent(_ doc: Document) {
        guard let url = doc.result else {
            // a new render: it takes the editing scope there is now
            renderWhenEditEnds = false
            if editToolBar.advancedEditing != Features.advancedEditing {
                editToolBar.advancedEditing = Features.advancedEditing
            }
            editToolBar.trialDays = Trial.shared.daysLeft

            coverPage()
            documentNavigation = nil
            loadMessage("<h1>\(NSLocalizedString("loading", comment: ""))</h1>")

            return
        }

        // another tab than the one that was left has no place to go back to
        if positionToRestore?.tab != doc.page {
            positionToRestore = nil
        }
        isGoingToPlace = false
        // its first paint is at the page already, or at the sheet
        let page = doc.sheetsShareOnePage ? (doc.page > 0 ? doc.page : nil) : positionToRestore?.place.pageToOpen
        if doc.sheetsShareOnePage {
            // 1.57 and before had a page per sheet, so its place says no sheet
            positionToRestore?.place.page = doc.page
        }

        // the system gets the first go, with odrcore's page kept in reserve
        if systemDrawsItBetter(doc) {
            corePageInReserve = ReadingPosition.url(url, at: page)

            canEdit = false
            bar.state.canMark = false
            canSearch = false
            documentNavigation = webview.loadFileURL(doc.fileURL, allowingReadAccessTo: doc.fileURL)

            return
        }

        documentNavigation = self.webview.load(URLRequest(url: ReadingPosition.url(url, at: page)))
    }

    // MARK: - the page while it is rendered again

    /// Whether the new render has painted; the cover also waits for the reader's place.
    private var isNewRenderPainted = false

    /// Keeps what is on screen until ``uncoverWhenPainted(_:)``: a document's page, not "loading" or
    /// a message. Or the colour of the next one, where the web view changes shape.
    private func coverPage(with color: UIColor? = nil) {
        if let color {
            cover.show(color)
        } else if hasRenderedDocument, documentNavigation != nil {
            cover.showPage(over: webview.underPageBackgroundColor)
        } else {
            cover.staysUp()
        }
        // one already up waits for this render, not the one before
        isNewRenderPainted = false
    }

    /// Once the page's pages are shown and a frame has been drawn with them. odrcore hides a
    /// paginated document until its first pages fill the view.
    private func uncoverWhenPainted(_ navigation: WKNavigation) {
        guard cover.isUp else { return }

        page.waitUntilPainted { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.isNewRenderPainted = true
            self.uncoverIfSettled()
        }
    }

    /// A page going back to its top is there already.
    private func uncoverIfSettled() {
        guard isNewRenderPainted, !isGoingToPlace else { return }

        cover.fade()
    }

    // MARK: - where the reader left the document

    /// A tab tapped while the page was loading could not turn it.
    private func showTheSelectedSheet() {
        guard let document, document.sheetsShareOnePage else { return }

        if positionToRestore?.place.page != document.page {
            positionToRestore = nil
        }
        page.show(firstSheet: document.page)
    }

    /// Takes the page to where the reader was. The cover stays until it is there.
    private func goToPlace() {
        guard let place = positionToRestore?.place else { return }

        positionToRestore = nil
        guard !place.isTop else { return }

        isGoingToPlace = true
        let navigation = documentNavigation
        page.go(to: place) { [weak self] in
            guard let self, navigation === self.documentNavigation else { return }

            self.isGoingToPlace = false
            self.uncoverIfSettled()
        }
    }

    /// Hands over where the reader is in odrcore's page on screen. Nil for a page of the system's
    /// and for a message.
    func readPosition(_ then: @escaping (ReadingPosition?) -> Void) {
        // a page still loading is not where the reader is yet
        if let positionToRestore {
            then(positionToRestore)

            return
        }
        guard let document, let webview, let url = webview.url, isDocumentPage(url) else {
            then(nil)

            return
        }

        let tab = document.page
        page.readPlace { place in
            then(place.map { ReadingPosition(tab: tab, place: $0) })
        }
    }

    /// Runs `change`, which renders the document again, so that it opens at the place on screen.
    func keepPlace(_ change: @escaping () -> Void) {
        let document = document
        readPosition { [weak self] position in
            guard let self, self.document === document else { return }

            self.positionToRestore = position
            change()
        }
    }

    /// The next render of `document` opens there.
    func returnTo(_ position: ReadingPosition, in document: Document) {
        positionToRestore = position
        document.page = position.tab
    }

    @objc func rememberPosition() {
        guard let file = document?.fileURL else { return }

        readPosition { position in
            guard let position else { return }

            ReadingPositions.remember(position, of: file)
        }
    }

    /// Loads the page again after its process ended. A dead page cannot say where the reader is, so
    /// it opens at the place known last.
    func showPageAgain() {
        pageDied()
        guard let document, document.result != nil else { return }

        if isPresenting { coverPage(with: .black) }
        if isPresenting, let presentedSlide {
            positionToRestore = ReadingPosition(tab: document.page, place: .init(page: presentedSlide))
        } else {
            positionToRestore = ReadingPositions.position(of: document.fileURL)
        }
        documentUpdateContent(document)
    }

    /// Prefer WebKit for HTML, iWork and composite archives, with odrcore as fallback.
    private func systemDrawsItBetter(_ doc: Document) -> Bool {
        let ext = doc.fileURL.pathExtension.lowercased()

        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return false }

        return Self.webPageTypes.contains(where: type.conforms(to:))
            || Self.iWorkExtensions.contains(ext)
            || (doc.isArchive && type.conforms(to: .compositeContent))
    }

    /// Both, because `public.xhtml` conforms to xml rather than to html — and
    /// xml is what a flat ODF is, which odrcore does render.
    private static let webPageTypes: [UTType] = [.html, UTType("public.xhtml")].compactMap { $0 }

    private static let iWorkExtensions: Set<String> = ["pages", "numbers", "key"]

    /// odrcore's page, held back while the system has the first go.
    private var corePageInReserve: URL?

    /// The question went away with what came over it.
    func askAgainForThePassword() {
        if waitsForThePassword, presentedViewController == nil, let document { documentEncrypted(document) }
    }

    func documentEncrypted(_ doc: Document) {
        // asked once it is in front
        waitsForThePassword = true
        guard isInFront else { return }

        // the document is opened before the reader is on screen, which then asks
        guard viewIfLoaded?.window != nil else { return }

        let alert = UIAlertController(
            title: NSLocalizedString("toast_error_password_protected", comment: ""), message: "", preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.isSecureTextEntry = true
            textField.textContentType = .password
        }
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("cancel", comment: ""), style: .cancel,
                handler: { [weak self] _ in
                    // nothing was opened, so there is nothing to ask about
                    self.map { $0.closeCurrentDocument(goesHome: !$0.openedOverOthers) }
                }))
        alert.addAction(
            UIAlertAction(
                title: NSLocalizedString("ok", comment: ""), style: .default,
                handler: { [weak self, weak alert] _ in
                    self?.waitsForThePassword = false
                    self?.document?.password = alert?.textFields?.first?.text ?? ""
                }))

        self.present(alert, animated: true, completion: nil)
    }

    func documentLoadingError(_ doc: Document, error: Error) {
        let code = (error as NSError).code
        let outcome: FailedToOpen
        switch error {
        case CoreWrapperError.unsupportedFileType:
            outcome = .unsupported
        case CoreWrapperError.undecryptable:
            // no password opens one of these, so asking for one would only ask again
            outcome = .locked
        default:
            outcome = .broken
        }

        giveUp(on: doc, with: outcome, code: code)
    }

    /// Nothing left to try: close the reader and say why. Runs once, so a page
    /// failing afterwards cannot dismiss a reader that has gone.
    func giveUp(on doc: Document, with outcome: FailedToOpen, code: Int) {
        guard !hasGivenUp else { return }
        hasGivenUp = true

        progressBar.isHidden = true
        documentNavigation = nil
        cover.fade()

        AnalyticsManager.shared.report(
            "load_error",
            parameters: [
                "code": code,
                AnalyticsConstants.paramItemName: doc.shortenedDocumentUrl,
                // attention: wrong for extensions like ".pages.zip"
                AnalyticsConstants.paramContentType: doc.fileURL.pathExtension.lowercased(),
            ])

        close(with: outcome)
    }

    /// Dismisses the reader and shows the message over the browser. A file that
    /// fails before this controller is on screen waits for the screen.
    private func close(with outcome: FailedToOpen) {
        guard viewIfLoaded?.window != nil else {
            failureAwaitingTheScreen = outcome

            return
        }

        // taken before the dismiss, which is what takes this controller off it
        let host = presentingViewController
        let documents = documents

        closeCurrentDocument(goesHome: !openedOverOthers) {
            (documents?.failureHost ?? host ?? self).presentFailure(outcome)
        }
    }

    /// Whether this document has already ended in a message.
    private var hasGivenUp = false

    /// A message raised before this controller was on screen.
    private var failureAwaitingTheScreen: FailedToOpen?

    func documentLoadingStarted(_ doc: Document) {
        progressBar.isHidden = false
        progressBar.observedProgress = doc.loadProgress
        isEditSessionReady = false
        isEditingDocument = doc.edit

        // neither is known until the page it produces is loaded
        canEdit = false
        bar.state.canMark = false
        canSearch = false
    }

    func documentLoadingCompleted(_ doc: Document) {
        AnalyticsManager.shared.report("load_odf_success")

        progressBar.isHidden = true

        let fileType = doc.fileURL.pathExtension.lowercased()

        AnalyticsManager.shared.report(
            "load_success",
            parameters: [
                AnalyticsConstants.paramItemName: doc.shortenedDocumentUrl,
                AnalyticsConstants.paramContentType: fileType,
            ])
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

/// Keeps the reader's place whenever a scroll ends, for a page that ends without a word.
extension DocumentViewController: UIScrollViewDelegate {

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { rememberPosition() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        rememberPosition()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        rememberPosition()
    }
}
