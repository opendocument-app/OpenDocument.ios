import XCTest

@testable import OpenDocumentReader

final class AppLinkTests: XCTestCase {

    /// The scheme of the built app, not of a copy kept here: App Store Connect
    /// holds these links in the In-App Events.
    func testEachEditionClaimsItsOwnScheme() {
        let bundle = Bundle(for: DocumentViewController.self)
        let types = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }

        let expected = bundle.bundleIdentifier == "at.tomtasche.reader" ? "odr-pro" : "odr"
        XCTAssertEqual(schemes, [expected])
    }

    func testAppLinksAreNotDocuments() throws {
        XCTAssertFalse(SceneDelegate.isDocument(try XCTUnwrap(URL(string: "odr://"))))
        XCTAssertFalse(SceneDelegate.isDocument(try XCTUnwrap(URL(string: "odr-pro://open"))))
        XCTAssertTrue(SceneDelegate.isDocument(URL(fileURLWithPath: "/tmp/Inbox/report.odt")))
    }
}
