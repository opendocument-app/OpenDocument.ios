import WebKit
import XCTest

extension XCTestCase {

    /// Ends the web process of `webview`, as the system does when memory is short. Under load WebKit
    /// sometimes leaves it running, so this asks until it is gone.
    func endPageProcess(of webview: WKWebView, file: StaticString = #filePath, line: UInt = #line) {
        let process = { webview.value(forKey: "_webProcessIdentifier") as? Int32 }
        let ending = process()

        for _ in 0..<10 {
            webview.perform(NSSelectorFromString("_killWebContentProcess"))
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in process() != ending }, object: nil)
            if XCTWaiter.wait(for: [gone], timeout: 5) == .completed { return }
        }

        XCTFail("the page's process does not end", file: file, line: line)
    }
}
