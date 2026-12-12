import XCTest

@testable import OpenDocumentReader

class ReadingPositionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: "reading_positions")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "reading_positions")
        super.tearDown()
    }

    func testThePageComesFromTheHashOneBased() {
        XCTAssertEqual(ReadingPosition.page(ofFragment: "page=3"), 2)
        XCTAssertEqual(ReadingPosition.page(ofFragment: "a=1&page=12&b=2"), 11)
        XCTAssertNil(ReadingPosition.page(ofFragment: "page=0"))
        XCTAssertNil(ReadingPosition.page(ofFragment: "subpage=3"))
        XCTAssertNil(ReadingPosition.page(ofFragment: nil))
    }

    func testOnlyAPagePastTheFirstIsOpenedAt() {
        XCTAssertEqual(ReadingPosition(tab: 0, page: 4, fraction: 0.5).pageToOpen, 4)
        XCTAssertNil(ReadingPosition(tab: 0, page: 0, fraction: 0.5).pageToOpen)
        XCTAssertNil(ReadingPosition(tab: 0, page: nil, fraction: 0.5).pageToOpen)
    }

    func testTheUrlOpensAtThePage() throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:1234/odr1/document.html#page=1"))

        XCTAssertEqual(
            ReadingPosition.url(url, at: 4).absoluteString, "http://127.0.0.1:1234/odr1/document.html#page=5")
        XCTAssertEqual(ReadingPosition.url(url, at: nil), url)
    }

    func testAPositionIsKeptPerFileAndTheLatestReplacesIt() {
        let file = URL(fileURLWithPath: "/tmp/a.odt")
        ReadingPositions.remember(ReadingPosition(tab: 1, page: nil, fraction: 0.25), of: file)
        ReadingPositions.remember(ReadingPosition(tab: 2, page: 3, fraction: 0), of: file)

        XCTAssertEqual(ReadingPositions.position(of: file), ReadingPosition(tab: 2, page: 3, fraction: 0))
        XCTAssertNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/b.odt")))
    }

    func testOnlyTheLatestFilesAreKept() {
        for index in 0...ReadingPositions.limit {
            ReadingPositions.remember(
                ReadingPosition(tab: 0, page: nil, fraction: 0.5), of: URL(fileURLWithPath: "/tmp/\(index).odt"))
        }

        XCTAssertNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/0.odt")))
        XCTAssertNotNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/\(ReadingPositions.limit).odt")))
    }
}
