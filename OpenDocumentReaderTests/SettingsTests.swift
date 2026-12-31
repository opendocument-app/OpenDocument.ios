import XCTest

@testable import OpenDocumentReader

final class SettingsTests: XCTestCase {

    /// Documents, then About; the app without ads has no Privacy, and Pro no support rows.
    func testTheGroupsAreAndroidsInTheSameOrder() throws {
        try XCTSkipIf(Features.withAds || Pass.shared.offersSupport, "the Full app's layout")

        let settings = SettingsViewController()
        settings.loadViewIfNeeded()

        XCTAssertEqual(
            settings.rowTitles,
            [
                [
                    NSLocalizedString("landing_pagination_title", comment: ""),
                    NSLocalizedString("settings_text_size", comment: ""), NSLocalizedString("mark_sign", comment: ""),
                ],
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

    /// Until the reader picks a size, documents open at the phone's, at the nearest step.
    func testTheTextSizeStartsAtThePhones() {
        XCTAssertEqual(ReadingSettings.textScale(for: .large), 1)
        XCTAssertEqual(ReadingSettings.textScale(for: .extraSmall), 0.85)
        XCTAssertEqual(ReadingSettings.textScale(for: .extraLarge), 1.15)
        XCTAssertEqual(ReadingSettings.textScale(for: .accessibilityExtraExtraExtraLarge), 3)
        for category in [UIContentSizeCategory.small, .extraExtraLarge, .accessibilityMedium] {
            XCTAssertTrue(ReadingSettings.textScales.contains(ReadingSettings.textScale(for: category)))
        }
    }

    /// Settings shows the kept signature, moves it to a new choice, and deletes it.
    func testTheSignatureIsKeptAndDeletedInSettings() throws {
        try? Signature.remove()
        UserDefaults.standard.removeObject(forKey: Signature.keepingKey)
        defer {
            try? Signature.remove()
            UserDefaults.standard.removeObject(forKey: Signature.keepingKey)
        }
        let choices = Signature.Keeping.allCases.map(\.label)
        let draw = NSLocalizedString("sign_new", comment: "")
        let delete = NSLocalizedString("sign_delete", comment: "")

        let empty = SignatureSettingsViewController()
        empty.loadViewIfNeeded()
        XCTAssertEqual(empty.rowTitles, [[NSLocalizedString("sign_none_kept", comment: "")], choices, [draw]])

        let strokes = [[10.0, 40, 90, 10]]
        try Signature.save(strokes)
        let settings = SignatureSettingsViewController()
        settings.loadViewIfNeeded()
        XCTAssertEqual(settings.rowTitles, [[""], choices, [draw, delete]])

        settings.choose(.backups)
        XCTAssertEqual(Signature.load(), strokes)
        XCTAssertEqual(
            try Signature.file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, false)

        settings.delete()
        XCTAssertNil(Signature.load())
        XCTAssertEqual(settings.rowTitles.last, [draw])
    }

    /// A drawing handed to a pad of another size keeps its shape and its place on the line.
    func testASignatureKeepsItsShapeOnALargerPad() {
        let pad = SignaturePad(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        pad.take([[50, 75, 150, 25]], drawnIn: CGSize(width: 200, height: 100))

        // twice as large is as much as fits; the middle of the line stays the middle
        XCTAssertEqual(pad.strokes, [[100, 225, 300, 125]])
    }
}

extension UITableViewController {

    /// The rows' titles, by section.
    fileprivate var rowTitles: [[String]] {
        (0..<numberOfSections(in: tableView)).map { section in
            (0..<tableView(tableView, numberOfRowsInSection: section)).map {
                tableView(tableView, cellForRowAt: IndexPath(row: $0, section: section)).textLabel?.text ?? ""
            }
        }
    }
}
