import WebKit

/// What the page tells the reader by itself. odrcore posts each as one JSON `{type, detail}` string.
enum PageMessage {
    /// The page can be asked for its place, and sent to one.
    case ready
    case editsChanged(hasEdits: Bool, History)
    /// The marks of a pdf.
    case marksChanged(count: Int, History)
    /// Another page or sheet is on screen.
    case turned(to: Int?)
    /// How many formula cells of a sheet hold an old result.
    case cellsStale(sheet: Int, count: Int)
    case searched(SearchResult)
    case readAloud(Block?)
    /// The slide on screen, nil once the show has ended.
    case presenting(slide: Int?)
    /// The marker that is armed, by the page's own name.
    case markerArmed(String?)
    /// The pen or the eraser of a document that is armed, by the page's own name.
    case penArmed(String?)
    case editRefused(reason: String, inSheet: Bool)
    case selectionChanged(PageSelection)

    struct History {
        var canUndo = false
        var canRedo = false
    }

    struct SearchResult {
        var count = 0
        /// From 0; nil where no hit is selected.
        var current: Int?
        /// Whether all of the document was searched.
        var isComplete = true
    }

    /// A block of text to speak.
    struct Block {
        let id: String
        let text: String
        let language: String?
        /// Whether it takes the place of what is spoken now.
        let interrupts: Bool
    }

    /// The name the web view's message handler is added under.
    static let handlerName = "odr"

    /// Nil for a message the reader has no use for.
    init?(_ message: WKScriptMessage) {
        guard let json = message.body as? String,
            let envelope = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let type = envelope["type"] as? String
        else { return nil }

        self.init(type: type, detail: envelope["detail"] as? [String: Any] ?? [:])
    }

    init?(type: String, detail: [String: Any]) {
        let isOn = { (key: String) in detail[key] as? Bool ?? false }
        let history = History(canUndo: isOn("canUndo"), canRedo: isOn("canRedo"))
        let reason = detail["reason"] as? String ?? ""

        switch type {
        case "ready": self = .ready
        case "editChange": self = .editsChanged(hasEdits: isOn("dirty"), history)
        case "annotationChange": self = .marksChanged(count: detail["count"] as? Int ?? 0, history)
        case "pageChange": self = .turned(to: detail["page"] as? Int)
        case "cellsStale":
            self = .cellsStale(
                sheet: detail["sheet"] as? Int ?? 0, count: (detail["cells"] as? [Any])?.count ?? 0)
        case "searchChange":
            self = .searched(
                SearchResult(
                    count: detail["count"] as? Int ?? 0,
                    current: (detail["current"] as? Int).flatMap { $0 >= 0 ? $0 : nil },
                    isComplete: detail["complete"] as? Bool ?? true))
        case "readAloud":
            guard let id = detail["id"] as? String, let text = detail["text"] as? String else {
                self = .readAloud(nil)

                return
            }
            self = .readAloud(
                Block(id: id, text: text, language: detail["lang"] as? String, interrupts: isOn("flush")))
        case "presentationChange": self = .presenting(slide: isOn("running") ? detail["slide"] as? Int ?? 0 : nil)
        case "annotationToolChange": self = .markerArmed(detail["tool"] as? String)
        case "drawingToolChange": self = .penArmed(detail["tool"] as? String)
        case "editRefused": self = .editRefused(reason: reason, inSheet: detail["sheet"] != nil)
        case "annotationRefused": self = .editRefused(reason: reason, inSheet: false)
        case "selectionChange": self = .selectionChanged(PageSelection(detail))
        default: return nil
        }
    }
}

/// The style of the selection, or of the caret. A value is nil where the runs disagree.
struct PageSelection {
    /// The styles that are on.
    var styles: Set<EditToolBar.Tool> = []
    /// As `#rrggbb`.
    var color: String?
    /// The colour behind it: a highlight, or a cell's fill.
    var paint: String?
    /// In points.
    var size: String?
    var font: String?
    var alignment: EditToolBar.Alignment?
    /// From 0; nil outside a list.
    var listLevel: Int?
    var listStyle: EditToolBar.ListStyle?
    /// Whether the item starts its numbers itself; nil where it cannot.
    var restartsNumbering: Bool?
    /// Whether it starts in a table of a text, whose rows and columns can change.
    var isInTable = false

    init(_ detail: [String: Any]) {
        for (key, tool) in [
            ("bold", EditToolBar.Tool.bold), ("italic", .italic), ("underline", .underline),
            ("strikethrough", .strikethrough),
        ] where detail[key] as? Bool == true {
            styles.insert(tool)
        }
        switch detail["position"] as? String {
        case "super": styles.insert(.raised)
        case "sub": styles.insert(.lowered)
        default: break
        }
        let list = detail["list"] as? String
        switch list {
        case "unordered": styles.insert(.bullets)
        case "ordered": styles.insert(.numbering)
        default: break
        }

        color = detail["color"] as? String
        paint = detail["highlight"] as? String ?? detail["fill"] as? String
        size = (detail["size"] as? String).map { $0.hasSuffix("pt") ? String($0.dropLast(2)) : $0 }
        font = detail["font"] as? String
        alignment = (detail["align"] as? String).flatMap(EditToolBar.Alignment.init(rawValue:))
        listLevel = list == nil ? nil : detail["level"] as? Int
        listStyle = (detail["listLabel"] as? [String: Any]).flatMap(EditToolBar.ListStyle.init)
        // a key without a number counts on; no key has no numbers to start
        restartsNumbering = detail.keys.contains("listStart") ? detail["listStart"] is Int : nil
        isInTable = detail["table"] as? Bool ?? false
    }
}

/// Passes on what the page posts. The web view's content controller holds its handlers strongly, and
/// the reader holds the web view: a weak step in between breaks the cycle.
final class PageMessageHandler: NSObject, WKScriptMessageHandler {

    private weak var receiver: WKScriptMessageHandler?

    init(_ receiver: WKScriptMessageHandler) {
        self.receiver = receiver
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        receiver?.userContentController(userContentController, didReceive: message)
    }
}
