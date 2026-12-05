import QuickLookThumbnailing
import XCTest

@testable import OpenDocumentReader

/// The system asks the app's thumbnail extension for OpenDocument files, though the app only
/// imports their types, and gets the picture the file carries.
class ThumbnailExtensionTests: XCTestCase {

    private func representation(of fixture: String) async throws -> QLThumbnailRepresentation {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: fixture, withExtension: nil))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + fixture)
        try FileManager.default.copyItem(at: source, to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 120, height: 160), scale: 2, representationTypes: .all)

        return try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
    }

    func testAFileWithAPictureGetsIt() async throws {
        // test.odt carries Thumbnails/thumbnail.png
        let representation = try await representation(of: "test.odt")

        XCTAssertEqual(representation.type, .thumbnail)
        XCTAssertGreaterThan(representation.uiImage.size.height, representation.uiImage.size.width)
    }

    func testAFileWithoutOneKeepsItsIcon() async throws {
        // test.ods carries none
        let representation = try await representation(of: "test.ods")

        XCTAssertNotEqual(representation.type, .thumbnail)
    }
}
