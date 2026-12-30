import UIKit

/// The overview of a document's pages, slides or sheets, and what it changes in the page.
extension DocumentViewController {

    /// What the document on screen has an overview of. In a wide window the tabs are the sheets'.
    var overviewKind: OverviewViewController.Kind? {
        guard hasRenderedDocument, showsDocumentPage, let document else { return nil }

        if document.isPdf { return .pages }
        if document.isPresentation { return .slides }

        return !isWideWindow && document.pageNames.count > 1 ? .sheets : nil
    }

    func openOverview() {
        guard overview == nil, let kind = overviewKind else { return }

        AnalyticsManager.shared.report("overview_open")
        webview.endEditing(true)

        let overview = OverviewViewController(kind: kind)
        overview.onClose = { [weak self] in self?.closeOverview() }
        overview.onJump = { [weak self] index in self?.jump(to: index) }
        overview.onPick = { [weak self] index in self?.show(index) }
        overview.onEdit = { [weak self] edit, index in self?.edit(edit, at: index) }
        overview.onMove = { [weak self] from, to in self?.move(from: from, to: to) }
        overview.onUndo = { [weak self] in self.map { $0.undoTapped($0.bar.undoButton) } }
        overview.onRedo = { [weak self] in self.map { $0.redoTapped($0.bar.redoButton) } }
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

        page.readEditedSlides { operations, names in pictures.render(applying: operations, keys: names) }
    }

    /// Once the edits pause, because each render reads the whole file.
    func renderPicturesSoon() {
        guard overview?.kind == .slides else { return }

        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(renderPictures), object: nil)
        perform(#selector(renderPictures), with: nil, afterDelay: 1.5)
    }

    /// Reads the pages as they are now. With `follows`, the page on screen becomes the current one.
    func updateOverview(follows: Bool = false) {
        guard let overview else { return }

        overview.offerChanges(offersOverviewChanges, locked: !editToolBar.advancedEditing)
        overview.setHistory(canUndo: bar.undoButton.isEnabled, canRedo: bar.redoButton.isEnabled)

        guard overview.kind != .sheets else {
            let names = document?.pageNames ?? []
            overview.show(
                names.map { OverviewViewController.Entry(key: nil, name: $0) }, current: document?.page ?? 0)

            return
        }

        let show = { [weak self, weak overview] (pages: DocumentPage.Pages) in
            guard let self, let overview, overview === self.overview else { return }

            let first = overview.entries.isEmpty
            overview.show(
                self.entries(of: pages),
                current: first || follows ? pages.current ?? 0 : self.overviewTarget ?? overview.current)
            self.overviewTarget = nil
        }
        if overview.kind == .pages { page.readPages(show) } else { page.readSlides(show) }
    }

    private func entries(of pages: DocumentPage.Pages) -> [OverviewViewController.Entry] {
        // a page nobody can change is where the file has it
        guard !pages.listed.isEmpty else { return (0..<pages.count).map { .init(key: "\($0)") } }

        return pages.listed.map { .init(key: $0.key, turn: $0.turn) }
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

    /// A phone goes back to the page.
    private func jump(to index: Int) {
        show(index)
        if !isWidePage { closeOverview() }
    }

    private func show(_ index: Int) {
        if overview?.kind == .sheets {
            pageTabBar.selectedIndex = index
            pageSelected(sender: pageTabBar)
        } else {
            overviewJumped = Date()
            page.show(page: index)
        }
    }

    private func edit(_ edit: OverviewViewController.Edit, at index: Int) {
        guard let overview, unlocked(overview.kind) else { return }

        AnalyticsManager.shared.report("overview_\(overview.kind)_\(edit)")

        let last = overview.entries.count - 1
        switch (overview.kind, edit) {
        case (_, .earlier): move(from: index, to: index - 1)
        case (_, .later): move(from: index, to: index + 1)
        case (.pages, .turn): change(.turnPage(index), showing: index)
        case (.pages, .add): change(.addPage(at: index + 1), showing: index + 1)
        case (.pages, .delete): change(.removePage(index), showing: min(index, last - 1))
        case (.slides, .add): chooseSlide(at: index + 1)
        case (.slides, .delete): change(.removeSlide(index), showing: min(index, last - 1))
        case (.sheets, .add): change(.addSheet(at: index + 1), showing: nil)
        case (.sheets, .delete): change(.removeSheet(index), showing: nil)
        case (_, .turn): break
        }
    }

    private func move(from: Int, to: Int) {
        guard let overview, unlocked(overview.kind), from != to, overview.entries.indices.contains(to) else { return }

        switch overview.kind {
        case .pages: change(.movePage(from: from, to: to), showing: to)
        case .slides: change(.moveSlide(from: from, to: to), showing: to)
        case .sheets: change(.moveSheet(from: from, to: to), showing: nil)
        }
    }

    /// Runs one change, which is one step of undo, and shows the page it leaves.
    private func change(_ change: DocumentPage.PagesChange, showing index: Int?) {
        overviewTarget = index
        overviewJumped = Date()
        page.change(change, showing: index)
    }

    private func chooseSlide(at index: Int) {
        page.readSlideLayouts { [weak self] layouts in
            guard let self, let overview = self.overview else { return }

            self.addSlide(layouts: layouts, from: overview.anchor(of: .add)) { [weak self] layout in
                self?.change(.addSlide(at: index, layout: layout), showing: index)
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
