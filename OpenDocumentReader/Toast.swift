import UIKit

extension UIViewController {

    /// Says the text under `key` for a moment.
    func showToast(_ key: String, seconds: Double) {
        showToast(message: NSLocalizedString(key, comment: ""), seconds: seconds)
    }

    func showToast(message: String, seconds: Double, color: UIColor = .gray, then: (() -> Void)? = nil) {
        let alert = UIAlertController(
            title: nil, message: message,
            preferredStyle: UIDevice.current.userInterfaceIdiom == .pad ? .alert : .actionSheet)
        alert.view.backgroundColor = color
        alert.view.layer.cornerRadius = 15
        present(alert, animated: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            // a toast that was never presented never calls a dismiss completion
            guard alert.presentingViewController != nil else {
                then?()
                return
            }
            alert.dismiss(animated: true, completion: then)
        }
    }
}
