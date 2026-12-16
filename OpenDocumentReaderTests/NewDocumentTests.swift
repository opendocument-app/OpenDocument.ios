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

    func testFailedImportFollowsTheMovedFileOnly() throws {
        let manager = FileManager.default
        let source = try NewDocumentSheet.create(.openDocumentText, named: "New")
        defer { try? manager.removeItem(at: source.deletingLastPathComponent()) }
        let move = try XCTUnwrap(NewDocumentMove(source))
        let documents = try XCTUnwrap(manager.urls(for: .documentDirectory, in: .userDomainMask).first)
        let folder = documents.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }

        XCTAssertNil(move.destination(from: source))
        let moved = folder.appendingPathComponent("New 2.odt")
        try manager.moveItem(at: source, to: moved)
        let other = folder.appendingPathComponent("New.odt")
        try Data("unrelated".utf8).write(to: other)
        XCTAssertNil(move.destination(from: other))
        XCTAssertEqual(move.destination(from: source)?.path, moved.resolvingSymlinksInPath().path)

        let hidden = folder.appendingPathComponent(".Trash/New.odt")
        try manager.createDirectory(at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: moved, to: hidden)
        XCTAssertNil(move.destination(from: source))
        try manager.removeItem(at: hidden)
        XCTAssertNil(move.destination(from: source))
    }

    /// On a device the app's folders are in /var, a link to /private/var, as /tmp is one here.
    func testFailedImportFollowsTheFileThroughALinkedFolder() throws {
        let manager = FileManager.default
        let name = UUID().uuidString
        let folder = URL(fileURLWithPath: "/tmp/\(name)", isDirectory: true)
        let documents = folder.appendingPathComponent("Documents", isDirectory: true)
        try manager.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("New.odt")
        try Data("new".utf8).write(to: source)
        let move = try XCTUnwrap(NewDocumentMove(source))

        let moved = documents.appendingPathComponent("New 2.odt")
        try manager.moveItem(at: source, to: moved)

        for original in [source, URL(fileURLWithPath: "/private/tmp/\(name)/New.odt")] {
            XCTAssertEqual(
                move.destination(from: original, in: documents)?.path, moved.resolvingSymlinksInPath().path)
        }
    }
}
