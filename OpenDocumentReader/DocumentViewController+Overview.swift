import UIKit

/// The overview of a document's pages, slides or sheets, and what it changes in the page.
extension DocumentViewController {

    /// What the document on screen has an overview of. In a wide window the tabs are the sheets'.
    var overviewKind: OverviewViewController.Kind? {
        guard hasRenderedDocument, showsDocumentPage, let document else { return nil }

        if document.isPdf { return .pages }
        if document.isPresentation { return .slides }

        return !isWideWindow && (document.pageNames?.count ?? 0) > 1 ? .sheets : nil
    }

    func openOverview() {
        guard overview == nil, let kind = overviewKind else { return }

        AnalyticsManager.shared.report("overview_open")
        webview.endEditing(true)

        let overview = OverviewViewController(kind: kind)
        overview.onClose = { [weak self] in self?.closeOverview() }
        overview.onJump = { [weak self] index in self?.jump(to: index) }
        overview.onEdit = { [weak self] edit, index in self?.edit(edit, at: index) }
        overview.onMove = { [weak self] from, to in self?.move(from: from, to: to) }
        overview.onUndo = { [weak self] in self.map { $0.undoTapped($0.undoButton) } }
        overview.onRedo = { [weak self] in self.map { $0.redoTapped($0.redoButton) } }
        self.overview = overview

        addChild(overview)
        overview.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overview.view)
        overview.didMove(toParent: self)
        placeOverview()
        makePictures()
        updateOverview()
        UIAccessibility.post(notification: .screenChanged, argument: overview.view)
    }

    func closeOverview() {
        guard let overview else { return }

        self.overview = nil
        overview.willMove(toParent: nil)
        overview.view.removeFromSuperview()
        overview.removeFromParent()
        placeOverview()
        UIAccessibility.post(notification: .screenChanged, argument: webview)
    }

    /// Over the whole reader on a phone, but not over the banner; beside the page in a wide window.
    func placeOverview() {
        NSLayoutConstraint.deactivate(overviewConstraints)
        overviewConstraints = []
        guard !isPresenting else { return }

        pageLeading?.isActive = overview == nil || !isWidePage
        guard let panel = overview?.view else { return }

        panel.accessibilityViewIsModal = !isWidePage
        overviewConstraints =
            isWidePage
            ? [
                panel.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
                panel.widthAnchor.constraint(equalToConstant: 300),
                panel.topAnchor.constraint(equalTo: webview.topAnchor),
                panel.bottomAnchor.constraint(equalTo: webview.bottomAnchor),
                webview.leadingAnchor.constraint(equalTo: panel.trailingAnchor),
            ]
            : [
                panel.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor),
                panel.topAnchor.constraint(
                    equalTo: isWideWindow
                        ? pageArea.topAnchor
                        : bannerSlotHeight.constant > 0 ? bannerSlot.bottomAnchor : view.topAnchor),
                panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ]
        NSLayoutConstraint.activate(overviewConstraints)
        view.bringSubviewToFront(panel)
    }

    // MARK: - what it shows

    /// The page was rendered anew, and with it what the pictures go by.
    func overviewRenewed() {
        makePictures()
        updateOverview()
    }

    private func makePictures() {
        guard let overview, overview.kind != .sheets, let document else { return }

        overview.pictures = PagePictures(
            file: document.openedFile ?? OpenedFile(reading: document.fileURL, password: document.password))
        renderPictures()
    }

    /// The pictures of slides show the edits, new slides included. A pdf's show the pages moved,
    /// turned and deleted, which needs no other render, but not the marks still to save.
    @objc func renderPictures() {
        guard let pictures = overview?.pictures else { return }
        guard overview?.kind == .slides, document?.openedFile != nil else { return pictures.render() }

        webview.evaluateJavaScript("[odr.editing.getOperations(), \(Self.slideNamesScript)]") { answer, _ in
            guard let answer = answer as? [Any], answer.count == 2,
                let operations = answer[0] as? String, let names = answer[1] as? [String]
            else { return }

            pictures.render(applying: operations, keys: names)
        }
    }

    /// Once the edits pause, because each render reads the whole file.
    func renderPicturesSoon() {
        guard overview?.kind == .slides else { return }

        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(renderPictures), object: nil)
        perform(#selector(renderPictures), with: nil, afterDelay: 1.5)
    }

    /// The name of each slide in the page, which a move keeps.
    private static let slideNamesScript = """
        Array.prototype.map.call(document.querySelectorAll('.odr-pages > [data-odr-page]'), function (e) {
            return e.getAttribute('data-odr-page');
        })
        """

    /// Reads the pages as they are now. With `follows`, the page on screen becomes the current one.
    func updateOverview(follows: Bool = false) {
        guard let overview else { return }

        overview.offerChanges(offersOverviewChanges, locked: !editToolBar.advancedEditing)
        overview.setHistory(canUndo: undoButton.isEnabled, canRedo: redoButton.isEnabled)

        guard overview.kind != .sheets else {
            let names = document?.pageNames ?? []
            overview.show(
                names.map { OverviewViewController.Entry(key: nil, name: $0) }, current: document?.page ?? 0)

            return
        }

        let kind = overview.kind
        let script = """
            (function () {
                var pages = \(kind == .pages ? "odr.annotation ? odr.annotation.getPages() : []" : Self.slideNamesScript);
                \(kind == .pages ? Self.currentPageScript : "\(Self.currentSlideScript) if (i < 0) { i = odr.getPage(); }")
                return [i, odr.getPageCount(), pages];
            })()
            """
        webview.evaluateJavaScript(script) { [weak self, weak overview] answer, _ in
            guard let self, let overview, overview === self.overview,
                let answer = answer as? [Any], answer.count == 3
            else { return }

            let first = overview.entries.isEmpty
            overview.show(
                self.entries(of: kind, answer[2] as? [Any] ?? [], count: answer[1] as? Int ?? 0),
                current: first || follows ? answer[0] as? Int ?? 0 : self.overviewTarget ?? overview.current)
            self.overviewTarget = nil
        }
    }

    private func entries(
        of kind: OverviewViewController.Kind, _ pages: [Any], count: Int
    ) -> [OverviewViewController.Entry] {
        // a page nobody can change is where the file has it
        guard !pages.isEmpty else { return (0..<count).map { OverviewViewController.Entry(key: "\($0)") } }

        return pages.map { page in
            guard let page = page as? [String: Any] else {
                return OverviewViewController.Entry(key: page as? String)
            }

            return OverviewViewController.Entry(
                key: (page["page"] as? Int).map(String.init), turn: page["rotate"] as? Int ?? 0)
        }
    }

    /// During an edit, and only what the page takes.
    private var offersOverviewChanges: Bool {
        guard isEditSessionReady, document?.edit == true, let kind = overview?.kind else { return false }

        switch kind {
        case .pages: return document?.isAnnotatable == true
        case .slides: return document?.isEditable == true
        case .sheets: return takesSheets
        }
    }

    // MARK: - what it does

    /// A phone goes back to the page, unless the overview is there to change the pages.
    private func jump(to index: Int) {
        guard let overview else { return }

        if overview.kind == .sheets {
            pageTabBar.selectedIndex = index
            pageSelected(sender: pageTabBar)
        } else {
            showInPage(index)
        }

        if !isWidePage, !overview.canChange {
            closeOverview()
        }
    }

    private func showInPage(_ index: Int) {
        overviewJumped = Date()
        run("odr.setPage(\(index))")
    }

    private func edit(_ edit: OverviewViewController.Edit, at index: Int) {
        guard let overview, unlocked(overview.kind) else { return }

        AnalyticsManager.shared.report("overview_\(overview.kind)_\(edit)")

        let last = overview.entries.count - 1
        switch (overview.kind, edit) {
        case (_, .earlier): move(from: index, to: index - 1)
        case (_, .later): move(from: index, to: index + 1)
        case (.pages, .turn): change("odr.annotation.rotatePage(\(index))", showing: index)
        case (.pages, .add): change("odr.annotation.insertPage(\(index + 1))", showing: index + 1)
        case (.pages, .delete): change("odr.annotation.removePage(\(index))", showing: min(index, last - 1))
        case (.slides, .add): chooseSlide(at: index + 1)
        case (.slides, .delete):
            change("odr.editing.removeSlide({ page: \(index) })", showing: min(index, last - 1))
        case (.sheets, .add): change("odr.editing.insertSheet({ index: \(index + 1) })", showing: nil)
        case (.sheets, .delete): change("odr.editing.removeSheet({ sheet: \(index) })", showing: nil)
        case (_, .turn): break
        }
    }

    private func move(from: Int, to: Int) {
        guard let overview, unlocked(overview.kind), from != to, overview.entries.indices.contains(to) else { return }

        switch overview.kind {
        case .pages: change("odr.annotation.movePage(\(from), \(to))", showing: to)
        case .slides: change("odr.editing.moveSlide({ page: \(from), index: \(to) })", showing: to)
        case .sheets: change("odr.editing.moveSheet({ sheet: \(from), index: \(to) })", showing: nil)
        }
    }

    /// Runs one change, which is one step of undo, and shows the page it leaves.
    private func change(_ script: String, showing index: Int?) {
        overviewTarget = index
        overviewJumped = Date()
        run("\(script); \(index.map { "odr.setPage(\($0));" } ?? "")")
    }

    private func chooseSlide(at index: Int) {
        webview.evaluateJavaScript("odr.editing.slideLayouts()") { [weak self] names, _ in
            guard let self, let overview = self.overview else { return }

            self.addSlide(layouts: (names as? [Any] ?? []).map { "\($0)" }, from: overview.anchor(of: .add)) {
                [weak self] layout in
                self?.change("odr.editing.insertSlide({ layout: \(layout), index: \(index) })", showing: index)
            }
        }
    }

    /// Whether the change is there to use; locked, it offers Pro instead.
    private func unlocked(_ kind: OverviewViewController.Kind) -> Bool {
        guard !editToolBar.advancedEditing else { return true }

        if Features.advancedEditing {
            showUnlockedEditing()
        } else {
            switch kind {
            case .pages: offerPro(.pdf)
            case .slides: offerPro(.slides)
            case .sheets: offerPro(.sheet)
            }
        }

        return false
    }
}
