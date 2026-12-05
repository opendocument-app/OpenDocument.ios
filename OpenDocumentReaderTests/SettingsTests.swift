import XCTest

@testable import OpenDocumentReader

final class SettingsTests: XCTestCase {

    /// Documents, then About; the app without ads has no Privacy, and Pro no support rows.
    func testTheGroupsAreAndroidsInTheSameOrder() {
        let settings = SettingsViewController()
        settings.loadViewIfNeeded()

        XCTAssertEqual(
            settings.rowTitles,
            [
                [NSLocalizedString("landing_pagination_title", comment: "")],
                [
                    NSLocalizedString("whats_new", comment: ""), NSLocalizedString("settings_help", comment: ""),
                    NSLocalizedString("action_contact", comment: ""),
                    String(
                        format: NSLocalizedString("settings_version", comment: ""),
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
                ],
            ])
        XCTAssertFalse(settings.rowTitles[1][3].contains("%"))
    }
}
