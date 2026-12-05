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
}
