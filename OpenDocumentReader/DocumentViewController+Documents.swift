import UIKit

/// The reader as one of several - see DocumentsViewController.
extension DocumentViewController {

    var documents: DocumentsViewController? { parent as? DocumentsViewController }

    /// Whether the bar, the banner and the keys are this reader's.
    var isInFront: Bool { documents.map { $0.front?.reader === self } ?? true }

    // MARK: - coming and going

    func cameToFront() {
        startAds()
        askAgainForThePassword()
    }

    /// The file was opened again. What another app put there comes in, unless there are edits here.
    func readFileAgain() {
        guard let document, hasRenderedDocument, let file = FileStamp(of: document.fileURL), file != document.original
        else { return }

        if document.edit || document.restored != nil {
            documentChangedOutside(document)
        } else {
            keepPlace { [weak document] in document?.reload() }
        }
    }

    /// Another document has the bar now. Without a place on screen this one may be stopped.
    func leftFront(isShown: Bool) {
        if !searchBar.isHidden { searchBar.resignFirstResponder() }
        view.endEditing(true)
        guard !isShown else { return }

        readAloud.stop()
        rememberPosition()
        keepBeforeLeaving()
    }

    /// Keeps what the document needs to come back. `isSafe` says that nothing would be lost.
    func keepForReturn(_ then: @escaping (_ kept: Checkpoint?, _ isSafe: Bool) -> Void) {
        // it never got to its edit, so its checkpoint is still the whole of it
        if autosave == nil, let restored = document?.restored { return then(restored, true) }
        guard holdsUnsavedEdits else { return then(nil, true) }
        guard document?.edit == true, let autosave else { return then(nil, false) }

        autosave.keepForReturn { then($0, $0 != nil) }
    }

    /// Closes the document without a word, for a reader that goes. Its checkpoint stays, and is
    /// offered again unless something else holds it.
    func letGo() {
        releaseChanges()
        whenEditIsReady = nil
        document?.close()
        document = nil
    }

    // MARK: - the name, the tabs and the number

    func setUpOpenDocuments() {
        toolBar.addSubview(documentTabs)
        toolBar.addSubview(documentNumber)
        documentTabs.isHidden = true
        documentNumber.isHidden = true

        documentTabs.onSelect = { [weak self] index in
            guard let documents = self?.documents, documents.documents.indices.contains(index) else { return }
            documents.show(documents.documents[index])
        }
        documentTabs.onClose = { [weak self] index in
            guard let documents = self?.documents, documents.documents.indices.contains(index) else { return }
            documents.close(documents.documents[index])
        }
        for number in [documentNumber, documentTabs.more] {
            number.addAction(
                UIAction { [weak self, weak number] _ in self?.documents?.presentList(from: number) },
                for: .touchUpInside)
            number.addGestureRecognizer(
                UILongPressGestureRecognizer(target: self, action: #selector(numberHeld(_:))))
        }
    }

    @objc private func numberHeld(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { documents?.showPrevious() }
    }

    func showOpenDocuments() {
        guard let documents else { return }

        let open = documents.documents
        documentNumber.number = open.count
        documentTabs.show(
            open.map { DocumentTabs.Tab(name: $0.name, kind: $0.kind, isUnsaved: $0.hasUnsavedEdits) },
            selected: open.firstIndex { $0.reader === self } ?? 0)
        view.setNeedsLayout()
    }

    /// The number beside the name, or tabs in its place, from the second document on.
    func layOutOpenDocuments(in room: CGRect) {
        let isOneOfSeveral = (documents?.documents.count ?? 0) > 1
        documentTabs.isHidden = !isOneOfSeveral || !isWideWindow || room.width < DocumentNumber.size
        documentTabs.frame = room
        documentNumber.isHidden = !isOneOfSeveral || isWideWindow || room.width < DocumentNumber.size
        guard isOneOfSeveral else { return }

        if isWideWindow {
            documentTitleLabel.isHidden = true
        } else if !documentNumber.isHidden {
            documentTitleLabel.frame = CGRect(
                x: room.minX, y: room.minY, width: max(0, room.width - DocumentNumber.size), height: room.height)
            // beside the name, which stands in the middle of its room
            let name = min(documentTitleLabel.intrinsicContentSize.width, documentTitleLabel.frame.width)
            let start = documentTitleLabel.isHidden ? room.midX - 22 : documentTitleLabel.frame.midX + name / 2
            documentNumber.frame = CGRect(
                x: start, y: room.minY, width: DocumentNumber.size, height: room.height)
        }
    }

    // MARK: - the menu

    func openDocumentsMenu() -> [UIMenuElement] {
        guard let documents else { return [] }

        var rows: [UIMenuElement] = [
            UIAction(
                title: NSLocalizedString("open_another_file", comment: ""), image: UIImage(systemName: "doc.badge.plus")
            ) { [weak documents] _ in documents?.openAnotherFile() }
        ]
        // an edit on a phone leaves the number no room in the bar
        if documents.documents.count > 1, !isWideWindow, documentNumber.isHidden {
            rows.append(
                UIAction(
                    title: NSLocalizedString("open_documents", comment: ""),
                    image: UIImage(systemName: "square.on.square")
                ) { [weak documents] _ in documents?.presentList(from: nil) })
        }
        if documents.offersSideBySide || documents.isSideBySide {
            let action = UIAction(
                title: NSLocalizedString("side_by_side", comment: ""),
                image: UIImage(systemName: "rectangle.split.2x1")
            ) { [weak documents] _ in documents?.toggleSideBySide() }
            action.state = documents.isSideBySide ? .on : .off
            rows.append(action)
        }

        return rows
    }
}
