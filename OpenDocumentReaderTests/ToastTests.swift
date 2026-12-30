import XCTest

@testable import OpenDocumentReader

final class ToastTests: XCTestCase {

    /// All of it can be seen, and what lies under it can still be tapped.
    func testAToastIsOnScreenAndTakesNoTouches() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let screen = UIViewController()
        window.rootViewController = screen
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        screen.showToast(message: String(repeating: "A long message. ", count: 10), seconds: 60)
        window.layoutIfNeeded()

        let bubble = try XCTUnwrap(Toast.current?.bubble)
        let place = bubble.convert(bubble.bounds, to: window)
        XCTAssertGreaterThan(place.height, 20)
        XCTAssertTrue(window.bounds.inset(by: window.safeAreaInsets).contains(place), "\(place)")
        XCTAssertGreaterThan(place.minY, window.bounds.midY)
        XCTAssertTrue(window.hitTest(CGPoint(x: place.midX, y: place.midY), with: nil) === screen.view)
    }

    func testANewToastTakesThePlaceOfTheLast() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        Toast.show("one", seconds: 60, in: window)
        Toast.show("two", seconds: 60, in: window)

        XCTAssertEqual(window.subviews.compactMap { ($0 as? Toast)?.message }, ["two"])
    }
}
