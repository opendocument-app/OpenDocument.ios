import UIKit

/// The search bar, and the place of the selected hit among all of them. The page finds and marks the
/// hits: see the README on why not the web view.
final class DocumentSearch: NSObject, UISearchBarDelegate {

    /// Below the bar, because the search field does not show a right view.
    let countLabel = UILabel()
    private let countPill = UIView()

    private let bar: UISearchBar
    private let page: DocumentPage
    private lazy var height = bar.heightAnchor.constraint(equalToConstant: 0)

    /// The count stands at the trailing edge of `area`.
    init(bar: UISearchBar, page: DocumentPage, in view: UIView, beside area: UILayoutGuide) {
        self.bar = bar
        self.page = page
        super.init()

        bar.delegate = self
        bar.showsCancelButton = true
        height.isActive = true
        setUpCount(in: view, beside: area)
        close()
    }

    var isOpen: Bool { !bar.isHidden }

    func open() {
        bar.isHidden = false
        height.constant = 56
        bar.becomeFirstResponder()
    }

    func close() {
        bar.text = ""
        bar.isHidden = true
        height.constant = 0
        show(.init())
        bar.resignFirstResponder()
    }

    /// Searches as if `text` was typed, without the keyboard, and calls `then` once the hits show.
    func search(_ text: String, then: @escaping () -> Void) {
        open()
        bar.text = text
        bar.resignFirstResponder()
        page.search(text, then: then)
    }

    /// Hits that are still being counted show as a "+".
    func show(_ result: PageMessage.SearchResult) {
        if !isOpen || bar.text?.isEmpty ?? true {
            countLabel.text = nil
        } else {
            let total = "\(result.count)\(result.isComplete ? "" : "+")"
            countLabel.text = result.current.map { "\($0 + 1)/\(total)" } ?? total
        }
        countPill.isHidden = countLabel.text == nil
    }

    private func setUpCount(in view: UIView, beside area: UILayoutGuide) {
        countLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.smallSystemFontSize, weight: .medium)
        countLabel.textColor = .secondaryLabel
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        countPill.backgroundColor = .secondarySystemBackground
        countPill.layer.cornerRadius = 12
        countPill.isUserInteractionEnabled = false
        countPill.translatesAutoresizingMaskIntoConstraints = false
        countPill.addSubview(countLabel)
        view.addSubview(countPill)

        let atThePage = countPill.trailingAnchor.constraint(equalTo: area.trailingAnchor, constant: -16)
        atThePage.priority = .defaultHigh
        NSLayoutConstraint.activate([
            countLabel.leadingAnchor.constraint(equalTo: countPill.leadingAnchor, constant: 10),
            countLabel.trailingAnchor.constraint(equalTo: countPill.trailingAnchor, constant: -10),
            countLabel.topAnchor.constraint(equalTo: countPill.topAnchor, constant: 4),
            countLabel.bottomAnchor.constraint(equalTo: countPill.bottomAnchor, constant: -4),
            countPill.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            countPill.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            atThePage,
        ])
    }

    // MARK: - UISearchBarDelegate

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        page.search("")
        close()
    }

    func searchBarResultsListButtonClicked(_ searchBar: UISearchBar) {
        page.searchNext(searchBar.text ?? "")
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        page.search(searchText)
    }
}
