import UIKit

/// Where the page keeps what was changed in it.
enum PageEdits {
    /// The editor's log, of a document or a text file.
    case operations
    /// The marks on a pdf.
    case marks

    /// Evaluates to the edits as one JSON string, which a save takes.
    var script: String {
        switch self {
        case .operations: return "odr.editing.getOperations()"
        case .marks: return "odr.annotation.getAnnotations()"
        }
    }

    fileprivate var editor: String { self == .marks ? "odr.annotation" : "odr.editing" }
}

extension DocumentPage {

    // MARK: - the edit

    /// What the page takes, and whether it is a workbook.
    struct Capabilities {
        var hasSheets = false
        var abilities = EditToolBar.Abilities(gestures: [], formats: [])
    }

    /// Turns the mode on. The page tells of the selection's style only, so the caret is followed here
    /// and comes as ``PageMessage/caretMoved``.
    func startEditing(then: @escaping (Capabilities) -> Void) {
        let script = """
            odr.editing.enable();
            if (!window.appFollowsCaret) {
                window.appFollowsCaret = true;
                var appCaretTimer = 0;
                document.addEventListener('selectionchange', function () {
                    clearTimeout(appCaretTimer);
                    appCaretTimer = setTimeout(function () {
                        webkit.messageHandlers.\(PageMessage.handlerName).postMessage(
                            JSON.stringify({ type: 'caretChange' }));
                    }, 100);
                });
            }
            (function (page) {
                return { sheets: page.sheets, formats: page.editing.formats, gestures: page.editing.gestures };
            })(odr.getCapabilities())
            """
        ask(script, for: [String: Any].self) { answer in
            then(
                Capabilities(
                    hasSheets: answer?["sheets"] as? Bool ?? false,
                    abilities: .init(
                        gestures: Set(answer?["gestures"] as? [String] ?? []),
                        formats: Set(answer?["formats"] as? [String] ?? []))))
        }
    }

    func stopEditing() {
        run(
            """
            if (window.odr) {
                if (odr.editing) { odr.editing.setTool(null); odr.editing.disable(); }
                if (odr.annotation) { odr.annotation.setTool(null); }
            }
            """)
    }

    func undo(_ edits: PageEdits) {
        run("\(edits.editor).undo()")
    }

    func redo(_ edits: PageEdits) {
        run("\(edits.editor).redo()")
    }

    // MARK: - what a save takes

    func read(_ edits: PageEdits, then: @escaping (Result<String, Error>) -> Void) {
        let answer = Self.answering(late: .failure(DocumentError.getHtml), then)
        webview.evaluateJavaScript(edits.script) { value, error in
            if let error { CrashManager.shared.log(error) }

            answer((value as? String).map(Result.success) ?? .failure(error ?? DocumentError.getHtml))
        }
    }

    /// Tells the page that `payload` was taken, and answers whether it has nothing beyond it. With
    /// `always` it is told in any case.
    func commit(_ payload: String, always: Bool, then: @escaping (Bool) -> Void) {
        let script = """
            if (!always && odr.editing.getOperations() !== payload) { return false; }
            odr.editing.committed();
            return true;
            """
        let answer = Self.answering(late: false, then)
        call(script, ["payload": payload, "always": always]) { answer($0 ?? false) }
    }

    /// Whether the page has edits other than `saved`. With `stopping`, a page without any takes none
    /// until it is rendered again.
    func holds(_ edits: PageEdits, besides saved: String?, stopping: Bool, then: @escaping (Bool) -> Void) {
        let script = """
            const payload = \(edits.script);
            const holds = saved ? payload !== saved
                : Object.values(JSON.parse(payload)).some(value => Array.isArray(value) && value.length > 0);
            if (stopping && !holds) {
                if (odr.annotation) { odr.annotation.setTool(null); }
                if (odr.editing) { odr.editing.disable(); }
            }
            return holds;
            """
        call(script, ["saved": saved ?? "", "stopping": stopping]) { then($0 ?? false) }
    }

    /// Notes from now on whether something is typed with an input method, or a finger or pencil is
    /// down.
    func watchForPauses() {
        run(
            """
            if (!window.odrAppBusy) {
                const busy = window.odrAppBusy = { composing: false, down: false };
                const on = (names, what, value) => names.forEach(name =>
                    window.addEventListener(
                        name, event => { busy[what] = value(event); }, { capture: true, passive: true }));
                on(['compositionstart'], 'composing', () => true);
                on(['compositionend'], 'composing', () => false);
                on(['pointerdown'], 'down', () => true);
                on(['pointerup', 'pointercancel'], 'down', () => false);
                on(['touchend', 'touchcancel'], 'down', event => event.touches.length > 0);
            }
            """)
    }

    /// The edits in a pause, or in any case with `insisting`; nil while something goes on.
    func readInAPause(
        _ edits: PageEdits, insisting: Bool, then: @escaping (Result<String?, Error>) -> Void
    ) {
        let isBusy = "\(!insisting) && window.odrAppBusy && (odrAppBusy.composing || odrAppBusy.down)"
        webview.evaluateJavaScript("\(isBusy) ? null : \(edits.script)") { payload, error in
            if let payload = payload as? String {
                then(.success(payload))
            } else {
                then(error.map(Result.failure) ?? .success(nil))
            }
        }
    }

    // MARK: - text

    /// Turns a style on or off, by the name the tool has in the page.
    func toggle(_ tool: EditToolBar.Tool) {
        guard let name = tool.pageName else { return }

        run("odr.editing.toggle(\(Self.literal(name)))")
    }

    /// The keys `odr.editing.format` takes.
    enum Format: String {
        case size, font, color, highlight, fill, align, list, listLabel, listStart
    }

    /// Sets each format of the selection; nil takes it off.
    func format(_ formats: [Format: Any?]) {
        let values = formats.map { ($0.key.rawValue, $0.value ?? NSNull()) }
        run("odr.editing.format(\(Self.literal(Dictionary(uniqueKeysWithValues: values))))")
    }

    func shiftIndent(out: Bool) {
        run("odr.editing.shiftIndent(\(out))")
    }

    /// The colours the document uses, as `#rrggbb`.
    func readColors(_ then: @escaping ([String]) -> Void) {
        ask("window.odr && odr.editing ? odr.editing.documentColors() : []", for: [Any].self) { colors in
            then(
                (colors ?? []).compactMap { $0 as? String }.filter {
                    $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
                })
        }
    }

    // MARK: - tables and sheets

    /// Whether the caret is in a table of a text, which the page does not report.
    func findTable(_ then: @escaping (Bool) -> Void) {
        let script = """
            (function () {
                var s = getSelection(), n = s && s.rangeCount ? s.getRangeAt(0).startContainer : null;
                var e = n && (n.nodeType === 1 ? n : n.parentElement);
                return !!(e && e.closest('table'));
            })()
            """
        ask(script) { then($0 ?? false) }
    }

    func insertTable() {
        run("odr.editing.insertTable({ rows: 3, columns: 3 })")
    }

    func removeTable() {
        run("odr.editing.removeTable()")
    }

    /// Changes rows or columns of the table of a text that the caret is in.
    func changeTable(_ change: EditToolBar.Structure) {
        switch change {
        case .insertRowsAbove: run("odr.editing.insertTableRow()")
        case .insertRowsBelow: run("odr.editing.insertTableRow({ after: true })")
        case .deleteRows: run("odr.editing.removeTableRow()")
        case .insertColumnsLeft: run("odr.editing.insertTableColumn()")
        case .insertColumnsRight: run("odr.editing.insertTableColumn({ after: true })")
        case .deleteColumns: run("odr.editing.removeTableColumn()")
        }
    }

    /// Changes the selected rows or columns of a sheet.
    func changeSheet(_ change: EditToolBar.Structure) {
        switch change {
        case .insertRowsAbove: run("odr.editing.insertRows('above')")
        case .insertRowsBelow: run("odr.editing.insertRows('below')")
        case .deleteRows: run("odr.editing.deleteRows()")
        case .insertColumnsLeft: run("odr.editing.insertColumns('left')")
        case .insertColumnsRight: run("odr.editing.insertColumns('right')")
        case .deleteColumns: run("odr.editing.deleteColumns()")
        }
    }

    /// The names of the sheets and the one shown, as they are after an edit.
    func readSheets(_ then: @escaping (_ names: [String], _ shown: Int?) -> Void) {
        ask("[odr.editing.sheetNames(), odr.getPage()]", for: [Any].self) { answer in
            guard let answer, answer.count == 2, let names = answer[0] as? [String], !names.isEmpty else { return }

            then(names, answer[1] as? Int)
        }
    }

    /// Whether a formula reads another sheet. The page computes only the sheet
    /// that is edited, so such a formula keeps its old result there.
    func readsAcrossSheets(_ then: @escaping (Bool) -> Void) {
        let script = """
            Array.from(document.querySelectorAll('[data-odr-reads]')).some(function (cell) {
                var sheet = cell.closest('[data-odr-sheet]');
                return cell.getAttribute('data-odr-reads').split(' ').some(function (box) {
                    return box !== '' && sheet !== null && box.split(',')[0] !== sheet.getAttribute('data-odr-sheet');
                });
            })
            """
        ask(script) { then($0 ?? false) }
    }

    // MARK: - marks and the pen

    /// Arms a marker of a pdf, puts it down where it is armed, or marks the selection with it. With
    /// `recolor` it takes a new colour. Answers the marker armed now.
    func pressMarker(
        _ tool: EditToolBar.Tool, color: UIColor, recolor: Bool, then: @escaping (_ armed: String?) -> Void
    ) {
        guard let name = tool.pageName else { return }

        let style = Self.literal(["color": color.deviceRGB, "width": 2] as [String: Any])
        ask("odr.annotation.\(recolor ? "recolor" : "press")(\(Self.literal(name)), \(style))", then: then)
    }

    func disarmMarker() {
        run("odr.annotation.setTool(null)")
    }

    /// Arms `strokes`, which the next tap on the page places. A selection left from marking is no
    /// place for a signature.
    func armSignature(_ strokes: [[Double]], color: UIColor, then: @escaping (_ armed: String?) -> Void) {
        let script = """
            getSelection().removeAllRanges();
            odr.annotation.setStamp({ strokes: strokes });
            return odr.annotation.press('stamp', { color: color, width: 1.5 });
            """
        call(script, ["strokes": strokes, "color": color.deviceRGB], then: then)
    }

    /// Arms the pen or the eraser of a document, or puts it down where it is armed. The caret goes
    /// with the keyboard, which would stand over the page that is drawn on.
    func pressPen(
        _ tool: EditToolBar.Tool, color: UIColor, keepsArmed: Bool, then: @escaping (_ armed: String?) -> Void
    ) {
        guard let name = tool.pageName.map(Self.literal) else { return }

        let script = """
            (function () {
                var e = odr.editing, on = \(keepsArmed) || e.getTool() !== \(name);
                e.setPen({ color: '\(color.hexString)', width: '2pt' });
                e.setTool(on ? \(name) : null);
                if (e.getTool() && document.activeElement) { document.activeElement.blur(); }
                return e.getTool();
            })()
            """
        ask(script, then: then)
    }

    // MARK: - pictures and comments

    /// Whether the text has a caret to put something at. If not, the pen goes down, as it takes the
    /// caret away.
    func findCaret(_ then: @escaping (Bool) -> Void) {
        let script = """
            (function () {
                if (getSelection().rangeCount) { return true; }
                if (odr.editing.getTool()) { odr.editing.setTool(null); }
                return false;
            })()
            """
        ask(script) { then($0 ?? false) }
    }

    /// Keeps where an insert goes: the selection as it is now, which a sheet over the page can take
    /// away.
    func keepSelection() {
        run(
            """
            (function () {
                var s = getSelection();
                window.odrAppRange = s.rangeCount ? s.getRangeAt(0).cloneRange() : null;
            })()
            """)
    }

    /// At the kept selection, or in the middle of the current slide. A refusal comes as a message.
    func insert(_ picture: InsertedPicture, size: CGSize, onSlide: Bool) {
        let slide = onSlide ? "\(Self.currentSlide)\nif (i < 0) return false; picture.page = i;\n" : ""
        insert(
            "\(slide)return odr.editing.insertImage(picture);",
            [
                "picture": [
                    "data": picture.data.base64EncodedString(), "type": picture.type,
                    "width": String(format: "%.2fpt", size.width), "height": String(format: "%.2fpt", size.height),
                ]
            ])
    }

    func insertComment(_ text: String, author: String) {
        insert("return odr.editing.insertComment({ text: text, author: author });", ["text": text, "author": author])
    }

    /// Runs `body` with the kept selection, put back if the page lost it.
    private func insert(_ body: String, _ arguments: [String: Any]) {
        let restore = """
            if (window.odrAppRange && !getSelection().rangeCount) {
                getSelection().addRange(window.odrAppRange);
            }
            window.odrAppRange = null;

            """
        call(restore + body, arguments)
    }
}
