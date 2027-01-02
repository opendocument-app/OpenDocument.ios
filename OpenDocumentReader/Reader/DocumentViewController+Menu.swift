import UIKit

/// The reader's menu: what to do with the file, reading, and the look of the page.
extension DocumentViewController {

    /// The reader's menu at its button, built as it opens: what to do with the file, reading, the
    /// look of the page as checkmarks, then the edition's own row.
    func setUpMenu() {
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
                        ) { [weak self] _ in self?.session.confirmDiscardingChanges() }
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
    func textScaleMenu() -> UIMenu {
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
    func lookToggle(_ title: String, isOn: Bool, toggle: @escaping () -> Void) -> UIAction {
        let action = UIAction(title: NSLocalizedString(title, comment: "")) { _ in
            toggle()
        }
        action.state = isOn ? .on : .off

        return action
    }

    // MARK: - what the rows do

    /// The file as it is on disk, to another app or a contact.
    func shareDocument() {
        guard let url = document?.fileURL else { return }

        AnalyticsManager.shared.report("menu_share")

        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.barButtonItem = menuButton
        present(share, animated: true)
    }

    func printDocument() {
        AnalyticsManager.shared.report("menu_print")

        if let document, document.isPrintablePdf, !session.hasUnsavedEdits {
            printer.print(document, from: webview, asFile: true)
        } else {
            page.preparePrint { [weak self] in
                guard let self else { return }

                self.printer.print(self.document, from: self.webview, asFile: false)
            }
        }
    }

    /// Not during an edit, nor for a page the system draws.
    var canReadAloud: Bool {
        guard let document, document.hasText, !isEditingDocument else { return false }

        return webview.url.map(isDocumentPage) ?? false
    }

    func toggleFullscreen() {
        isFullscreen.toggle()

        AnalyticsManager.shared.report(isFullscreen ? "menu_fullscreen_enter" : "menu_fullscreen_leave")

        setNeedsStatusBarAppearanceUpdate()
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
    func showTextScaleInOpenMenu() {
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

    /// The look or editing scope changed. Keep the page in view across the new render.
    @objc func reloadWhileReading() {
        guard let document, !isEditingDocument, document.result != nil else { return }

        // before the place is known, so the old page is what stays on screen
        coverPage()
        keepPlace { [weak self] in
            guard let self, let document = self.document else { return }

            self.switchPage(to: document.page, reloading: true)
        }
    }
}
