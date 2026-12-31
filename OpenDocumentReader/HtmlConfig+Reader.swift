import Foundation
import OdrCore
import OdrCoreObjC

/// How the reader has odrcore render a file.
extension HtmlConfig {

    /// The largest sheet region translated, as on OpenDocument.droid.
    private static let largestSheet = TableDimensions(rows: 100_000, columns: 500)

    /// Bounds the rows by the sheet's width: the wider, the fewer it keeps.
    private static let mostSheetCells: UInt64 = 500_000

    /// The most cells a workbook has to be one page, which holds every sheet in full. A larger one
    /// gets a page per sheet, without the sheet tools.
    private static let mostSharedCells: UInt64 = 200_000

    /// Whether a workbook is small enough to be one page.
    static func fitsOnePage(_ document: OdrCoreObjC.Document) -> Bool {
        guard let root = try? document.rootElement() else { return false }

        var cells: UInt64 = 0
        for case let sheet as Sheet in root.children {
            let size = sheet.contentDimensions()
            cells += UInt64(size.rows) * UInt64(size.columns)
            if cells > mostSharedCells { return false }
        }

        return true
    }

    convenience init(forReaderWith scope: HtmlEditingScope) {
        self.init()

        // Keep rendering settings consistent with OpenDocument.droid.
        // how far an edit may reach: inside one paragraph, or across the
        // document with formatting
        editingScope = scope
        editingFramePrompt = NSLocalizedString("edit_frame_prompt", comment: "")
        // resource paths are resolved relative to an output directory, and in
        // server mode there is none — odrcore rejects the combination
        relativeResourcePaths = false
        textScale = ReadingSettings.textScale
        // follows the phone, unless documents are kept light; a pdf stays light
        colorScheme = ReadingSettings.keepsDocumentsLight ? .light : .system
        // served with the pages rather than inlined as base64
        embedImages = false
        // odrcore's own css and js go into the page: there is no output
        // directory to put them beside
        embedShippedResources = true
        // the page measures the view and fits itself to it: a web view does not
        // fit a page to the screen the way a browser does
        viewportMode = .fitWidthByView
        // stated rather than inherited: a sheet past the limit is cut off silently
        spreadsheetLimit = Self.largestSheet
        spreadsheetCellLimit = Self.mostSheetCells
        spreadsheetLimitByContent = true
        // the page sends every `odr.on*` callback here as one JSON string, so
        // the app needs no script of its own in the page
        hostMessageHandler = "webkit.messageHandlers.\(CoreWrapper.pageMessageName).postMessage"
        // a tap opens the cell editor: the page would ask the pointer, and a
        // web view answers it as a mouse
        sheetEditOnClick = true
        // an armed marker marks each selection as it is made: a tap elsewhere
        // would lose it
        pdfAnnotationMarkOnSelection = true
        // lay out and load only what is near the viewport; core keeps an
        // editable text file or sheet whole
        lazyLayout = true
        lazyLoading = true
    }

    /// One page at a time fills the view, without the column's gaps, margins and shadows. A text
    /// document shows as pages for it, and otherwise unless the reader turned the borders off.
    func layOutPages(onePageAtATime: Bool) {
        pageLayout = onePageAtATime ? .single : .continuous
        pageBorders = !onePageAtATime
        textDocumentMargin = onePageAtATime || ReadingSettings.pageBorders
        textDocumentPagination = onePageAtATime || ReadingSettings.pageBorders
        textDocumentPageBorders = !onePageAtATime
    }
}
