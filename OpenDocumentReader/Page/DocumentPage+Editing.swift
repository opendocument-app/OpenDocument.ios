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

    /// Turns the mode on. The page tells of the selection as it moves, and is asked here to tell of
    /// the one there is.
    func startEditing(then: @escaping (Capabilities) -> Void) {
        let script = """
            odr.editing.enable();
            document.dispatchEvent(new Event('selectionchange'));
            (function (page) {
                return {
                    sheets: page.sheets, formats: page.editing.formats, gestures: page.editing.documentGestures
                };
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
                if (odr.editing) { odr.editing.disable(); }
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

    func readMarks(then: @escaping (String?) -> Void) {
        ask(PageEdits.marks.script, then: Self.answering(late: nil, then))
    }

    /// Takes the edits out of the page, which has them no more and starts its undo over. However late
    /// the answer comes, they are only in it. Nil where the page failed.
    func takeOperations(then: @escaping (String?) -> Void) {
        ask("odr.editing.takeOperations()", then: then)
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

    /// The edits in a pause, or in any case with `insisting`; nil while something is typed with an
    /// input method, or a finger or pencil is down.
    func readInAPause(
        _ edits: PageEdits, insisting: Bool, then: @escaping (Result<String?, Error>) -> Void
    ) {
        let script = """
            (function (activity) {
                return \(!insisting) && (activity.composing || activity.pressed) ? null : \(edits.script);
            })(odr.getActivity())
            """
        webview.evaluateJavaScript(script) { payload, error in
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

    func insertTable() {
        run("odr.editing.insertTable({ rows: 3, columns: 3 })")
    }

    func removeTable() {
        run("odr.editing.removeTable()")
    }

    /// Changes the selected rows or columns of a sheet, or those at the caret in a table of a text.
    func changeTable(_ change: EditToolBar.Structure) {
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

    private static let typesFormula = "(document.activeElement?.value ?? '').startsWith('=')"

    /// Ends the typing in a cell, so that the page knows what its value changes. A formula stays open,
    /// as the page drops one that is not complete; answers whether there is one.
    func closeOpenCell(then: @escaping (_ isTypingFormula: Bool) -> Void) {
        let script = """
            (function (isFormula) {
                if (!isFormula && document.activeElement) { document.activeElement.blur(); }
                return isFormula;
            })(\(Self.typesFormula))
            """
        ask(script, then: Self.answering(late: nil) { then($0 ?? false) })
    }

    func isTypingFormula(_ then: @escaping (Bool) -> Void) {
        ask(Self.typesFormula) { then($0 ?? false) }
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

    /// Arms the pen or the eraser of a document, or puts it down where it is armed; see
    /// ``PageMessage/penArmed(_:)``. The caret goes with the keyboard, which would stand over the page
    /// that is drawn on.
    func pressPen(_ tool: EditToolBar.Tool, color: UIColor, keepsArmed: Bool) {
        guard let name = tool.pageName.map(Self.literal) else { return }

        let script = """
            (function () {
                var e = odr.editing, on = \(keepsArmed) || e.getTool() !== \(name);
                e.setPen({ color: '\(color.hexString)', width: '2pt' });
                e.setTool(on ? \(name) : null);
                if (e.getTool() && document.activeElement) { document.activeElement.blur(); }
            })()
            """
        run(script)
    }

    // MARK: - pictures and comments

    /// Puts the pen down, and answers whether the text has a caret to put something at, or had one
    /// before the pen or a sheet over the page took it away.
    func findCaret(_ then: @escaping (Bool) -> Void) {
        ask("odr.editing.setTool(null); odr.editing.hasCaret()") { then($0 ?? false) }
    }

    /// At the last caret, or in the middle of the current slide. A refusal comes as a message.
    func insert(_ picture: InsertedPicture, size: CGSize, onSlide: Bool) {
        let slide = onSlide ? "\(Self.currentSlide)\nif (i < 0) return false; picture.page = i;\n" : ""
        call(
            "\(slide)return odr.editing.insertImage(picture);",
            [
                "picture": [
                    "data": picture.data.base64EncodedString(), "type": picture.type,
                    "width": String(format: "%.2fpt", size.width), "height": String(format: "%.2fpt", size.height),
                ]
            ])
    }

    func insertComment(_ text: String, author: String) {
        call("return odr.editing.insertComment({ text: text, author: author });", ["text": text, "author": author])
    }
}
