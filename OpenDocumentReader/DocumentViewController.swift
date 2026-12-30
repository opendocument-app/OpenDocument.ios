import PhotosUI
import StoreKit
import UIKit
import UIKit.UIPrinter
import UniformTypeIdentifiers
import WebKit

// taken from: https://developer.apple.com/documentation/uikit/view_controllers/building_a_document_browser-based_app
class DocumentViewController: UIViewController, DocumentDelegate, UISearchBarDelegate,
    SKStoreProductViewControllerDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler,
    UIColorPickerViewControllerDelegate, UIGestureRecognizerDelegate, PHPickerViewControllerDelegate
{

    private var browserTransition: DocumentBrowserTransitioningDelegate?
    /// The slot's height from the storyboard, which ``hideBannerSlot()`` zeroes.
    private var bannerSlotShownHeight: CGFloat = 0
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

    /// The document's name, sitting in the bar's empty middle.
    let documentTitleLabel = DocumentTitleLabel()

    /// The bar as the storyboard has it, taken before anything is removed, since
    /// that is the only moment every button is there to be read.
    private lazy var toolBarItems: [UIBarButtonItem] = toolBar.items ?? []

    /// Whether the document on screen can be edited and searched. Neither button
    /// stays in the bar when it cannot be used.
    var canEdit = false { didSet { updateToolBar() } }
    /// Whether the document is a pdf that takes marks.
    private var canMark = false {
        didSet {
            updateEditButtonRole()
            updateToolBar()
        }
    }
    private var isEditingDocument = false {
        didSet {
            updateEditButtonRole()
            updateToolBar()
            updateHistoryGestures()

            if !isEditingDocument {
                editToolBar.layout = nil
                takesSheets = false
            }
        }
    }

    /// Takes the last edit back. Only in the bar while editing.
    lazy var undoButton: UIBarButtonItem = makeEditButton(
        symbol: "arrow.uturn.backward", label: "edit_undo", action: #selector(undoTapped(_:)))

    /// Puts it back.
    lazy var redoButton: UIBarButtonItem = makeEditButton(
        symbol: "arrow.uturn.forward", label: "edit_redo", action: #selector(redoTapped(_:)))

    /// Saves the edit, and stays in it. Only in the bar while editing.
    lazy var saveButton: UIBarButtonItem = makeEditButton(
        symbol: "square.and.arrow.down", label: "action_edit_save", action: #selector(saveTapped(_:)))

    /// The bar holds what is done to the document; the strip what is done to
    /// the text. All three start off: a fresh page has nothing to write.
    private func makeEditButton(symbol: String, label: String, action: Selector) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: UIImage(systemName: symbol), style: .plain, target: self, action: action)
        item.accessibilityLabel = NSLocalizedString(label, comment: "")
        item.isEnabled = false

        return item
    }

    private func makeSpacer() -> UIBarButtonItem {
        let item = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        item.width = 10

        return item
    }

    private lazy var undoButtonSpacer: UIBarButtonItem = makeSpacer()
    private lazy var redoButtonSpacer: UIBarButtonItem = makeSpacer()
    private lazy var saveButtonSpacer: UIBarButtonItem = makeSpacer()

    /// The strip of tools under the bar while a document is edited.
    let editToolBar = EditToolBar()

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

    /// The tabs of a wide window and the number of a phone - see DocumentViewController+Documents.
    let documentTabs = DocumentTabs()
    let documentNumber = DocumentNumber()
    /// Runs once the edit is ready.
    var whenEditIsReady: (() -> Void)?
    /// The password prompt went away without an answer.
    private var waitsForThePassword = false

    private(set) lazy var readAloud = ReadAloud(webview: webview)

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
    private(set) weak var whatsNewHint: UIButton?

    /// Whether the selection shows a highlight, or in a sheet a fill, as the
    /// page last said.
    private var selectionHasHighlight = false

    /// The text colour of the selection as the page last said, nil where the runs disagree.
    private var selectionColor: String?

    /// Which tool the system colour picker was opened for.
    private var colorPickerTool: EditToolBar.Tool?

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
    var canSearch = false {
        didSet {
            updateToolBar()

            if !canSearch {
                hideSearchBar()
            }
        }
    }

    /// Fills the banner slot when no ad does. Sits on top of `bannerSlot` rather than in the
    /// layout chain, so the slot keeps its height and nothing below it moves.
    private let houseAdView = HouseAdView()

    private var adSlot: AdSlot?

    /// The place of the selected hit and the number of hits, below the search bar.
    let searchCountLabel = UILabel()
    private let searchCountPill = UIView()

    private var searchBarHeightWhenShown: NSLayoutConstraint?
    private var searchBarHeightWhenHidden: NSLayoutConstraint?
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
    /// Taps on the sides and sideways swipes, which turn a page shown on its own.
    private var pageTurnGestures: [UIGestureRecognizer] = []

    /// Where the next page opens, until it has loaded.
    private var positionToRestore: ReadingPosition?
    /// Whether the page is on its way to that place.
    private var isGoingToPlace = false
    /// The slide on screen while presenting.
    private var presentedSlide: Int?

    /// The signature in use here, which holds for this document even if it is not kept.
    private var signature: [[Double]]?

    public var document: Document? {
        didSet {
            document?.delegate = self
            if document !== oldValue {
                signature = nil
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

        searchBar.delegate = self
        searchBar.showsCancelButton = true
        searchBarHeightWhenShown = searchBar.heightAnchor.constraint(equalToConstant: 56)
        searchBarHeightWhenHidden = searchBar.heightAnchor.constraint(equalToConstant: 0)
        setUpSearchCount()

        setUpEditToolBar()
        barStack.insertArrangedSubview(readAloud.bar, at: 2)
        barStack.insertArrangedSubview(noticeBar, at: 3)
        setUpPageMessages()
        setUpPageTurning()
        setUpRenderCover()
        readingBackground = view.backgroundColor

        setVCconstraints()
        hideSearchBar()

        // the chevron says where it goes; the words are for VoiceOver, which is
        // the one reader a glyph is no shorter for
        barButtonItem.accessibilityLabel = NSLocalizedString("back_to_documents", comment: "")
        updateEditButtonRole()

        setUpEditButtons()
        setUpDocumentTitle()

        // nothing is editable or searchable until a page says so
        updateToolBar()

        bannerSlotShownHeight = bannerSlotHeight.constant
        setUpHouseAd()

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

    private func setUpHouseAd() {
        houseAdView.isHidden = true
        houseAdView.translatesAutoresizingMaskIntoConstraints = false
        houseAdView.onTap = { [weak self] in
            AnalyticsManager.shared.report("house_ad_tapped")

            self?.offerPass(nil)
        }

        view.addSubview(houseAdView)

        NSLayoutConstraint.activate([
            houseAdView.leadingAnchor.constraint(equalTo: bannerSlot.leadingAnchor),
            houseAdView.trailingAnchor.constraint(equalTo: bannerSlot.trailingAnchor),
            houseAdView.topAnchor.constraint(equalTo: bannerSlot.topAnchor),
            houseAdView.bottomAnchor.constraint(equalTo: bannerSlot.bottomAnchor),
        ])
    }

    /// Open served links in this web view and external links in their system app.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }

        if CoreWrapper.isServedURL(url) {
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
            let url = response.url, CoreWrapper.isServedURL(url)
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
        guard let doc = document, let url = webview.url, CoreWrapper.isServedURL(url) else { return }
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

    /// Resolves once the pages have not been laid out for half a second, or after ten seconds.
    private static let settledScript = """
        await new Promise(function (done) {
            var start = performance.now(), quietSince = start;
            (function check() {
                var now = performance.now();
                var root = document.querySelector('[data-odr-pagination=true]');
                var busy = !innerHeight || (root && (root.hasAttribute('aria-busy')
                    || !root.classList.contains('odr-pagination-shown')));
                if (busy) { quietSince = now; }
                if (now - quietSince > 500 || now - start > 10000) { done(); } else { setTimeout(check, 50); }
            })();
        });
        """

    /// A picture taken while the pages are laid out shows them half empty.
    private func stageScreenshotWhenSettled(_ navigation: WKNavigation) {
        webview.callAsyncJavaScript(
            Self.settledScript, arguments: [:], in: nil, in: .page
        ) { [weak self] _ in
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
            showSearchBar()
            searchBar.text = query
            // the hits are the picture, not a keyboard sitting over them
            searchBar.resignFirstResponder()

            // Wait for search results before marking the screenshot ready.
            callSearch("odr.search", with: query) { [weak self] in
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
            hideBannerSlot()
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
        trialScreenMayBeDue()
    }

    /// The banner, and the consent form in front of it where no answer is on file. Once per
    /// reader: this runs again on every reappearance, and after "Support us with ads".
    func startAds() {
        // one banner per screen: it belongs to the reader in front
        guard Features.showsAds, adSlot == nil, isInFront, viewIfLoaded?.window != nil else { return }

        let slot = AdSlot()
        slot.onNoAd = { [weak self] in self?.showHouseAd() }
        slot.onAd = { [weak self] in self?.houseAdView.isHidden = true }
        adSlot = slot

        bannerSlot.isHidden = false
        bannerSlotHeight.constant = bannerSlotShownHeight

        slot.start(in: bannerSlot, from: self)
    }

    /// Gives the banner to the reader that comes in front, as it is.
    func handOverBanner(to other: DocumentViewController) {
        guard let slot = adSlot, other !== self, other.adSlot == nil else { return }

        adSlot = nil
        other.adSlot = slot
        slot.onNoAd = { [weak other] in other?.showHouseAd() }
        slot.onAd = { [weak other] in other?.houseAdView.isHidden = true }
        other.bannerSlot.isHidden = false
        other.bannerSlotHeight.constant = other.bannerSlotShownHeight
        slot.move(to: other.bannerSlot, from: other)
        if !houseAdView.isHidden { other.showHouseAd() }
        houseAdView.isHidden = true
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

        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.title = NSLocalizedString("whats_new_hint_see", comment: "")
        configuration.subtitle = NSLocalizedString("whats_new_hint", comment: "")
        configuration.titleAlignment = .center
        let hint = UIButton(configuration: configuration)
        hint.accessibilityIdentifier = "whats-new-hint"
        hint.addAction(
            UIAction { [weak self, weak hint] _ in
                hint?.removeFromSuperview()
                guard let self, self.presentedViewController == nil, !self.isEditingDocument else { return }

                AnalyticsManager.shared.report("whats_new_hint_open")
                WhatsNewViewController.presentOnRequest(from: self)
            }, for: .primaryActionTriggered)

        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: pageArea.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
        ])
        hint.titleLabel?.numberOfLines = 0
        whatsNewHint = hint

        // VoiceOver reads it out and keeps it until it is used
        guard !UIAccessibility.isVoiceOverRunning else {
            UIAccessibility.post(notification: .layoutChanged, argument: hint)

            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak hint] in
            UIView.animate(withDuration: 0.3, animations: { hint?.alpha = 0 }) { _ in hint?.removeFromSuperview() }
        }
    }

    /// The banner's size follows the orientation; the consent behind it does not.
    override func viewWillTransition(
        to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)

        guard Features.showsAds else { return }

        // afterwards, not alongside: the slot only has its new width once the rotation settled
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.adSlot?.resize()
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

    func setVCconstraints() {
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
        // hideBannerSlot zeroes, and a second one would fight it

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

    /// The paid app and the pass have no ad and no house ad either, so the slot collapses.
    private func hideBannerSlot() {
        // A pass can arrive while a banner is waiting to retry. Release its timer and view.
        adSlot = nil
        bannerSlot.subviews.forEach { $0.removeFromSuperview() }
        houseAdView.isHidden = true
        bannerSlot.isHidden = true
        bannerSlotHeight.constant = 0.0
        placeOverview()
    }

    /// Show the local Pro promotion when no ad is available.
    private func showHouseAd() {
        houseAdView.rotate()

        houseAdView.isHidden = false

        AnalyticsManager.shared.report("house_ad_shown")
    }

    func openProOnAppStore() {
        // OpenDocument.droid's name for the same intent
        AnalyticsManager.shared.report(AnalyticsConstants.eventAddToCart)

        let store = SKStoreProductViewController()
        store.delegate = self

        // presented over the document rather than sending the user out to the App Store app
        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: Constants.proAppStoreId]) {
            loaded, error in
            if let error {
                CrashManager.shared.log(error)
            }

            DispatchQueue.main.async {
                guard loaded else {
                    // the end screen was answered with nothing, so it comes back
                    self.trialScreenMayBeDue()

                    return
                }

                self.present(store, animated: true)
            }
        }
    }

    func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
        // "Pay once" on the end screen leaves it unanswered, so it comes back
        viewController.dismiss(animated: true) { [weak self] in
            self?.trialScreenMayBeDue()
        }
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
        hideSearchBar()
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
        webview.evaluateJavaScript("window.odr && odr.presentation ? odr.presentation.start() : null") {
            [weak self] started, _ in
            if started as? Bool == false {
                self?.stopPresenting()
            }
        }
    }

    /// The page stays at the slide shown last.
    @objc func stopPresenting() {
        guard document != nil, isPresenting else { return }

        showPresenting(false)
        run("window.odr && odr.presentation && odr.presentation.stop()")
        uncoverPage()
        trialScreenMayBeDue()
    }

    /// The show started, moved on, or ended by itself, as Escape does in the page.
    private func slideShowChanged(isRunning: Bool) {
        guard isPresenting else { return }

        if isRunning {
            uncoverPage()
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
            reader.run("window.odr && odr.setTextScale && odr.setTextScale(\(scale))")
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

    private func setUpPageTurning() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(pageTapped(_:)))
        let next = UISwipeGestureRecognizer(target: self, action: #selector(pageSwiped(_:)))
        next.direction = .left
        let previous = UISwipeGestureRecognizer(target: self, action: #selector(pageSwiped(_:)))
        previous.direction = .right

        pageTurnGestures = [tap, next, previous]
        for gesture in pageTurnGestures {
            gesture.delegate = self
            webview.addGestureRecognizer(gesture)
        }
    }

    /// A page shown on its own and not zoomed in: a zoomed page pans instead. During an edit a tap
    /// sets the caret or a mark, and only a swipe turns the page - see ``swipePage(by:)``.
    private func turnsPages(by gesture: UIGestureRecognizer) -> Bool {
        let scrollView = webview.scrollView
        let isFree = !isEditingDocument || gesture is UISwipeGestureRecognizer

        return document?.isSinglePage == true && isFree
            && scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !pageTurnGestures.contains(gestureRecognizer) || turnsPages(by: gestureRecognizer)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        pageTurnGestures.contains(gestureRecognizer)
    }

    /// The left third goes back, the right third on; the middle is the page's own.
    @objc private func pageTapped(_ gesture: UITapGestureRecognizer) {
        let x = gesture.location(in: webview).x
        let third = webview.bounds.width / 3

        if x < third {
            turnPage(by: -1)
        } else if x > 2 * third {
            turnPage(by: 1)
        }
    }

    /// A swipe to the left brings the next page in from the right.
    @objc private func pageSwiped(_ gesture: UISwipeGestureRecognizer) {
        swipePage(by: gesture.direction == .left ? 1 : -1)
    }

    /// During an edit a drag may also be the handle of a selection or the stroke of an armed pen
    /// or marker, and the page stays for both.
    func swipePage(by offset: Int) {
        guard isEditingDocument else {
            turnPage(by: offset)

            return
        }

        run(
            """
            (function () {
                var e = odr.editing, a = odr.annotation;
                if (!getSelection().isCollapsed || (e && e.getTool()) || (a && a.getTool())) { return; }
                odr.setPage(odr.getPage() + \(offset));
            })()
            """)
    }

    /// Past either end the page stays.
    func turnPage(by offset: Int) {
        run("window.odr && odr.setPage && odr.setPage(odr.getPage() + \(offset))")
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        findAll(searchText: "")
        hideSearchBar()
    }

    func searchBarResultsListButtonClicked(_ searchBar: UISearchBar) {
        if let searchText = searchBar.text {
            findNext(searchText: searchText)
        }
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        findAll(searchText: searchText)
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

    /// A pdf keeps its marks in the annotator, not in the editor.
    @objc func undoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_undo")

        run(canMark ? "odr.annotation.undo()" : "odr.editing.undo()")
    }

    @objc func redoTapped(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_edit_redo")

        run(canMark ? "odr.annotation.redo()" : "odr.editing.redo()")
    }

    /// Whether the page differs from the file once it is saved: a pdf's marks
    /// go into the file, formulas are computed, and a pass bought during the
    /// edit unlocks its tools.
    private var rendersAfterSave: Bool {
        canMark || staleCells > 0 || renderWhenEditEnds
    }

    /// Whether a formula reads another sheet. The page computes only the sheet
    /// that is edited, so such a formula keeps its old result there.
    private static let readsAcrossSheets = """
        Array.from(document.querySelectorAll('[data-odr-reads]')).some(function (cell) {
            var sheet = cell.closest('[data-odr-sheet]');
            return cell.getAttribute('data-odr-reads').split(' ').some(function (box) {
                return box !== '' && sheet !== null && box.split(',')[0] !== sheet.getAttribute('data-odr-sheet');
            });
        })
        """

    /// Whether to render again after a save: where `rendersAfterSave` said so
    /// before it, the page shows edits that were dropped, or a sheet can hold old results.
    private func askWhetherToRender(_ rendersAfterSave: Bool, then: @escaping (Bool) -> Void) {
        let rendersAfterSave = rendersAfterSave || document?.hasDroppedEdits == true
        guard !rendersAfterSave, let document, document.sheetsShareOnePage, document.pageNames?.count ?? 0 > 1 else {
            then(rendersAfterSave)
            return
        }

        webview.evaluateJavaScript(Self.readsAcrossSheets) { answer, _ in
            then(answer as? Bool ?? false)
        }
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
        editToolBar.layout = nil
        editToolBar.advancedEditing = Features.advancedEditing
        editToolBar.trialDays = Trial.shared.daysLeft
        editToolBar.onTap = { [weak self] tool in self?.editToolTapped(tool) }
        editToolBar.onBadgeTap = { [weak self] in self?.proBadgeTapped() }
        editToolBar.onChoice = { [weak self] tool, choice in self?.editToolChose(tool, choice) }
        editToolBar.onPalette = { [weak self] tool, source in self?.toolHeld(tool, from: source) }
        editToolBar.onUndo = { [weak self] in
            guard let self else { return }
            self.undoTapped(self.undoButton)
        }
        editToolBar.onRedo = { [weak self] in
            guard let self else { return }
            self.redoTapped(self.redoButton)
        }
        sheetTools.onEdit = { [weak self] edit in self?.editSheet(edit) }
        sheetTools.isHidden = true

        barStack.insertArrangedSubview(editToolBar, at: 1)
    }

    private func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
        editToolBar.setHistory(canUndo: canUndo, canRedo: canRedo)
    }

    /// Hears from the page: the log, a refusal, the style under the caret.
    /// odrcore's page calls the handler itself, see `CoreWrapper`.
    private func setUpPageMessages() {
        webview.configuration.userContentController.add(
            WeakScriptMessageHandler(self), name: CoreWrapper.pageMessageName)
    }

    /// Each message is one JSON `{type, detail}` string.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
            let url = message.frameInfo.request.url, isDocumentPage(url),
            let json = message.body as? String, let data = json.data(using: .utf8),
            let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = envelope["type"] as? String
        else { return }

        let detail = envelope["detail"] as? [String: Any] ?? [:]

        switch type {
        case "ready":
            showTheSelectedSheet()
            goToPlace()

        case "editChange":
            hasUnsavedEdits = detail["dirty"] as? Bool ?? false || document?.hasUnwrittenEdits == true
            setHistory(canUndo: detail["canUndo"] as? Bool ?? false, canRedo: detail["canRedo"] as? Bool ?? false)
            autosave?.changed(isDirty: hasUnsavedEdits)
            // an undo can bring a sheet back, or take one
            readSheetNames()
            updateOverview()
            renderPicturesSoon()

        case "pageChange":
            // the overview knows the page it went to
            if overviewJumped.timeIntervalSinceNow < -1 { updateOverview(follows: true) }
            guard let document, document.sheetsShareOnePage, let page = detail["page"] as? Int else { break }
            if page != document.page {
                readAloud.stop()
                document.sheetsChanged(document.pageNames ?? [], page: page)
            }

        case "annotationChange":
            let count = detail["count"] as? Int ?? 0
            hasUnsavedEdits = count > 0 || document?.hasUnwrittenEdits == true || document?.hasSavedMarks == true
            autosave?.changed(isDirty: hasUnsavedEdits)
            setHistory(canUndo: detail["canUndo"] as? Bool ?? false, canRedo: detail["canRedo"] as? Bool ?? false)
            updateOverview()

        case "cellsStale":
            let count = (detail["cells"] as? [Any])?.count ?? 0
            if count > staleCells {
                // the free app computes totals on Save; Pro keeps them live
                let key = Features.advancedEditing ? "edit_cells_stale" : "edit_cells_stale_lite"
                let message = String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), count)
                showToast(controller: self, message: message, seconds: 3)
            }
            staleCells = count

        case "searchChange":
            showSearchCount(
                detail["count"] as? Int ?? 0, current: detail["current"] as? Int ?? -1,
                complete: detail["complete"] as? Bool ?? true)

        case "readAloud":
            readAloud.receive(detail)

        case "presentationChange":
            presentedSlide = detail["slide"] as? Int
            slideShowChanged(isRunning: detail["running"] as? Bool ?? false)

        case "annotationToolChange":
            // a signature disarms itself once it is placed
            showArmedMarker(detail["tool"] as? String)

        case "editRefused":
            editRefused(reason: detail["reason"] as? String ?? "", inSheet: detail["sheet"] != nil)

        case "annotationRefused":
            editRefused(reason: detail["reason"] as? String ?? "", inSheet: false)

        case "selectionChange":
            let style = detail
            editToolBar.setPressed(.bold, style["bold"] as? Bool ?? false)
            editToolBar.setPressed(.italic, style["italic"] as? Bool ?? false)
            editToolBar.setPressed(.underline, style["underline"] as? Bool ?? false)
            editToolBar.setPressed(.strikethrough, style["strikethrough"] as? Bool ?? false)

            // the highlight's bar and the size follow the selection; the text colour's bar
            // keeps the colour a tap applies
            // a cell has a fill where text has a highlight, and a strip shows
            // one of the two tools
            let paint = style["highlight"] as? String ?? style["fill"] as? String
            selectionHasHighlight = paint != nil
            editToolBar.setPressed(.highlight, selectionHasHighlight)
            editToolBar.setPressed(.fill, selectionHasHighlight)
            if let paint {
                setHighlightColor(UIColor(hex: paint))
            }
            selectionColor = style["color"] as? String
            editToolBar.setFontSize(
                (style["size"] as? String).map { $0.hasSuffix("pt") ? String($0.dropLast(2)) : $0 })
            editToolBar.setAlignment((style["align"] as? String).flatMap(EditToolBar.Alignment.init(rawValue:)))
            editToolBar.setPressed(.raised, style["position"] as? String == "super")
            editToolBar.setPressed(.lowered, style["position"] as? String == "sub")
            editToolBar.setPressed(.bullets, style["list"] as? String == "unordered")
            editToolBar.setPressed(.numbering, style["list"] as? String == "ordered")
            editToolBar.setListLevel(style["list"] is String ? style["level"] as? Int : nil)
            editToolBar.setList(
                style: (style["listLabel"] as? [String: Any]).flatMap(EditToolBar.ListStyle.init),
                // a key without a number counts on; no key has no numbers to start
                restarts: style.keys.contains("listStart") ? style["listStart"] is Int : nil)
            editToolBar.setFont(style["font"] as? String)

        case "caretChange":
            findTable()

        default:
            break
        }
    }

    /// Turns the mode on in the page already on screen and shows its tools. A
    /// plain text file takes no formatting, so it gets no strip. A csv states
    /// that its cells take no style, so it gets only the row and column tools.
    private func beginEditSession() {
        // the count as it is now, before the layout builds the strip
        editToolBar.trialDays = Trial.shared.daysLeft
        hasOfferedProForThisEdit = false
        hasUnsavedEdits = document?.hasUnwrittenEdits == true
        startAutosave()
        sayWhatIsUnsaved()
        staleCells = 0
        selectionHasHighlight = false
        selectionColor = nil
        isEditSessionReady = false
        setHistory(canUndo: false, canRedo: false)
        showArmedPen(nil)
        showArmedMarker(nil)

        if document?.isAnnotatable == true {
            editToolBar.layout = .pdf
            updateToolBar()
            showToast(controller: self, message: NSLocalizedString("mark_hint", comment: ""), seconds: 2)
            editSessionReady()

            return
        }

        // the page tells of the selection's style only, so the caret is followed here
        let script = """
            odr.editing.enable();
            if (!window.appFollowsCaret) {
                window.appFollowsCaret = true;
                var appCaretTimer = 0;
                document.addEventListener('selectionchange', function () {
                    clearTimeout(appCaretTimer);
                    appCaretTimer = setTimeout(function () {
                        webkit.messageHandlers.\(CoreWrapper.pageMessageName).postMessage(
                            JSON.stringify({ type: 'caretChange' }));
                    }, 100);
                });
            }
            (function (page) {
                return { sheets: page.sheets, formats: page.editing.formats, gestures: page.editing.gestures };
            })(odr.getCapabilities())
            """

        webview.evaluateJavaScript(script) { [weak self] page, _ in
            guard let self, self.isEditingDocument else { return }

            let page = page as? [String: Any]
            let formats = page?["formats"] as? [String] ?? []
            let gestures = Set(page?["gestures"] as? [String] ?? [])
            self.editToolBar.abilities = EditToolBar.Abilities(gestures: gestures, formats: Set(formats))
            self.editToolBar.layout = self.editLayout(
                hasSheets: page?["sheets"] as? Bool == true, formats: formats)
            self.findTable()
            // Lite's scope takes no sheet tools, which then offer Pro
            self.sheetTools.isLocked = !self.editToolBar.advancedEditing
            self.takesSheets =
                self.document?.sheetsShareOnePage == true
                && (gestures.contains("insertSheet") || self.sheetTools.isLocked)
            self.updateToolBar()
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

        webview.evaluateJavaScript("[odr.editing.sheetNames(), odr.getPage()]") {
            [weak self, weak document] answer, _ in
            guard let self, let document, document === self.document, document.sheetsShareOnePage,
                let answer = answer as? [Any], answer.count == 2,
                let names = answer[0] as? [String], !names.isEmpty
            else { return }

            let page = answer[1] as? Int ?? document.page
            if names != document.pageNames || page != document.page {
                document.sheetsChanged(names, page: page)
            }
        }
    }

    /// A new sheet behind the one shown, or that one moved or gone. Undo takes it back.
    private func editSheet(_ edit: SheetTools.Edit) {
        guard editToolBar.advancedEditing else {
            if Features.advancedEditing {
                showUnlockedEditing()
            } else {
                offerPro(.sheet)
            }

            return
        }
        guard let document else { return }

        AnalyticsManager.shared.report("edit_sheet_\(edit)")

        let page = document.page
        switch edit {
        case .add: run("odr.editing.insertSheet({ index: \(page + 1) })")
        case .left: run("odr.editing.moveSheet({ sheet: \(page), index: \(page - 1) })")
        case .right: run("odr.editing.moveSheet({ sheet: \(page), index: \(page + 1) })")
        case .delete: run("odr.editing.removeSheet({ sheet: \(page) })")
        }
    }

    /// Whether the caret is in a table of a text, which the page does not report.
    private func findTable() {
        guard editToolBar.layout == .text else { return }

        let script = """
            (function () {
                var s = getSelection(), n = s && s.rangeCount ? s.getRangeAt(0).startContainer : null;
                var e = n && (n.nodeType === 1 ? n : n.parentElement);
                return !!(e && e.closest('table'));
            })()
            """
        webview.evaluateJavaScript(script) { [weak self] inside, _ in
            guard let self, self.editToolBar.layout == .text else { return }

            self.editToolBar.isInTable = inside as? Bool ?? false
        }
    }

    /// The tools for what the page takes. Markdown keeps bold, but no colour.
    private func editLayout(hasSheets: Bool, formats: [String]) -> EditToolBar.Layout? {
        if document?.isPlainText == true { return nil }
        if hasSheets { return formats.isEmpty ? .values : .sheet }
        if document?.isPresentation == true { return .presentation }
        if document?.isDrawing == true { return .drawing }

        return formats.contains("color") ? .text : .markdown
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
            saveButton.isEnabled = hasUnsavedEdits
            if hasUnsavedEdits != oldValue { documents?.changed() }
        }
    }

    /// The gate is on the tool, not the mode: what Lite does not sell offers
    /// Pro, and the highlighter beside it works in every edition.
    private func editToolTapped(_ tool: EditToolBar.Tool) {
        if !tool.isFree, !editToolBar.advancedEditing {
            // bought during this edit: the tools unlock once the page is rendered again
            if Features.advancedEditing {
                showUnlockedEditing()
            } else {
                offerPro(canMark ? .pdf : isSheetLayout ? .sheet : textFeature)
            }

            return
        }

        switch tool {
        case .bold, .italic, .underline, .strikethrough, .raised, .lowered, .bullets, .numbering:
            run("odr.editing.toggle('\(tool.pageName ?? "")')")
        case .textColor:
            // where the colour would show no change, the tap opens the palette: before one is
            // picked, as the bar starts near black, and on text that has it
            let hex = editToolBar.color(of: .textColor).hexString
            if !editToolBar.hasPickedColor(of: .textColor) || hex == selectionColor {
                editToolBar.openPalette(.textColor)
            } else {
                run("odr.editing.format({ color: '\(hex)' })")
            }
        case .highlight, .fill:
            // off where the selection shows one, else on in the current colour
            run(
                "odr.editing.format({ \(paintKey(of: tool)): \(selectionHasHighlight ? "null" : "'\(editToolBar.color(of: tool).hexString)'") })"
            )
        case .markHighlight, .markUnderline, .markStrikeOut, .markSquiggly, .markDraw, .markErase:
            pressMarker(tool, recolor: false)
        case .outdent, .indent:
            run("odr.editing.shiftIndent(\(tool == .outdent))")
        case .restart:
            run("odr.editing.format({ listStart: \(editToolBar.restartsNumbering == true ? "null" : "1") })")
        case .draw, .erase:
            pressPen(tool)
        case .picture:
            // a slide and a drawing take one without a caret
            if document?.isPresentation == true || document?.isDrawing == true {
                pickPicture()
            } else {
                atTheCaret { [weak self] in self?.pickPicture() }
            }
        case .comment:
            atTheCaret { [weak self] in self?.askForComment() }
        case .pages, .slideOverview:
            openOverview()
        case .sign:
            pressSignature()
        default:
            break
        }
    }

    /// The capsule in front of the Pro tools: during the trial the counter, which leads to the pass;
    /// after it the gate, as a dimmed tool does.
    private func proBadgeTapped() {
        if Trial.shared.daysLeft != nil {
            offerPass(nil)

            return
        }

        if Features.advancedEditing {
            showUnlockedEditing()
        } else {
            offerPro(canMark ? .pdf : isSheetLayout ? .sheet : textFeature)
        }
    }

    /// The key `odr.editing.format` takes for the colour behind the text: a
    /// cell has a fill, and text has a highlight.
    private func paintKey(of tool: EditToolBar.Tool) -> String {
        tool == .fill ? "fill" : "highlight"
    }

    /// The colour the highlight button turns on; the selection's own where it has one. In a sheet
    /// the fill button takes its place, and this colour.
    private func setHighlightColor(_ color: UIColor) {
        editToolBar.setColor(.highlight, color)
        editToolBar.setColor(.fill, color)
    }

    /// What a tool holds besides its tap.
    private func toolHeld(_ tool: EditToolBar.Tool, from source: UIView) {
        if tool == .sign {
            drawSignature()
        } else {
            showPalette(for: tool, from: source)
        }
    }

    /// The palette from the colour tool that was held. The page's own colours join once it has
    /// listed them.
    private func showPalette(for tool: EditToolBar.Tool, from source: UIView) {
        guard presentedViewController == nil else { return }

        let palette = ColorPalette(title: tool.label, noneLabel: tool.noneLabel) { [weak self] choice in
            self?.editToolChose(tool, choice)
        }
        palette.popoverPresentationController?.sourceView = source
        palette.popoverPresentationController?.sourceRect = source.bounds
        present(palette, animated: true)

        webview.evaluateJavaScript("window.odr && odr.editing ? odr.editing.documentColors() : []") {
            [weak palette] result, _ in
            let hexes = (result as? [Any] ?? []).compactMap { $0 as? String }.filter {
                $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
            }
            palette?.showPageColors(hexes)
        }
    }

    /// A tap on a marker, or a new colour for it (`recolor`).
    private func pressMarker(_ tool: EditToolBar.Tool, recolor: Bool) {
        guard let name = tool.pageName else { return }

        let script =
            "odr.annotation.\(recolor ? "recolor" : "press")('\(name)', { color: \(editToolBar.color(of: tool).deviceRGB), width: 2 })"

        webview.evaluateJavaScript(script) { [weak self] armed, error in
            if let error {
                CrashManager.shared.log(error)
            }

            self?.showArmedMarker(armed as? String)
        }
    }

    /// Arms the pen or the eraser of a document, or puts it down where it is armed.
    private func pressPen(_ tool: EditToolBar.Tool, keepsArmed: Bool = false) {
        guard let name = tool.pageName else { return }

        // the caret goes with the keyboard, which would stand over the page that is drawn on
        let script = """
            (function () {
                var e = odr.editing, on = \(keepsArmed) || e.getTool() !== '\(name)';
                e.setPen({ color: '\(editToolBar.color(of: .draw).hexString)', width: '2pt' });
                e.setTool(on ? '\(name)' : null);
                if (e.getTool() && document.activeElement) { document.activeElement.blur(); }
                return e.getTool();
            })()
            """
        webview.evaluateJavaScript(script) { [weak self] armed, error in
            if let error {
                CrashManager.shared.log(error)
            }

            self?.showArmedPen(armed as? String)
        }
    }

    private func showArmedPen(_ armed: String?) {
        for tool in [EditToolBar.Tool.draw, .erase] {
            editToolBar.setPressed(tool, tool.pageName == armed)
        }
    }

    private func showArmedMarker(_ armed: String?) {
        for tool in EditToolBar.Layout.marks {
            editToolBar.setPressed(tool, tool.pageName != nil && tool.pageName == armed)
        }
    }

    private func editToolChose(_ tool: EditToolBar.Tool, _ choice: EditToolBar.Choice) {
        switch (tool, choice) {
        case (.fontSize, .size(let size)):
            run("odr.editing.format({ size: '\(size)pt' })")
        case (.textColor, .color(let hex?)):
            editToolBar.setColor(.textColor, UIColor(hex: hex))
            run("odr.editing.format({ color: '\(hex)' })")
        case (.font, .font(let name)):
            let quoted = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            run("odr.editing.format({ font: '\(quoted)' })")
        case (.listStyle, .listStyle(let style)):
            // outside a list of its kind, the style starts one
            let kind = style.format == nil ? "unordered" : "ordered"
            let starts = !editToolBar.isPressed(style.format == nil ? .bullets : .numbering)
            run("odr.editing.format({ \(starts ? "list: '\(kind)', " : "")listLabel: \(style.script) })")
        case (.draw, .color(let hex?)):
            editToolBar.setColor(.draw, UIColor(hex: hex))
            pressPen(.draw, keepsArmed: true)
        case (.align, .align(let alignment)):
            run("odr.editing.format({ align: '\(alignment.rawValue)' })")
        case (.highlight, .color(let hex)), (.fill, .color(let hex)):
            // a colour becomes the one the button turns on; none takes it off
            if let hex {
                setHighlightColor(UIColor(hex: hex))
            }
            run("odr.editing.format({ \(paintKey(of: tool)): \(hex.map { "'\($0)'" } ?? "null") })")
        case (.markHighlight, .color(let hex)), (.markUnderline, .color(let hex)),
            (.markStrikeOut, .color(let hex)), (.markSquiggly, .color(let hex)), (.markDraw, .color(let hex)):
            if let hex {
                editToolBar.setColor(tool, UIColor(hex: hex))
            }
            pressMarker(tool, recolor: true)
        case (_, .structure(let structure)):
            run(editToolBar.layout == .text ? structure.textTableScript : structure.script)
        case (_, .table(.add)):
            atTheCaret { [weak self] in self?.run("odr.editing.insertTable({ rows: 3, columns: 3 })") }
        case (_, .table(.delete)):
            run("odr.editing.removeTable()")
        case (_, .slide(let edit)):
            editSlide(edit)
        case (_, .customColor):
            colorPickerTool = tool

            let picker = UIColorPickerViewController()
            picker.delegate = self
            picker.supportsAlpha = false
            picker.selectedColor = editToolBar.color(of: tool)
            present(picker, animated: true)
        default:
            break
        }
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        guard let tool = colorPickerTool else { return }
        colorPickerTool = nil

        let hex = viewController.selectedColor.hexString
        ColorPalette.remember(hex)
        editToolChose(tool, .color(hex))
    }

    /// The page refused an edit. In Lite, an edit out of scope offers Pro: in
    /// a sheet that edit is a typed formula.
    private func editRefused(reason: String, inSheet: Bool) {
        overviewTarget = nil

        if reason == "outOfScope", Features.advancedEditing, renderWhenEditEnds {
            showUnlockedEditing()

            return
        }

        if reason == "outOfScope", !Features.advancedEditing {
            guard !hasOfferedProForThisEdit else { return }
            hasOfferedProForThisEdit = true

            offerPro(inSheet ? .sheet : textFeature)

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
        showToast(controller: self, message: NSLocalizedString(key, comment: ""), seconds: seconds)
    }

    /// What Pro adds, as the reader runs into it.
    /// The names that OpenDocument.droid reports the same gate under.
    enum ProFeature {
        case formatting
        case sheet
        case pdf
        case slides

        var message: String {
            switch self {
            case .formatting: return NSLocalizedString("pro_feature_formatting", comment: "")
            case .slides: return NSLocalizedString("pro_feature_slides", comment: "")
            case .sheet: return NSLocalizedString("pro_feature_sheet", comment: "")
            case .pdf: return NSLocalizedString("pro_feature_pdf", comment: "")
            }
        }
    }

    /// Says what Pro is for, and offers the yearly pass and the Pro app. The Lite app's one gate.
    func offerPro(_ feature: ProFeature) {
        offerPass(PassViewController.Feature(name: "\(feature)", message: feature.message))
    }

    /// The yearly pass, with the Pro app beside it. From the gate, `feature` says what the user
    /// just tried; nil from every other way in.
    func offerPass(_ feature: PassViewController.Feature?) {
        PassViewController.present(from: self, feature: feature) { [weak self] in
            self?.openProOnAppStore()
        }
    }

    /// The gate's feature outside sheets and PDFs.
    private var textFeature: ProFeature {
        editToolBar.layout == .presentation ? .slides : .formatting
    }

    // MARK: - slides

    /// Adds, deletes or moves the current slide, or puts a text box on it - see
    /// ``currentSlideScript``. Add asks for a layout where there is a choice.
    private func editSlide(_ edit: EditToolBar.SlideEdit) {
        AnalyticsManager.shared.report("edit_slide_\(edit)")

        switch edit {
        case .add:
            webview.evaluateJavaScript("odr.editing.slideLayouts ? odr.editing.slideLayouts() : []") {
                [weak self] names, _ in
                guard let self, self.isEditingDocument, self.presentedViewController == nil else { return }
                self.addSlide(
                    layouts: (names as? [Any] ?? []).map { "\($0)" }, from: self.editToolBar.anchor(of: .add)
                ) { [weak self] layout in self?.insertSlide(layout: layout) }
            }
        case .delete:
            runSlideEdit("odr.editing.removeSlide({ page: i });")
        case .earlier:
            runSlideEdit("if (i > 0) { odr.editing.moveSlide({ page: i, by: -1 }); }")
        case .later:
            runSlideEdit("if (i < all.length - 1) { odr.editing.moveSlide({ page: i, by: 1 }); }")
        case .textBox:
            // without it the keyboard stays away until the page is tapped
            webview.becomeFirstResponder()
            runSlideEdit("odr.editing.insertTextBox({ page: i });")
        }
    }

    /// Asks for a layout where there is a choice, and hands it to `insert`.
    func addSlide(layouts: [String], from anchor: UIView, insert: @escaping (Int) -> Void) {
        guard layouts.count > 1 else {
            if layouts.isEmpty {
                editRefused(reason: "unsupportedEdit", inSheet: false)
            } else {
                insert(0)
            }

            return
        }

        let sheet = UIAlertController(
            title: NSLocalizedString("slide_layout_title", comment: ""), message: nil, preferredStyle: .actionSheet)
        for (index, name) in layouts.enumerated() {
            sheet.addAction(
                UIAlertAction(title: name, style: .default) { _ in insert(index) })
        }
        sheet.addAction(UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel))
        sheet.popoverPresentationController?.sourceView = anchor
        sheet.popoverPresentationController?.sourceRect = anchor.bounds
        present(sheet, animated: true)
    }

    func insertSlide(layout: Int) {
        runSlideEdit("odr.editing.insertSlide({ layout: \(layout), index: i + 1 });")
    }

    /// Runs `body` with the current slide's index `i` among `all`; nothing without one.
    private func runSlideEdit(_ body: String) {
        run("(function () { \(Self.currentSlideScript) if (i >= 0) { \(body) } })()")
    }

    /// The slide a slide tool acts on: the one holding the selection while it is on screen, else
    /// the one across the middle of the screen. The page's own default is the
    /// one at the top, which would delete a slide that is all but scrolled away.
    static let currentSlideScript = """
        var all = Array.prototype.slice.call(document.querySelectorAll('.odr-pages > [data-odr-page]'));
        var v = window.visualViewport;
        var top = v ? v.offsetTop : 0, height = v ? v.height : innerHeight;
        function shown(e) { var r = e.getBoundingClientRect(); return r.bottom > top && r.top < top + height; }
        var s = getSelection(), p = null;
        if (s && s.rangeCount) {
            var n = s.getRangeAt(0).startContainer;
            var e = n.nodeType === 1 ? n : n.parentElement;
            p = e && e.closest('[data-odr-page]');
        }
        if (!p || all.indexOf(p) < 0 || !shown(p)) {
            var middle = top + height / 2;
            p = all.filter(function (e) {
                var r = e.getBoundingClientRect();
                return r.top <= middle && r.bottom >= middle;
            })[0] || all.filter(shown)[0] || null;
        }
        var i = all.indexOf(p);
        """

    // MARK: - a pdf's pages

    /// The index `i` of the page the overview starts at, null without pages. The page's own answer is
    /// the one at the top, even a last strip of it; once less than half of that shows, it is the
    /// page that shows the most.
    static let currentPageScript = """
        var all = document.getElementsByClassName('odr-page'), i = odr.getPage();
        var v = window.visualViewport;
        var top = v ? v.offsetTop : 0, height = v ? v.height : innerHeight;
        function shown(e) {
            var r = e.getBoundingClientRect();
            return Math.max(0, Math.min(r.bottom, top + height) - Math.max(r.top, top));
        }
        if (i !== null && all[i] && shown(all[i]) < Math.min(all[i].getBoundingClientRect().height, height) / 2) {
            for (var n = 0; n < all.length; ++n) {
                if (shown(all[n]) > shown(all[i])) { i = n; }
            }
        }
        """

    // MARK: - the signature

    /// Arms the signature, which the next tap on the page places; without one yet, asks for it.
    private func pressSignature() {
        signature = signature ?? Signature.load()
        guard let strokes = signature else {
            drawSignature()

            return
        }

        // a selection left from marking is no place for a signature
        let script = """
            getSelection().removeAllRanges();
            odr.annotation.setStamp({ strokes: strokes });
            return odr.annotation.press('stamp', { color: \(UIColor(hex: Signature.ink).deviceRGB), width: 1.5 });
            """
        webview.callAsyncJavaScript(script, arguments: ["strokes": strokes], in: nil, in: .page) {
            [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let armed):
                self.showArmedMarker(armed as? String)
                if armed as? String == EditToolBar.Tool.sign.pageName {
                    self.showToast(
                        controller: self, message: NSLocalizedString("sign_hint", comment: ""), seconds: 2)
                }
            case .failure(let error):
                CrashManager.shared.log(error)
            }
        }
    }

    private func drawSignature() {
        guard presentedViewController == nil else { return }

        signature = signature ?? Signature.load()
        let pad = SignatureViewController(
            onKeepingChange: { [weak self] in self?.keepSignature() },
            onDone: { [weak self] strokes in self?.signed(strokes) })
        present(UINavigationController(rootViewController: pad), animated: true)
    }

    private func keepSignature() {
        guard let signature else { return }

        do {
            try Signature.save(signature)
        } catch {
            CrashManager.shared.log(error)
        }
    }

    /// Takes the new signature and arms it right away: it was drawn to be placed, kept or not.
    func signed(_ strokes: [[Double]]) {
        signature = strokes
        keepSignature()

        let arm = { [weak self] in
            self?.run("odr.annotation.setTool(null)")
            self?.pressSignature()
        }
        if presentedViewController == nil {
            arm()
        } else {
            dismiss(animated: true, completion: arm)
        }
    }

    // MARK: - pictures and comments

    /// Runs `insert` if the text has a caret to put something at. If not, the pen goes down, as it
    /// takes the caret away, and a message asks for one.
    private func atTheCaret(_ insert: @escaping () -> Void) {
        let script = """
            (function () {
                if (getSelection().rangeCount) { return true; }
                if (odr.editing.getTool()) { odr.editing.setTool(null); }
                return false;
            })()
            """
        webview.evaluateJavaScript(script) { [weak self] hasCaret, error in
            if let error {
                CrashManager.shared.log(error)
            }

            guard let self, self.isEditingDocument else { return }

            guard hasCaret as? Bool == true else {
                self.showArmedPen(nil)
                self.showToast(
                    controller: self, message: NSLocalizedString("insert_needs_cursor", comment: ""), seconds: 2)

                return
            }

            insert()
        }
    }

    /// Where an insert goes: the selection as it is now, which a sheet over the page can take away.
    private static let keepSelectionScript = """
        (function () {
            var s = getSelection();
            window.odrAppRange = s.rangeCount ? s.getRangeAt(0).cloneRange() : null;
        })()
        """

    /// The kept selection, put back if the page lost it.
    private static let restoreSelectionScript = """
        if (window.odrAppRange && !getSelection().rangeCount) {
            getSelection().addRange(window.odrAppRange);
        }
        window.odrAppRange = null;

        """

    /// The system's picker, which hands over the one picture and needs no permission.
    private func pickPicture() {
        guard presentedViewController == nil else { return }

        run(Self.keepSelectionScript)

        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)

        guard let provider = results.first?.itemProvider else { return }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
            let picture = data.flatMap(InsertedPicture.init(data:))
            DispatchQueue.main.async {
                guard let self, self.isEditingDocument else { return }

                if let picture {
                    self.insertPicture(picture)
                } else {
                    self.showToast(
                        controller: self, message: NSLocalizedString("picture_failed", comment: ""), seconds: 2)
                }
            }
        }
    }

    /// At the caret, or in the middle of the current slide - see ``currentSlideScript``.
    func insertPicture(_ picture: InsertedPicture) {
        AnalyticsManager.shared.report("edit_insert_picture")

        let size = picture.size(on: document?.pageSize)
        let arguments: [String: Any] = [
            "picture": [
                "data": picture.data.base64EncodedString(), "type": picture.type,
                "width": String(format: "%.2fpt", size.width), "height": String(format: "%.2fpt", size.height),
            ]
        ]
        let slide =
            document?.isPresentation == true
            ? "\(Self.currentSlideScript)\nif (i < 0) return false; picture.page = i;\n" : ""
        insert("\(slide)return odr.editing.insertImage(picture);", arguments: arguments)
    }

    private func askForComment() {
        guard presentedViewController == nil else { return }

        run(Self.keepSelectionScript)

        let alert = UIAlertController(
            title: EditToolBar.Tool.comment.label, message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = NSLocalizedString("comment_text", comment: "")
            field.autocapitalizationType = .sentences
        }
        alert.addTextField { field in
            field.placeholder = NSLocalizedString("comment_author", comment: "")
            field.text = UserDefaults.standard.string(forKey: Self.commentAuthorKey)
            field.textContentType = .name
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel))
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default) {
                [weak self, weak alert] _ in
                self?.insertComment(alert?.textFields?[0].text ?? "", author: alert?.textFields?[1].text ?? "")
            })
        present(alert, animated: true)
    }

    /// The name on the last comment, offered for the next.
    private static let commentAuthorKey = "comment_author"

    func insertComment(_ text: String, author: String) {
        // the page takes one line
        let line = { (text: String) in
            text.components(separatedBy: .newlines).joined(separator: " ")
                .replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
        }
        let text = line(text)
        let author = line(author)
        guard !text.isEmpty else { return }

        AnalyticsManager.shared.report("edit_insert_comment")
        UserDefaults.standard.set(author, forKey: Self.commentAuthorKey)

        insert(
            "return odr.editing.insertComment({ text: text, author: author });",
            arguments: ["text": text, "author": author])
    }

    /// Runs `body` with the selection there was before the sheet. A refusal comes as a message.
    private func insert(_ body: String, arguments: [String: Any]) {
        webview.callAsyncJavaScript(
            Self.restoreSelectionScript + body, arguments: arguments, in: nil, in: .page
        ) { result in
            if case .failure(let error) = result {
                CrashManager.shared.log(error)
            }
        }
    }

    /// A sheet or a csv: the gate names the tools of a sheet.
    private var isSheetLayout: Bool {
        editToolBar.layout == .sheet || editToolBar.layout == .values
    }

    /// The pass is active, but the page still has Lite's editing scope.
    func showUnlockedEditing() {
        renderWhenEditEnds = true

        showToast(controller: self, message: NSLocalizedString("pass_on_editing", comment: ""), seconds: 2.5)
    }

    /// Says thank you, or that a purchase is restored. Takes the ads away, and renders the
    /// document again for the Pro editing scope: at once while it is read, and after the edit
    /// otherwise, so that no edit is lost.
    @objc private func passUnlocked(_ notification: Notification) {
        guard viewIfLoaded?.window != nil else { return }

        hideBannerSlot()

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

        // the sheet goes away first, and a toast cannot go over it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.presentedViewController == nil else { return }

            self.showToast(controller: self, message: NSLocalizedString(key, comment: ""), seconds: 2.5)
        }
    }

    /// A script whose answer nobody needs.
    func run(_ script: String) {
        webview.evaluateJavaScript(script) { _, error in
            if let error {
                CrashManager.shared.log(error)
            }
        }
    }

    /// What is done to the document goes after the pen: undo, redo, save.
    private func setUpEditButtons() {
        guard let pen = toolBarItems.firstIndex(where: { $0 === editButtonSpacer }) else { return }

        toolBarItems.insert(
            contentsOf: [undoButton, undoButtonSpacer, redoButton, redoButtonSpacer, saveButton, saveButtonSpacer],
            at: pen + 1)
    }

    /// On the bar rather than in it: a bar item pushes the buttons aside, and
    /// the name has to give way to them instead.
    private func setUpDocumentTitle() {
        toolBar.addSubview(documentTitleLabel)
        setUpOpenDocuments()

        updateDocumentTitle()
    }

    /// The name without its extension, as the document browser lists it.
    func updateDocumentTitle() {
        documentTitleLabel.text = document?.fileURL.deletingPathExtension().lastPathComponent
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let isWide = view.bounds.width >= EditToolBar.wideWidth
        if isWide != isWideWindow {
            isWideWindow = isWide
            updateEditButtonRole()
            updateToolBar()
            placeTabs()
            // the tabs of a wide window are the sheets' overview
            if isWide, overview?.kind == .sheets { closeOverview() }
            placeOverview()
        }
        measurePage()

        layOutDocumentTitle()
        documents?.view.setNeedsLayout()
    }

    /// Fit the title between the back button and trailing actions.
    private func layOutDocumentTitle() {
        let buttons = (toolBar.items ?? []).filter { $0.image != nil || $0.title != nil }
        let start = Self.toolBarButtonWidth + Self.toolBarTitleGap
        // the first is Back; a word takes its letters more than a glyph
        let taken = buttons.dropFirst().reduce(0) { taken, item in
            let word = item.image == nil ? item.title ?? "" : ""
            let letters = (word as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .headline)]
            )

            return taken + max(Self.toolBarButtonWidth, letters.width + 40)
        }
        let end = toolBar.bounds.width - taken - Self.toolBarTitleGap

        let room = CGRect(x: start, y: 0, width: max(0, end - start), height: toolBar.bounds.height)
        documentTitleLabel.frame = room
        layOutOpenDocuments(in: room)
    }

    /// What one button takes of the bar. From iOS 26 a glass capsule with air
    /// around it, which is wider than the glyph older bars draw.
    private static var toolBarButtonWidth: CGFloat {
        if #available(iOS 26.0, *) {
            return 64
        }

        return 48
    }

    /// Kept clear either side of the name, so it never sits against a button.
    private static let toolBarTitleGap: CGFloat = 16

    /// Show edit actions while editing; hide search and title.
    private func updateToolBar() {
        // a phone's bar has no room for the name beside the tools
        documentTitleLabel.isHidden = isEditingDocument && !isWideWindow
        // words in a wide window: the pen pressed again to stop is easy to miss
        saveButton.image = isWideWindow ? nil : UIImage(systemName: "square.and.arrow.down")
        saveButton.title = isWideWindow ? NSLocalizedString("action_edit_save", comment: "") : nil
        view.setNeedsLayout()

        // a wide strip has undo and redo at its end; plain text has no strip
        let historyInStrip = isWideWindow && editToolBar.layout != nil

        toolBar.items = toolBarItems.filter { item in
            if item === editButton || item === editButtonSpacer {
                return canEdit
            }
            if [undoButton, undoButtonSpacer, redoButton, redoButtonSpacer].contains(item) {
                return canEdit && isEditingDocument && !historyInStrip
            }
            if item === saveButton || item === saveButtonSpacer {
                return canEdit && isEditingDocument
            }
            if item === searchButton || item === searchButtonSpacer {
                return canSearch && !isEditingDocument
            }

            return true
        }
    }

    /// Offered for the documents that can be edited, whether or not one is being
    /// edited right now — the button is the way both into an edit and out of it.
    private func updateEditButton() {
        let isTranslatedPage = webview.url.map(isDocumentPage) ?? false
        canMark = isTranslatedPage && (document?.isAnnotatable ?? false)
        let editable = (document?.isEditable ?? false) || (document?.isLockedByPassword ?? false)
        canEdit = isTranslatedPage && (editable || canMark)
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

    /// Use the pencil for editing and PDF markup, with a distinct accessibility label.
    private func updateEditButtonRole() {
        let saysDone = isWideWindow && isEditingDocument
        editButton.image = saysDone ? nil : UIImage(systemName: "pencil")
        editButton.title = saysDone ? NSLocalizedString("edit_done", comment: "") : nil
        editButton.accessibilityLabel =
            saysDone ? nil : NSLocalizedString(canMark ? "mark_pdf" : "menu_edit", comment: "")
        editButton.isSelected = isEditingDocument && !saysDone
        // dimmed rather than hidden, so the reader learns why it does not edit
        let locked = document?.isLockedByPassword == true
        editButton.tintColor = locked ? .tertiaryLabel : nil
        editButton.accessibilityValue = locked ? NSLocalizedString("action_unavailable", comment: "") : nil
    }

    /// Ask the translated page whether it supports search.
    private func updateSearchButton() {
        guard let url = webview.url, isDocumentPage(url) else {
            canSearch = false
            return
        }

        webview.evaluateJavaScript("typeof odr === 'object' && typeof odr.search === 'function'") {
            [weak self] available, _ in
            guard self?.webview.url == url else { return }
            self?.canSearch = available as? Bool ?? false
        }
    }

    @IBAction func searchButton(_ sender: UIBarButtonItem) {
        AnalyticsManager.shared.report("menu_search")
        AnalyticsManager.shared.report(AnalyticsConstants.eventSearch)

        showSearchBar()
    }

    private func showSearchBar() {
        searchBar.isHidden = false
        searchBarHeightWhenHidden?.isActive = false
        searchBarHeightWhenShown?.isActive = true
        searchBar.becomeFirstResponder()
    }

    private func setUpSearchCount() {
        searchCountLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.smallSystemFontSize, weight: .medium)
        searchCountLabel.textColor = .secondaryLabel
        searchCountLabel.translatesAutoresizingMaskIntoConstraints = false

        // over the document, because the search field does not show a right view
        searchCountPill.backgroundColor = .secondarySystemBackground
        searchCountPill.layer.cornerRadius = 12
        searchCountPill.isUserInteractionEnabled = false
        searchCountPill.translatesAutoresizingMaskIntoConstraints = false
        searchCountPill.addSubview(searchCountLabel)
        view.addSubview(searchCountPill)

        let atThePage = searchCountPill.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor, constant: -16)
        atThePage.priority = .defaultHigh
        NSLayoutConstraint.activate([
            searchCountLabel.leadingAnchor.constraint(equalTo: searchCountPill.leadingAnchor, constant: 10),
            searchCountLabel.trailingAnchor.constraint(equalTo: searchCountPill.trailingAnchor, constant: -10),
            searchCountLabel.topAnchor.constraint(equalTo: searchCountPill.topAnchor, constant: 4),
            searchCountLabel.bottomAnchor.constraint(equalTo: searchCountPill.bottomAnchor, constant: -4),
            searchCountPill.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 8),
            searchCountPill.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            atThePage,
        ])
        showSearchCount(0, current: -1, complete: true)
    }

    /// `current` counts from 0, and is -1 where no hit is selected. Hits that
    /// are still being counted show as a "+".
    private func showSearchCount(_ count: Int, current: Int, complete: Bool) {
        if searchBar.isHidden || searchBar.text?.isEmpty ?? true {
            searchCountLabel.text = nil
        } else {
            let total = "\(count)\(complete ? "" : "+")"
            searchCountLabel.text = current >= 0 ? "\(current + 1)/\(total)" : total
        }
        searchCountPill.isHidden = searchCountLabel.text == nil
    }

    private func hideSearchBar() {
        searchBar.text = ""
        searchBar.isHidden = true
        showSearchCount(0, current: -1, complete: true)
        searchBarHeightWhenHidden?.isActive = true
        searchBarHeightWhenShown?.isActive = false

        self.view.endEditing(true)
    }

    private func findNext(searchText: String) {
        callSearch("odr.searchNext", with: searchText)
    }

    private func findAll(searchText: String) {
        callSearch("odr.search", with: searchText)
    }

    private func callSearch(
        _ function: String, with searchText: String, then finish: (() -> Void)? = nil
    ) {
        guard let webview else {
            finish?()

            return
        }

        webview.callAsyncJavaScript(
            "\(function)(query)", arguments: ["query": searchText], in: nil, in: .page
        ) { result in
            if case .failure(let error) = result {
                CrashManager.shared.log(error)
            }

            finish?()
        }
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

        self.showToast(controller: self, message: message, seconds: seconds, color: color) {
            completion?(success)
        }
    }

    func showToast(
        controller: UIViewController, message: String, seconds: Double, color: UIColor? = .gray,
        completion: (() -> Void)? = nil
    ) {
        let alert = UIAlertController(
            title: nil, message: message,
            preferredStyle: UIDevice.current.userInterfaceIdiom == .pad ? .alert : .actionSheet)

        alert.view.backgroundColor = color
        alert.view.layer.cornerRadius = 15

        controller.present(alert, animated: true)

        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + seconds) {
            // a toast that was never presented never calls a dismiss completion
            guard alert.presentingViewController != nil else {
                completion?()
                return
            }
            alert.dismiss(animated: true, completion: completion)
        }
    }

    func editDocument() {
        guard document?.isLockedByPassword != true else {
            AnalyticsManager.shared.report("menu_edit_encrypted")
            showToast(
                controller: self, message: NSLocalizedString("edit_refused_encrypted", comment: ""), seconds: 2.5)

            return
        }

        AnalyticsManager.shared.report("menu_edit")

        document?.edit = true
    }

    func printDocument() {
        AnalyticsManager.shared.report("menu_print")

        if let document, document.isPrintablePdf, !hasUnsavedEdits {
            presentPrint()
        } else {
            preparePrint { [weak self] in self?.presentPrint() }
        }
    }

    /// Loads every part of the page with its fonts and pictures, which would print as empty space,
    /// and calls `then` once they are in, or after half a minute.
    func preparePrint(then: @escaping () -> Void) {
        let script = "if (window.odr && odr.preparePrint) { await odr.preparePrint(); }"

        webview.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
            if case .failure(let error) = result {
                CrashManager.shared.log(error)
            }

            then()
        }
    }

    private func presentPrint() {
        let printController = UIPrintInteractionController.shared
        let printInfo: UIPrintInfo = UIPrintInfo(dictionary: nil)

        printInfo.outputType = UIPrintInfo.OutputType.general
        printInfo.jobName = "OpenDocument Reader - Document"

        // the controller is shared, so each job states all of them
        printController.printingItem = nil
        printController.printFormatter = nil

        // the file has no unsaved marks
        if let document, document.isPrintablePdf, !hasUnsavedEdits {
            printController.printingItem = document.fileURL
        } else {
            printController.printFormatter = webview.viewPrintFormatter()
        }

        paperChooser = document?.pageSize.map { PaperChooser(pageSize: $0) }
        if let paperChooser {
            printInfo.orientation = paperChooser.orientation
        }
        printController.delegate = paperChooser
        printController.printInfo = printInfo

        printController.present(animated: true, completionHandler: nil)
    }

    /// Held here: the print controller holds its delegate weakly.
    private var paperChooser: PaperChooser?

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
            canMark = false
            canSearch = false
            documentNavigation = webview.loadFileURL(doc.fileURL, allowingReadAccessTo: doc.fileURL)

            return
        }

        documentNavigation = self.webview.load(URLRequest(url: ReadingPosition.url(url, at: page)))
    }

    // MARK: - the page while it is rendered again

    /// Over the web view while the document is rendered again: the old page, or the colour of the
    /// next one where the web view changes shape. A new render is blank until its pages are laid out.
    private let renderCover = UIView()
    /// Whether the new render has painted; the cover also waits for the reader's place.
    private var isNewRenderPainted = false
    private var coverGeneration = 0

    var isPageCovered: Bool { !renderCover.isHidden }
    /// The colour over the page, where it is not a picture of it.
    var pageCoverColor: UIColor? { isPageCovered && renderCover.subviews.isEmpty ? renderCover.backgroundColor : nil }

    private func setUpRenderCover() {
        renderCover.isHidden = true
        renderCover.clipsToBounds = true
        renderCover.translatesAutoresizingMaskIntoConstraints = false
        webview.superview?.insertSubview(renderCover, aboveSubview: webview)
        NSLayoutConstraint.activate([
            renderCover.topAnchor.constraint(equalTo: webview.topAnchor),
            renderCover.leadingAnchor.constraint(equalTo: webview.leadingAnchor),
            renderCover.trailingAnchor.constraint(equalTo: webview.trailingAnchor),
            renderCover.bottomAnchor.constraint(equalTo: webview.bottomAnchor),
        ])
    }

    /// Keeps what is on screen until ``uncoverWhenPainted(_:)``. Without `color`, a picture of the
    /// page; nothing on a first render, which shows its "loading".
    private func coverPage(with color: UIColor? = nil) {
        // one fading out is put back; a colour replaces a picture taken at another shape
        if renderCover.isHidden || renderCover.alpha < 1 || color != nil {
            var picture: UIView?
            if color == nil {
                // a document's page is on screen, not "loading" or a message
                guard hasRenderedDocument, documentNavigation != nil, !webview.bounds.isEmpty else { return }

                // drawn into an image: a snapshot view of a web view shows what it paints next
                let image = UIGraphicsImageRenderer(bounds: webview.bounds).image { _ in
                    webview.drawHierarchy(in: webview.bounds, afterScreenUpdates: false)
                }
                let imageView = UIImageView(image: image)
                imageView.frame = CGRect(origin: .zero, size: webview.bounds.size)
                picture = imageView
            }

            renderCover.layer.removeAllAnimations()
            renderCover.subviews.forEach { $0.removeFromSuperview() }
            renderCover.backgroundColor = color ?? webview.underPageBackgroundColor
            picture.map(renderCover.addSubview)
            renderCover.alpha = 1
            renderCover.isHidden = false
        }

        // one already up waits for this render, not the one before
        isNewRenderPainted = false

        // a render that never finishes must not freeze the page
        coverGeneration += 1
        let generation = coverGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if self?.coverGeneration == generation { self?.uncoverPage() }
        }
    }

    /// Once the page's pages are shown and a frame has been drawn with them. odrcore hides a
    /// paginated document until its first pages fill the view.
    private func uncoverWhenPainted(_ navigation: WKNavigation) {
        guard isPageCovered else { return }

        webview.callAsyncJavaScript(
            Self.paintedScript, arguments: [:], in: nil, in: .page
        ) { [weak self] _ in
            guard let self, navigation === self.documentNavigation else { return }

            self.isNewRenderPainted = true
            self.uncoverIfSettled()
        }
    }

    /// A page going back to its top is there already.
    private func uncoverIfSettled() {
        guard isNewRenderPainted, !isGoingToPlace else { return }

        uncoverPage()
    }

    private func uncoverPage() {
        guard isPageCovered else { return }

        coverGeneration += 1
        let generation = coverGeneration
        UIView.animate(
            withDuration: 0.15,
            animations: { self.renderCover.alpha = 0 },
            completion: { [weak self] _ in
                guard let self, self.coverGeneration == generation else { return }

                self.renderCover.isHidden = true
                self.renderCover.subviews.forEach { $0.removeFromSuperview() }
            })
    }

    /// Resolves two frames after no paginated root is hidden, or after two seconds.
    private static let paintedScript = """
        await new Promise(function (done) {
            var deadline = performance.now() + 2000;
            (function check() {
                var hidden = document.querySelector('[data-odr-pagination=true]:not(.odr-pagination-shown)');
                if (hidden && performance.now() < deadline) {
                    requestAnimationFrame(check);
                } else {
                    requestAnimationFrame(function () { requestAnimationFrame(done); });
                }
            })();
        });
        """

    // MARK: - where the reader left the document

    /// A tab tapped while the page was loading could not turn it.
    private func showTheSelectedSheet() {
        guard let document, document.sheetsShareOnePage else { return }

        if positionToRestore?.place.page != document.page {
            positionToRestore = nil
        }
        run("if (odr.getPage() !== \(document.page)) { odr.setPage(\(document.page)) }")
    }

    /// Takes the page to where the reader was. The cover stays until it is there.
    private func goToPlace() {
        guard let place = positionToRestore?.place else { return }

        positionToRestore = nil
        guard !place.isTop else { return }

        isGoingToPlace = true
        let navigation = documentNavigation
        webview.callAsyncJavaScript(
            "return window.odr && odr.setPosition ? await odr.setPosition(place, { timeout: 10000 }) : false;",
            arguments: ["place": place.forThePage], in: nil, in: .page
        ) { [weak self] _ in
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
        // the web view is held until it has answered: the reader may be closing
        webview.evaluateJavaScript("window.odr && odr.getPosition ? odr.getPosition() : null") { [webview] place, _ in
            _ = webview
            let place = (place as? [String: Any]).flatMap(ReadingPosition.Place.init)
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

        // the document is opened before this controller is presented, so the
        // first attempt has nothing to present the prompt on
        if viewIfLoaded?.window == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.documentEncrypted(doc)
            }

            return
        }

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
        let isFromCore = (error as NSError).domain == CoreWrapperErrorDomain

        let outcome: FailedToOpen
        switch (isFromCore, code) {
        case (true, CoreWrapperError.unsupportedFileType.rawValue):
            outcome = .unsupported
        case (true, CoreWrapperError.undecryptable.rawValue):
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
        uncoverPage()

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
        canMark = false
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
        run(
            "if (window.odr) { if (odr.editing) { odr.editing.setTool(null); odr.editing.disable(); } if (odr.annotation) { odr.annotation.setTool(null); } }"
        )
        view.endEditing(true)
        // what an open cell held goes with the edit
        if doc.restored == nil { autosave?.settled() }
        isEditingDocument = false
        updateOverview()
        showArmedPen(nil)
        showArmedMarker(nil)

        // what waited for the edit to end
        DispatchQueue.main.async { [weak self] in
            self?.trialScreenMayBeDue()
        }
    }

    func documentPagesChanged(_ doc: Document) {
        waitsForThePassword = false
        documents?.changed()
        let pageNames = doc.pageNames ?? []

        pageTabBar.titles = pageNames
        pageTabBar.selectedIndex = pageNames.isEmpty ? nil : doc.page

        updateTabs()
        updateOverview()
    }

    func documentSheetChanged(_ doc: Document) {
        readAloud.stop()
        // the blur takes a cell still open: its editor would stay over the other sheet
        run("if (document.activeElement) { document.activeElement.blur() } odr.setPage(\(doc.page))")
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

/// What to say about a file that did not open.
enum FailedToOpen {
    /// odrcore does not read this format at all.
    case unsupported
    /// A locked file that no password opens.
    case locked
    /// odrcore took it and it still did not appear.
    case broken
    /// Only its unsaved changes were left, and they cannot be read.
    case notRestored

    var message: String {
        switch self {
        case .unsupported: return NSLocalizedString("toast_error_illegal_file_reopen", comment: "")
        case .locked: return NSLocalizedString("toast_error_password_protected", comment: "")
        case .broken: return NSLocalizedString("dialog_broken_file", comment: "")
        case .notRestored: return NSLocalizedString("checkpoint_gone", comment: "")
        }
    }

    var title: String? {
        self == .notRestored ? nil : NSLocalizedString("dialog_broken_file_title", comment: "")
    }

    /// Only a file odrcore accepted and then could not show is ours to hear about.
    var offersContact: Bool { self == .broken }
}

extension UIViewController {

    /// Says why a file did not open, and offers the way to tell us where that helps.
    func presentFailure(_ outcome: FailedToOpen) {
        let alert = UIAlertController(
            title: outcome.title,
            message: outcome.message,
            preferredStyle: .alert)

        if outcome.offersContact {
            alert.addAction(
                UIAlertAction(
                    title: NSLocalizedString("action_contact", comment: ""), style: .default,
                    handler: { [weak self] _ in
                        Self.contactSupport()
                        (self as? DocumentBrowserViewController)?.showTrialScreenIfDue()
                    }))
        }

        // the trial's screens waited for the message
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .cancel) { [weak self] _ in
                (self as? DocumentBrowserViewController)?.showTrialScreenIfDue()
            })

        present(alert, animated: true)

        if outcome.offersContact {
            AnalyticsManager.shared.report("contact_offer")
        }
    }

    private static func contactSupport() {
        AnalyticsManager.shared.report("contact_tapped")

        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = Constants.supportEmail
        mail.queryItems = [URLQueryItem(name: "subject", value: "OpenDocument Reader")]

        guard let url = mail.url else { return }

        UIApplication.shared.open(url)
    }
}

/// The web view's content controller holds its handlers strongly, and this
/// controller holds the web view: a weak step in between breaks the cycle.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var handler: WKScriptMessageHandler?

    init(_ handler: WKScriptMessageHandler) {
        self.handler = handler
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        handler?.userContentController(userContentController, didReceive: message)
    }
}
