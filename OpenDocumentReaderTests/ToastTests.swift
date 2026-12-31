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

    /// Such as the trial's screen after a save that closes the document.
    func testAScreenThatOpensDoesNotCoverTheToast() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        Toast.show("one", seconds: 60, in: window)
        let next = UIViewController()
        next.view.backgroundColor = .white
        next.modalPresentationStyle = .fullScreen
        let opened = expectation(description: "the screen opened")
        window.rootViewController?.present(next, animated: false) { opened.fulfill() }
        wait(for: [opened], timeout: 10)

        let bubble = try XCTUnwrap(Toast.current?.bubble)
        let place = bubble.convert(bubble.bounds, to: window)
        let inside = CGPoint(x: place.midX, y: place.minY + 5)
        // it fades in
        let limit = Date(timeIntervalSinceNow: 5)
        while try brightness(of: window, at: inside) >= 100, Date() < limit {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertLessThan(try brightness(of: window, at: inside), 100)
        XCTAssertGreaterThan(try brightness(of: window, at: CGPoint(x: place.midX, y: place.minY - 20)), 200)
    }

    /// What the window shows at `point`, from 0 for black to 255 for white.
    private func brightness(of window: UIWindow, at point: CGPoint) throws -> UInt8 {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(
            bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)), format: format
        )
        .image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        var pixel: UInt8 = 0
        let context = try XCTUnwrap(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(try XCTUnwrap(picture.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel
    }
}
