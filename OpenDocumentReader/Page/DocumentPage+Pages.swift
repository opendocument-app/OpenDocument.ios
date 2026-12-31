import Foundation

/// The pages of a pdf, the slides of a presentation and the sheets of a workbook.
extension DocumentPage {

    // MARK: - the slide being edited

    /// The part of the window that shows, from `top` on and `height` high: less than all of it when
    /// zoomed in or under the keyboard. While the page scrolls WebKit can answer with an old offset,
    /// which may even lie outside the window.
    private static let visiblePart = """
        var v = window.visualViewport;
        var height = v ? v.height : innerHeight;
        var top = v ? Math.min(Math.max(v.offsetTop, 0), Math.max(document.documentElement.clientHeight - height, 0)) : 0;
        """

    /// The slide a slide tool acts on, as its index `i` among `all`: the one holding the selection
    /// while it is on screen, else the one across the middle of the screen. The page's own default is
    /// the one at the top, which would delete a slide that is all but scrolled away.
    static let currentSlide = """
        var all = Array.prototype.slice.call(document.querySelectorAll('.odr-pages > [data-odr-page]'));
        \(visiblePart)
        function shown(e) { var r = e.getBoundingClientRect(); return r.bottom > top && r.top < top + height; }
        var s = getSelection(), p = null;
        if (s && s.rangeCount) {
            var n = s.getRangeAt(0).startContainer;
            var e = n.nodeType === 1 ? n : n.parentElement;
            p = e && e.closest('[data-odr-page]');
        }
        if (!p || all.indexOf(p) < 0 || !shown(p)) {
            var middle = top + height / 2;
            p = all.filter(function (e) {
                var r = e.getBoundingClientRect();
                return r.top <= middle && r.bottom >= middle;
            })[0] || all.filter(shown)[0] || null;
        }
        var i = all.indexOf(p);
        """

    /// Changes the current slide; nothing without one.
    func changeSlide(_ edit: EditToolBar.SlideEdit, layout: Int = 0) {
        let change: String
        switch edit {
        case .add: change = "odr.editing.insertSlide({ layout: \(layout), index: i + 1 });"
        case .delete: change = "odr.editing.removeSlide({ page: i });"
        case .earlier: change = "if (i > 0) { odr.editing.moveSlide({ page: i, by: -1 }); }"
        case .later: change = "if (i < all.length - 1) { odr.editing.moveSlide({ page: i, by: 1 }); }"
        case .textBox: change = "odr.editing.insertTextBox({ page: i });"
        }
        run("(function () { \(Self.currentSlide) if (i >= 0) { \(change) } })()")
    }

    /// The names of the layouts a new slide can have.
    func readSlideLayouts(_ then: @escaping ([String]) -> Void) {
        ask("odr.editing.slideLayouts ? odr.editing.slideLayouts() : []", for: [Any].self) { names in
            then((names ?? []).map { "\($0)" })
        }
    }

    // MARK: - any of them

    /// One change of the pages, slides or sheets, by their index. It is one step of undo.
    enum PagesChange {
        case addPage(at: Int)
        case removePage(Int)
        case movePage(from: Int, to: Int)
        case turnPage(Int)
        case addSlide(at: Int, layout: Int)
        case removeSlide(Int)
        case moveSlide(from: Int, to: Int)
        case addSheet(at: Int)
        case removeSheet(Int)
        case moveSheet(from: Int, to: Int)

        fileprivate var script: String {
            switch self {
            case .addPage(let index): return "odr.annotation.insertPage(\(index))"
            case .removePage(let index): return "odr.annotation.removePage(\(index))"
            case .movePage(let from, let to): return "odr.annotation.movePage(\(from), \(to))"
            case .turnPage(let index): return "odr.annotation.rotatePage(\(index))"
            case .addSlide(let index, let layout):
                return "odr.editing.insertSlide({ layout: \(layout), index: \(index) })"
            case .removeSlide(let index): return "odr.editing.removeSlide({ page: \(index) })"
            case .moveSlide(let from, let to): return "odr.editing.moveSlide({ page: \(from), index: \(to) })"
            case .addSheet(let index): return "odr.editing.insertSheet({ index: \(index) })"
            case .removeSheet(let index): return "odr.editing.removeSheet({ sheet: \(index) })"
            case .moveSheet(let from, let to): return "odr.editing.moveSheet({ sheet: \(from), index: \(to) })"
            }
        }
    }

    /// Runs `change`, and then shows `page`.
    func change(_ change: PagesChange, showing page: Int? = nil) {
        run("\(change.script)")
        if let page { show(page: page) }
    }

    // MARK: - as the overview lists them

    struct Pages {
        /// The page or slide the overview starts at.
        var current: Int?
        var count = 0
        /// Empty where nobody can change the pages.
        var listed: [Listed] = []

        struct Listed {
            /// What stays the page's own when it moves; nil for one added here.
            var key: String?
            /// The degrees it was turned by, clockwise.
            var turn = 0
        }
    }

    func readPages(_ then: @escaping (Pages) -> Void) {
        // the page's own answer is the one at the top, even a last strip of it; once less than half
        // of that shows, it is the page that shows the most
        let current = """
            var all = document.getElementsByClassName('odr-page'), i = odr.getPage();
            \(Self.visiblePart)
            function shown(e) {
                var r = e.getBoundingClientRect();
                return Math.max(0, Math.min(r.bottom, top + height) - Math.max(r.top, top));
            }
            if (i !== null && all[i]
                && shown(all[i]) < Math.min(all[i].getBoundingClientRect().height, height) / 2) {
                for (var n = 0; n < all.length; ++n) {
                    if (shown(all[n]) > shown(all[i])) { i = n; }
                }
            }
            """
        readPages(listed: "odr.annotation ? odr.annotation.getPages() : []", current: current, then: then)
    }

    func readSlides(_ then: @escaping (Pages) -> Void) {
        readPages(
            listed: Self.slideNames, current: "\(Self.currentSlide) if (i < 0) { i = odr.getPage(); }", then: then)
    }

    private func readPages(listed: String, current: String, then: @escaping (Pages) -> Void) {
        let script = """
            (function () {
                var pages = \(listed);
                \(current)
                return [i, odr.getPageCount(), pages];
            })()
            """
        ask(script, for: [Any].self) { answer in
            guard let answer, answer.count == 3 else { return }

            then(
                Pages(
                    current: answer[0] as? Int, count: answer[1] as? Int ?? 0,
                    listed: (answer[2] as? [Any] ?? []).map { page in
                        guard let page = page as? [String: Any] else { return .init(key: page as? String) }

                        return .init(
                            key: (page["page"] as? Int).map(String.init), turn: page["rotate"] as? Int ?? 0)
                    }))
        }
    }

    /// The name of each slide in the page, which a move keeps.
    private static let slideNames = """
        Array.prototype.map.call(document.querySelectorAll('.odr-pages > [data-odr-page]'), function (e) {
            return e.getAttribute('data-odr-page');
        })
        """

    /// The edits so far, with the names of the slides they leave.
    func readEditedSlides(_ then: @escaping (_ operations: String, _ names: [String]) -> Void) {
        ask("[odr.editing.getOperations(), \(Self.slideNames)]", for: [Any].self) { answer in
            guard let answer, answer.count == 2, let operations = answer[0] as? String,
                let names = answer[1] as? [String]
            else { return }

            then(operations, names)
        }
    }
}
