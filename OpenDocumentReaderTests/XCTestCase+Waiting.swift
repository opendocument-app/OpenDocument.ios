import WebKit
import XCTest

@testable import OpenDocumentReader

extension XCTestCase {

    /// Long, because a simulator under load is slow; a test that passes never waits it out.
    static var patience: TimeInterval { 240 }

    /// Lets the run loop turn, which is where the page's messages arrive.
    func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [expectation(description: "a turn of the run loop")], timeout: seconds)
    }

    func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(Self.patience)
        while Date() < deadline {
            if condition() { return }
            pause(0.1)
        }

        XCTFail("timed out", file: file, line: line)
    }

    func waitForPage(
        in webview: WKWebView, where condition: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(Self.patience)
        while Date() < deadline {
            if evaluate(condition, in: webview) as? Bool == true { return }
            pause(0.1)
        }

        XCTFail("timed out waiting for \(condition)", file: file, line: line)
    }

    func evaluate(_ script: String, in webview: WKWebView) -> Any? {
        let done = expectation(description: "evaluated")
        var result: Any?
        webview.evaluateJavaScript(script) { value, _ in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: Self.patience)

        return result
    }

    /// Waits for a message that stops nothing, by its key.
    func waitForTheToast(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let message = NSLocalizedString(key, comment: "")
        waitUntil(file: file, line: line) { Toast.current?.message == message }
    }

    /// A copy of a file from the test bundle, which is read-only, in the app's documents.
    func copyFixture(named name: String = "test", ofType pathExtension: String) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let copy = documents.appendingPathComponent(name + "." + pathExtension)
        try? FileManager.default.removeItem(at: copy)

        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: pathExtension))
        try FileManager.default.copyItem(at: fixture, to: copy)

        return copy
    }
}
