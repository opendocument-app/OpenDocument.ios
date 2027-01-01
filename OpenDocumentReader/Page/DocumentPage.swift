import WebKit

/// The page odrcore made of a document, as the reader talks to it: every script the app runs in it
/// is here and in the extensions. What the page says by itself comes as a ``PageMessage``.
struct DocumentPage {

    let webview: WKWebView

    /// A script whose answer nobody needs.
    func run(_ script: String) {
        webview.evaluateJavaScript(script) { _, error in
            if let error { CrashManager.shared.log(error) }
        }
    }

    /// Hands over what `script` evaluates to, nil for anything but an `Answer`. The web view is held
    /// until then, as the reader may be closing.
    func ask<Answer>(_ script: String, for _: Answer.Type = Answer.self, then: @escaping (Answer?) -> Void) {
        webview.evaluateJavaScript(script) { [webview] answer, error in
            _ = webview
            if let error { CrashManager.shared.log(error) }

            then(answer as? Answer)
        }
    }

    /// Runs `body` as an async function with `arguments`, and hands over what it returns.
    func call<Answer>(
        _ body: String, _ arguments: [String: Any] = [:], for _: Answer.Type = Answer.self,
        then: @escaping (Answer?) -> Void
    ) {
        webview.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result { CrashManager.shared.log(error) }

            then((try? result.get()) as? Answer)
        }
    }

    func call(_ body: String, _ arguments: [String: Any] = [:]) {
        call(body, arguments, for: Any.self) { _ in }
    }

    /// A page that hangs never answers. After half a minute the answer is `late`, and what comes then
    /// is dropped.
    static func answering<Answer>(late: Answer, _ then: @escaping (Answer) -> Void) -> (Answer) -> Void {
        var isAnswered = false
        let answer = { (answer: Answer) in
            guard !isAnswered else { return }
            isAnswered = true
            then(answer)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { answer(late) }

        return answer
    }

    /// `value` as a script writes it, quoted where it has to be. Nil is null.
    static func literal(_ value: Any?) -> String {
        let data = try? JSONSerialization.data(withJSONObject: value ?? NSNull(), options: .fragmentsAllowed)

        return data.map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    // MARK: - where the reader is

    /// Holds on to the page until it stands still: a new width would take it back to where it was.
    func show(page: Int) {
        go(to: .init(page: page)) {}
    }

    /// Past either end the page stays.
    func turn(by offset: Int) {
        run("window.odr && odr.setPage && odr.setPage(odr.getPage() + \(offset))")
    }

    /// During an edit a drag may also be the handle of a selection or the stroke of an armed pen
    /// or marker, and the page stays for both.
    func turnUnlessInUse(by offset: Int) {
        run(
            """
            (function () {
                var e = odr.editing, a = odr.annotation;
                if (!getSelection().isCollapsed || (e && e.getTool()) || (a && a.getTool())) { return; }
                odr.setPage(odr.getPage() + \(offset));
            })()
            """)
    }

    /// Shows another sheet. The blur takes a cell still open: its editor would stay over that sheet.
    func show(sheet: Int) {
        run("if (document.activeElement) { document.activeElement.blur() } odr.setPage(\(sheet))")
    }

    /// The same for a page that just loaded, and may be there already.
    func show(firstSheet sheet: Int) {
        run("if (odr.getPage() !== \(sheet)) { odr.setPage(\(sheet)) }")
    }

    /// Nil for a page that is not odrcore's.
    func readPlace(_ then: @escaping (ReadingPosition.Place?) -> Void) {
        ask("window.odr && odr.getPosition ? odr.getPosition() : null", for: [String: Any].self) {
            then($0.flatMap(ReadingPosition.Place.init))
        }
    }

    /// Calls `then` once the page is there.
    func go(to place: ReadingPosition.Place, then: @escaping () -> Void) {
        call(
            "return window.odr && odr.setPosition ? await odr.setPosition(place, { timeout: 10000 }) : false;",
            ["place": place.forThePage], for: Bool.self
        ) { _ in then() }
    }

    // MARK: - reading

    func scaleText(to scale: Double) {
        run("window.odr && odr.setTextScale && odr.setTextScale(\(scale))")
    }

    func canSearch(_ then: @escaping (Bool) -> Void) {
        ask("typeof odr === 'object' && typeof odr.search === 'function'") { then($0 ?? false) }
    }

    /// Finds every hit, and `then` runs once they are marked.
    func search(_ text: String, then: @escaping () -> Void = {}) {
        call("odr.search(query)", ["query": text], for: Any.self) { _ in then() }
    }

    func searchNext(_ text: String) {
        call("odr.searchNext(query)", ["query": text])
    }

    /// Starts the slide show at the slide on screen. Answers false where it does not start, and nil
    /// for a page still loading.
    func startPresenting(_ then: @escaping (Bool?) -> Void) {
        ask("window.odr && odr.presentation ? odr.presentation.start() : null", then: then)
    }

    func stopPresenting() {
        run("window.odr && odr.presentation && odr.presentation.stop()")
    }

    /// What the voice asks of the page, which hands out the text block by block.
    enum ReadingStep {
        /// At the selection, or else at what is in view.
        case start
        case stop, previous, next
        /// The voice is at these characters of a block.
        case speaking(block: String, NSRange)
        case spoken(block: String)

        fileprivate var script: String {
            switch self {
            case .start: return "start('selection', { continuous: true })"
            case .stop: return "stop()"
            case .previous: return "previous()"
            case .next: return "next()"
            case .speaking(let block, let range):
                return "progress(\(literal(block)), \(range.lowerBound), \(range.upperBound))"
            case .spoken(let block): return "done(\(literal(block)))"
            }
        }
    }

    func readAloud(_ step: ReadingStep, then: @escaping (Bool) -> Void = { _ in }) {
        ask("!!(window.odr && odr.readAloud && odr.readAloud.\(step.script))") { then($0 ?? false) }
    }

    // MARK: - waiting for it

    /// Loads every part of the page with its fonts and pictures, which would print as empty space,
    /// and calls `then` once they are in, or after half a minute.
    func preparePrint(then: @escaping () -> Void) {
        call("if (window.odr && odr.preparePrint) { await odr.preparePrint(); }", for: Any.self) { _ in then() }
    }

    /// Calls `then` two frames after no paginated root is hidden, or after two seconds. odrcore hides
    /// a paginated document until its first pages fill the view.
    func waitUntilPainted(then: @escaping () -> Void) {
        let script = """
            await new Promise(function (done) {
                var deadline = performance.now() + 2000;
                (function check() {
                    var hidden = document.querySelector('[data-odr-pagination=true]:not(.odr-pagination-shown)');
                    if (hidden && performance.now() < deadline) {
                        requestAnimationFrame(check);
                    } else {
                        requestAnimationFrame(function () { requestAnimationFrame(done); });
                    }
                })();
            });
            """
        call(script, for: Any.self) { _ in then() }
    }

    /// Calls `then` once the pages have not been laid out for half a second, or after ten seconds.
    func waitUntilSettled(then: @escaping () -> Void) {
        let script = """
            await new Promise(function (done) {
                var start = performance.now(), quietSince = start;
                (function check() {
                    var now = performance.now();
                    var root = document.querySelector('[data-odr-pagination=true]');
                    var busy = !innerHeight || (root && (root.hasAttribute('aria-busy')
                        || !root.classList.contains('odr-pagination-shown')));
                    if (busy) { quietSince = now; }
                    if (now - quietSince > 500 || now - start > 10000) { done(); } else { setTimeout(check, 50); }
                })();
            });
            """
        call(script, for: Any.self) { _ in then() }
    }
}
