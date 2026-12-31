import WebKit
import XCTest

extension XCTestCase {

    /// Ends the web process of `webview`, as the system does when memory is short. It sends the signal
    /// itself: what WebKit offers can fail under load, and then reports the process gone all the same.
    func endPageProcess(of webview: WKWebView, file: StaticString = #filePath, line: UInt = #line) {
        let process = { webview.value(forKey: "_webProcessIdentifier") as? pid_t ?? 0 }
        let ending = process()
        guard ending > 0 else { return XCTFail("the page has no process", file: file, line: line) }

        kill(ending, SIGKILL)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in process() != ending }, object: nil)
        wait(for: [gone], timeout: 60)
    }
}
