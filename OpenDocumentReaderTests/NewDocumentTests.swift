import OdrCoreObjC
import UniformTypeIdentifiers
import XCTest

@testable import OpenDocumentReader

/// New makes each kind in both formats, as files the app opens and the browser may file.
final class NewDocumentTests: XCTestCase {

    func testEveryKindIsMadeInBothFormats() throws {
        XCTAssertEqual(NewDocumentSheet.kinds.count, 3)

        let editorTypes = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? [])
            .filter { $0["CFBundleTypeRole"] as? String == "Editor" }
            .flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
            .compactMap(UTType.init)

        for kind in NewDocumentSheet.kinds {
            for type in [kind.openDocument, kind.office] {
                let url = try NewDocumentSheet.create(type, named: kind.label)
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

                XCTAssertEqual(url.deletingPathExtension().lastPathComponent, kind.label)
                let file = try DecodedFile.decode(path: url.path)
                XCTAssertEqual(file.fileType, type)

                // the browser files only what the app declares it edits
                let uti = try XCTUnwrap(UTType(filenameExtension: url.pathExtension))
                XCTAssertTrue(editorTypes.contains { uti.conforms(to: $0) }, "\(uti) is declared as edited")
            }
        }
    }

    /// The switch starts where it was left, and each row says the ending it makes.
    func testTheSwitchIsKeptAndEachRowShowsItsEnding() throws {
        let before = NewDocumentSheet.office
        defer { NewDocumentSheet.office = before }
        NewDocumentSheet.office = true

        let sheet = NewDocumentSheet { _, _ in }
        sheet.loadViewIfNeeded()

        func find(_ identifier: String, in view: UIView) -> UIView? {
            view.accessibilityIdentifier == identifier
                ? view : view.subviews.lazy.compactMap { find(identifier, in: $0) }.first
        }
        func endings() throws -> [String?] {
            try NewDocumentSheet.kinds.map {
                try XCTUnwrap(find("new-\($0.symbol)", in: sheet.view)).accessibilityValue
            }
        }
        func expected(office: Bool) throws -> [String?] {
            try NewDocumentSheet.kinds.map { "." + (try Odr.extension(fileType: office ? $0.office : $0.openDocument)) }
        }

        let format = try XCTUnwrap(find("new-format", in: sheet.view) as? UISegmentedControl)
        XCTAssertEqual(format.selectedSegmentIndex, 1)
        XCTAssertEqual(try endings(), try expected(office: true))

        format.selectedSegmentIndex = 0
        format.sendActions(for: .valueChanged)
        XCTAssertFalse(NewDocumentSheet.office)
        XCTAssertEqual(try endings(), try expected(office: false))
    }
}
