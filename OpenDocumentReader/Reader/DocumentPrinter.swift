import UIKit

/// Prints a document with the system's dialog, on paper that fits its pages.
final class DocumentPrinter {

    /// Held here: the print controller holds its delegate weakly.
    private var paperChooser: PaperChooser?

    /// Prints the file itself, or else what `webview` shows.
    func print(_ document: Document?, from webview: UIView, asFile: Bool) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "OpenDocument Reader - Document"

        // the controller is shared, so each job states all of them
        controller.printingItem = asFile ? document?.fileURL : nil
        controller.printFormatter = asFile ? nil : webview.viewPrintFormatter()
        paperChooser = document?.pageSize.map { PaperChooser(pageSize: $0) }
        if let paperChooser {
            info.orientation = paperChooser.orientation
        }
        controller.delegate = paperChooser
        controller.printInfo = info

        controller.present(animated: true)
    }
}

/// Picks the printer's paper for one page size. UIKit takes the size portrait
/// and turns the sheet by `UIPrintInfo.orientation`.
final class PaperChooser: NSObject, UIPrintInteractionControllerDelegate {
    private let pageSize: CGSize

    init(pageSize: CGSize) {
        self.pageSize = pageSize
    }

    var orientation: UIPrintInfo.Orientation {
        pageSize.width > pageSize.height ? .landscape : .portrait
    }

    func printInteractionController(
        _ printInteractionController: UIPrintInteractionController,
        choosePaper paperList: [UIPrintPaper]
    ) -> UIPrintPaper {
        let portrait = CGSize(
            width: min(pageSize.width, pageSize.height),
            height: max(pageSize.width, pageSize.height))
        return UIPrintPaper.bestPaper(forPageSize: portrait, withPapersFrom: paperList)
    }
}
