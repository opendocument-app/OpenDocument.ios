import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// What the tools put into the page: slides, a signature, pictures and comments.
extension EditTools {

    // MARK: - slides

    /// Changes the current slide. Add asks for a layout where there is a choice.
    func editSlide(_ edit: EditToolBar.SlideEdit) {
        AnalyticsManager.shared.report("edit_slide_\(edit)")

        switch edit {
        case .add:
            page?.readSlideLayouts { [weak self] layouts in
                guard let self, self.isEditing, self.host?.presentedViewController == nil else { return }
                self.addSlide(layouts: layouts, from: self.bar.anchor(of: .add)) { [weak self] layout in
                    self?.page?.changeSlide(.add, layout: layout)
                }
            }
        case .textBox:
            // without it the keyboard stays away until the page is tapped
            page?.webview.becomeFirstResponder()
            page?.changeSlide(edit)
        case .delete, .earlier, .later:
            page?.changeSlide(edit)
        }
    }

    /// Asks for a layout where there is a choice, and hands it to `insert`.
    func addSlide(layouts: [String], from anchor: UIView, insert: @escaping (Int) -> Void) {
        guard layouts.count > 1 else {
            if layouts.isEmpty {
                host?.editRefused(reason: "unsupportedEdit", inSheet: false)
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
        host?.present(sheet, animated: true)
    }

    // MARK: - the signature

    /// Arms the signature, which the next tap on the page places; without one yet, asks for it.
    func pressSignature() {
        signature = signature ?? Signature.load()
        guard let strokes = signature else {
            drawSignature()

            return
        }

        page?.armSignature(strokes, color: UIColor(hex: Signature.ink)) { [weak self] armed in
            guard let self else { return }

            self.showArmedMarker(armed)
            if armed == EditToolBar.Tool.sign.pageName {
                self.host?.showToast("sign_hint", seconds: 2)
            }
        }
    }

    func drawSignature() {
        guard host?.presentedViewController == nil else { return }

        signature = signature ?? Signature.load()
        let pad = SignatureViewController(
            onKeepingChange: { [weak self] in self?.keepSignature() },
            onDone: { [weak self] strokes in self?.signed(strokes) })
        host?.present(UINavigationController(rootViewController: pad), animated: true)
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
            self?.page?.disarmMarker()
            self?.pressSignature()
        }
        if host?.presentedViewController == nil {
            arm()
        } else {
            host?.dismiss(animated: true, completion: arm)
        }
    }

    // MARK: - pictures and comments

    /// Runs `insert` if the text has a caret to put something at. If not, the pen goes down, as it
    /// takes the caret away, and a message asks for one.
    func atTheCaret(_ insert: @escaping () -> Void) {
        page?.findCaret { [weak self] hasCaret in
            guard let self, self.isEditing else { return }

            guard hasCaret else {
                self.showArmedPen(nil)
                self.host?.showToast("insert_needs_cursor", seconds: 2)

                return
            }

            insert()
        }
    }

    /// The system's picker, which hands over the one picture and needs no permission.
    func pickPicture() {
        guard host?.presentedViewController == nil else { return }

        page?.keepSelection()

        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        host?.present(picker, animated: true)
    }

    /// At the caret, or in the middle of the current slide.
    func insertPicture(_ picture: InsertedPicture) {
        AnalyticsManager.shared.report("edit_insert_picture")

        page?.insert(
            picture, size: picture.size(on: host?.document?.pageSize), onSlide: host?.document?.isPresentation == true)
    }

    func askForComment() {
        guard host?.presentedViewController == nil else { return }

        page?.keepSelection()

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
        host?.present(alert, animated: true)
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

        page?.insertComment(text, author: author)
    }
}

extension EditTools: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)

        guard let provider = results.first?.itemProvider else { return }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
            let picture = data.flatMap(InsertedPicture.init(data:))
            DispatchQueue.main.async {
                guard let self, self.isEditing else { return }

                if let picture {
                    self.insertPicture(picture)
                } else {
                    self.host?.showToast("picture_failed", seconds: 2)
                }
            }
        }
    }
}
