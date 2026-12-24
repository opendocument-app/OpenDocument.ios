import WebKit
import XCTest

@testable import OpenDocumentReader

class LockedDocumentTests: XCTestCase {
    private let temporaryDirectory = NSTemporaryDirectory()
    private var documentURL: URL!
    private var window: UIWindow!
    private var controller: DocumentViewController!
    private var document: Document!

    override func setUpWithError() throws {
        documentURL = try copyFixture()
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        controller = nil
        document = nil
    }

    /// Out of the read-only test bundle, and away from the temporary directory
    /// translating uses for its cache and output.
    private func copyFixture(_ name: String = "test-encrypted", ofType pathExtension: String = "doc") throws -> URL {
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)

        let url = documentsURL.appendingPathComponent("locked." + pathExtension)
        try? FileManager.default.removeItem(at: url)

        let bundlePath = try XCTUnwrap(Bundle(for: Self.self).path(forResource: name, ofType: pathExtension))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: bundlePath), to: url)

        return url
    }

    /// The password of the `test-encrypted` Office files, from `OpenDocument.test/index.csv`.
    private let fixturePassword = "password"

    /// odrcore 7.7.0 decrypts RC4, so a locked legacy Word file asks for its
    /// password like any other locked file.
    func testALockedLegacyFileAsksForItsPassword() throws {
        let wrapper = CoreWrapper()

        for password in [nil, "secret"] {
            XCTAssertThrowsError(
                try wrapper.translate(
                    documentURL.path, into: temporaryDirectory, with: password,
                    editable: false, scope: .document)
            ) { error in
                XCTAssertEqual((error as NSError).code, CoreWrapperError.wrongPassword.rawValue)
            }
        }
    }

    func testALockedLegacyFileOpensWithItsPassword() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            documentURL.path, into: temporaryDirectory, with: fixturePassword,
            editable: false, scope: .document)

        XCTAssertFalse(wrapper.pageURLs.isEmpty)
    }

    /// The reader keeps the document and puts the password prompt up.
    func testALockedLegacyFileShowsThePasswordPrompt() throws {
        try present(documentURL)

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)

        let alert = try XCTUnwrap(waitForAlert())

        XCTAssertEqual(alert.title, NSLocalizedString("toast_error_password_protected", comment: ""))
        XCTAssertEqual(alert.textFields?.count, 1)
        XCTAssertEqual(
            alert.actions.map(\.title),
            [NSLocalizedString("cancel", comment: ""), NSLocalizedString("ok", comment: "")])
        XCTAssertNotNil(controller.document, "the reader let go of the document")
    }

    /// odrcore edits an odt, but cannot save one it holds decrypted with its
    /// password: Edit stays, dimmed, and only says why.
    func testAPasswordProtectedOdtOpensButDoesNotEdit() throws {
        let wrapper = CoreWrapper()

        try wrapper.translate(
            try copyFixture("test-password", ofType: "odt").path, into: temporaryDirectory,
            with: odtPassword, editable: true, scope: .document)

        XCTAssertFalse(wrapper.isEditable)
        XCTAssertTrue(wrapper.isLockedByPassword)
    }

    /// odrcore 7.16.1 calls these savable, but would save them without their password.
    func testAPasswordProtectedWorkbookOrDeckOpensButDoesNotEdit() throws {
        for pathExtension in ["xlsx", "pptx"] {
            let wrapper = CoreWrapper()

            try wrapper.translate(
                try copyFixture(ofType: pathExtension).path, into: temporaryDirectory,
                with: fixturePassword, editable: true, scope: .document)

            XCTAssertFalse(wrapper.pageURLs.isEmpty, pathExtension)
            XCTAssertFalse(wrapper.isEditable, pathExtension)
            XCTAssertTrue(wrapper.isLockedByPassword, pathExtension)
        }
    }

    func testEditOverAPasswordProtectedOdtSaysWhy() throws {
        try present(try copyFixture("test-password", ofType: "odt"))
        document.password = odtPassword

        let opened = expectation(description: "opened")
        document.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 60)
        waitForPage(where: "document.body.innerText.length > 0")

        XCTAssertTrue(controller.canEdit)
        XCTAssertEqual(
            controller.editButton.accessibilityValue, NSLocalizedString("action_unavailable", comment: ""))

        controller.editDocument()

        let toast = try XCTUnwrap(waitForAlert())
        XCTAssertEqual(toast.message, NSLocalizedString("edit_refused_encrypted", comment: ""))
        XCTAssertFalse(document.edit)
    }

    /// The password of `test-password.odt`.
    private let odtPassword = "passwort"

    private func waitForAlert() -> UIAlertController? {
        let deadline = Date().addingTimeInterval(30)

        while Date() < deadline {
            if let alert = controller.presentedViewController as? UIAlertController { return alert }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        return nil
    }

    // MARK: - helpers

    private func present(_ url: URL) throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: DocumentViewController.self))
        controller = try XCTUnwrap(
            storyboard.instantiateViewController(withIdentifier: "TextDocumentViewController")
                as? DocumentViewController)

        document = Document(fileURL: url)
        controller.document = document

        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()

        controller.view.layoutIfNeeded()
    }

    private func waitForPage(
        where condition: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(60)

        while Date() < deadline {
            if evaluate(condition) as? Bool == true { return }

            _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: 0.1)
        }

        XCTFail("timed out waiting for \(condition)", file: file, line: line)
    }

    @discardableResult
    private func evaluate(_ script: String) -> Any? {
        let done = expectation(description: "evaluated")
        var result: Any?

        controller.webview.evaluateJavaScript(script) { value, _ in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 30)

        return result
    }
}
