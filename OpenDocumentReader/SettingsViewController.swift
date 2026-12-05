import UIKit

/// Settings, a sheet from the browser's gear: Documents, then Privacy in the app with ads, then
/// About. The same groups in the same order as on Android.
final class SettingsViewController: UITableViewController {

    private enum Row {
        case pageBorders
        case adPrivacy, tracking
        case whatsNew, support, restore, help, contact, version
    }

    private struct Section {
        let title: String
        let rows: [Row]
    }

    private static let contactAddress = "support@opendocument.app"

    /// What the browser does for the rows that are its own: the consent form, the tracking hint,
    /// and the pass, each from the screen given.
    var onAdPrivacy: ((UIViewController) -> Void)?
    var onTracking: ((UIViewController) -> Void)?
    var onSupport: (() -> Void)?

    private var sections: [Section] = []

    init() {
        super.init(style: .insetGrouped)

        title = NSLocalizedString("landing_section_settings", comment: "")
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    /// In a navigation controller, which What's new is pushed onto.
    func embedded() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.navigationBar.prefersLargeTitles = false

        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })

        NotificationCenter.default.addObserver(
            self, selector: #selector(reload), name: Trial.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Pass.didUnlock, object: nil)

        reload()
    }

    @objc private func reload() {
        var about: [Row] = [.whatsNew]
        if Pass.shared.offersSupport {
            about += [.support, .restore]
        }
        about += [.help, .contact, .version]

        sections = [Section(title: NSLocalizedString("settings_documents", comment: ""), rows: [.pageBorders])]
        if Features.withAds {
            sections.append(
                Section(title: NSLocalizedString("settings_privacy", comment: ""), rows: [.adPrivacy, .tracking]))
        }
        sections.append(Section(title: NSLocalizedString("settings_about", comment: ""), rows: about))

        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: row == .pageBorders ? .subtitle : .value1, reuseIdentifier: nil)
        var accessory: UITableViewCell.AccessoryType = .none

        switch row {
        case .pageBorders:
            cell.textLabel?.text = NSLocalizedString("landing_pagination_title", comment: "")
            cell.detailTextLabel?.text = NSLocalizedString("landing_pagination_body", comment: "")
            cell.detailTextLabel?.numberOfLines = 0
            let toggle = UISwitch()
            toggle.isOn = ReadingSettings.pageBorders
            toggle.addAction(
                UIAction { action in ReadingSettings.pageBorders = (action.sender as? UISwitch)?.isOn ?? true },
                for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .adPrivacy:
            cell.textLabel?.text = NSLocalizedString("menu_privacy_options", comment: "")
        case .tracking:
            cell.textLabel?.text = NSLocalizedString("privacy_tracking", comment: "")
        case .whatsNew:
            cell.textLabel?.text = NSLocalizedString("whats_new", comment: "")
            accessory = .disclosureIndicator
        case .support:
            // the trial's count shows here, because the browser's bar cannot show it
            cell.textLabel?.text =
                Trial.shared.daysLeft.map(Trial.counter(days:)) ?? NSLocalizedString("menu_support", comment: "")
        case .restore:
            cell.textLabel?.text = NSLocalizedString("pass_restore", comment: "")
        case .help:
            cell.textLabel?.text = NSLocalizedString("settings_help", comment: "")
        case .contact:
            cell.textLabel?.text = NSLocalizedString("action_contact", comment: "")
            cell.detailTextLabel?.text = Self.contactAddress
        case .version:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            cell.textLabel?.text = String(format: NSLocalizedString("settings_version", comment: ""), version)
            cell.selectionStyle = .none
        }

        if row != .pageBorders, row != .version {
            cell.textLabel?.textColor = row == .whatsNew ? .label : tableView.tintColor
            cell.accessibilityTraits.insert(.button)
        }
        cell.accessoryType = accessory

        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch sections[indexPath.section].rows[indexPath.row] {
        case .pageBorders, .version:
            break
        case .adPrivacy:
            onAdPrivacy?(self)
        case .tracking:
            onTracking?(self)
        case .whatsNew:
            navigationController?.pushViewController(WhatsNewViewController(fromSettings: true), animated: true)
        case .support:
            AnalyticsManager.shared.report("settings_support")
            dismiss(animated: true) { [onSupport] in onSupport?() }
        case .restore:
            restore()
        case .help:
            AnalyticsManager.shared.report("menu_help")
            open("https://opendocument.app")
        case .contact:
            open("mailto:\(Self.contactAddress)")
        }
    }

    /// The pass bought on another device or before a reinstall. Restored, the browser closes
    /// Settings and says so.
    private func restore() {
        AnalyticsManager.shared.report("pass_restore_tapped")

        Task { [weak self] in
            let restored = await Pass.shared.restore()
            guard let self else { return }

            if !restored {
                let alert = UIAlertController(
                    title: nil, message: NSLocalizedString("pass_nothing_to_restore", comment: ""),
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("ok", comment: ""), style: .default))
                self.present(alert, animated: true)
            }
        }
    }

    private func open(_ address: String) {
        guard let url = URL(string: address) else { return }

        UIApplication.shared.open(url)
    }

    /// For the tests: the rows' titles, by section.
    var rowTitles: [[String]] {
        sections.indices.map { section in
            sections[section].rows.indices.map {
                tableView(tableView, cellForRowAt: IndexPath(row: $0, section: section)).textLabel?.text ?? ""
            }
        }
    }
}
