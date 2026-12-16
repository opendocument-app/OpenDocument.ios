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

    func testOnlyAPagePastTheFirstIsOpenedAt() {
        XCTAssertEqual(ReadingPosition.Place(page: 4, y: 0.5).pageToOpen, 4)
        XCTAssertNil(ReadingPosition.Place(page: 0, y: 0.5).pageToOpen)
        XCTAssertNil(ReadingPosition.Place(text: 400).pageToOpen)
    }

    func testTheTopNeedsNoWayBack() {
        XCTAssertTrue(ReadingPosition.Place(page: 0, x: -0.1, y: -0.02).isTop)
        XCTAssertTrue(ReadingPosition.Place(text: 0, y: 0).isTop)
        XCTAssertFalse(ReadingPosition.Place(page: 0, y: 0.1).isTop)
        XCTAssertFalse(ReadingPosition.Place(text: 12, y: -3).isTop)
    }

    func testThePagesAnswerIsTakenAndHandedBack() throws {
        let place = try XCTUnwrap(ReadingPosition.Place(["text": 120, "y": 0.5]))

        XCTAssertEqual(place, ReadingPosition.Place(text: 120, y: 0.5))
        XCTAssertEqual(place.forThePage as NSDictionary, ["text": 120, "y": 0.5])
        XCTAssertNil(ReadingPosition.Place(["y": 0.5]))
    }

    func testThePlacesOfOlderVersionsAreRead() throws {
        let read = { (json: String) in try JSONDecoder().decode(ReadingPosition.self, from: Data(json.utf8)) }

        XCTAssertEqual(
            try read(#"{"tab":1,"page":3,"fraction":0.2}"#), ReadingPosition(tab: 1, place: .init(page: 3)))
        XCTAssertEqual(
            try read(#"{"tab":0,"fraction":0.25}"#), ReadingPosition(tab: 0, place: .init(page: 0, y: 0.25)))
    }

    func testTheUrlOpensAtThePage() throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:1234/odr1/document.html#page=1"))

        XCTAssertEqual(
            ReadingPosition.url(url, at: 4).absoluteString, "http://127.0.0.1:1234/odr1/document.html#page=5")
        XCTAssertEqual(ReadingPosition.url(url, at: nil), url)
    }

    func testAPositionIsKeptPerFileAndTheLatestReplacesIt() {
        let file = URL(fileURLWithPath: "/tmp/a.odt")
        ReadingPositions.remember(ReadingPosition(tab: 1, place: .init(text: 25)), of: file)
        ReadingPositions.remember(ReadingPosition(tab: 2, place: .init(page: 3, y: 0.5)), of: file)

        XCTAssertEqual(ReadingPositions.position(of: file), ReadingPosition(tab: 2, place: .init(page: 3, y: 0.5)))
        XCTAssertNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/b.odt")))
    }

    func testOnlyTheLatestFilesAreKept() {
        for index in 0...ReadingPositions.limit {
            ReadingPositions.remember(
                ReadingPosition(tab: 0, place: .init(text: 5)), of: URL(fileURLWithPath: "/tmp/\(index).odt"))
        }

        XCTAssertNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/0.odt")))
        XCTAssertNotNil(ReadingPositions.position(of: URL(fileURLWithPath: "/tmp/\(ReadingPositions.limit).odt")))
    }
}
