import UIKit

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
