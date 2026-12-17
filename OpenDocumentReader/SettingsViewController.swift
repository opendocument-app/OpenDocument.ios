import UIKit

/// Settings, a sheet from the browser's gear: Documents, then Privacy in the app with ads, then
/// About. The same groups in the same order as on Android.
final class SettingsViewController: UITableViewController {

    private enum Row {
        case pageBorders, textSize, signature
        case adPrivacy, tracking
        case whatsNew, support, restore, help, contact, version
    }

    private struct Section {
        let title: String
        let rows: [Row]
    }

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

    /// The sizes and the signature may have changed on their own screens.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        tableView.reloadData()
    }

    @objc private func reload() {
        var about: [Row] = [.whatsNew]
        if Pass.shared.offersSupport {
            about += [.support, .restore]
        }
        about += [.help, .contact, .version]

        sections = [
            Section(
                title: NSLocalizedString("settings_documents", comment: ""),
                rows: [.pageBorders, .textSize, .signature])
        ]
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
        case .textSize:
            cell.textLabel?.text = NSLocalizedString("settings_text_size", comment: "")
            cell.detailTextLabel?.text = ReadingSettings.percent(ReadingSettings.textScale)
            accessory = .disclosureIndicator
        case .signature:
            cell.textLabel?.text = NSLocalizedString("mark_sign", comment: "")
            cell.detailTextLabel?.text =
                Signature.load() == nil ? NSLocalizedString("sign_none_kept", comment: "") : nil
            accessory = .disclosureIndicator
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
            cell.detailTextLabel?.text = Constants.supportEmail
        case .version:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            cell.textLabel?.text = String(format: NSLocalizedString("settings_version", comment: ""), version)
            cell.selectionStyle = .none
        }

        if row != .pageBorders, row != .version {
            let opensScreen: Set<Row> = [.whatsNew, .textSize, .signature]
            cell.textLabel?.textColor = opensScreen.contains(row) ? .label : tableView.tintColor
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
        case .textSize:
            navigationController?.pushViewController(TextSizeViewController(), animated: true)
        case .signature:
            navigationController?.pushViewController(SignatureSettingsViewController(), animated: true)
        case .whatsNew:
            navigationController?.pushViewController(WhatsNewViewController(onRequest: true), animated: true)
        case .support:
            AnalyticsManager.shared.report("settings_support")
            dismiss(animated: true) { [onSupport] in onSupport?() }
        case .restore:
            restore()
        case .help:
            AnalyticsManager.shared.report("menu_help")
            open("https://opendocument.app")
        case .contact:
            open("mailto:\(Constants.supportEmail)")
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

/// The ten sizes text documents open at, the one in use checked.
final class TextSizeViewController: UITableViewController {

    init() {
        super.init(style: .insetGrouped)

        title = NSLocalizedString("settings_text_size", comment: "")
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        ReadingSettings.textScales.count
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        NSLocalizedString("settings_text_size_footer", comment: "")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let scale = ReadingSettings.textScales[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = ReadingSettings.percent(scale)
        cell.accessoryType = scale == ReadingSettings.textScale ? .checkmark : .none

        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        AnalyticsManager.shared.report("settings_text_size")
        ReadingSettings.textScale = ReadingSettings.textScales[indexPath.row]
        tableView.reloadData()
    }
}

/// The kept signature: the drawing, where it is kept, a new one, and deleting it, without a PDF.
final class SignatureSettingsViewController: UITableViewController {

    private enum Row: Equatable {
        case drawing, none
        case keeping(Signature.Keeping)
        case draw, delete
    }

    private var sections: [[Row]] = []

    init() {
        super.init(style: .insetGrouped)

        title = NSLocalizedString("mark_sign", comment: "")
    }

    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        reload()
    }

    private func reload() {
        let kept = Signature.load()
        var actions: [Row] = []
        // a signature for one document only is drawn in that document
        if Signature.keeping != .documentOnly {
            actions.append(.draw)
        }
        if kept != nil {
            actions.append(.delete)
        }
        sections = [[kept == nil ? .none : .drawing], Signature.Keeping.allCases.map(Row.keeping), actions]
            .filter { !$0.isEmpty }
        tableView.reloadData()
    }

    /// For the tests: the rows' titles, by section.
    var rowTitles: [[String]] {
        sections.indices.map { section in
            sections[section].indices.map {
                tableView(tableView, cellForRowAt: IndexPath(row: $0, section: section)).textLabel?.text ?? ""
            }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)

        switch sections[indexPath.section][indexPath.row] {
        case .drawing:
            let drawing = SignatureView()
            drawing.strokes = Signature.load() ?? []
            drawing.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(drawing)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                drawing.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                drawing.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                drawing.topAnchor.constraint(equalTo: margins.topAnchor),
                drawing.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
                drawing.heightAnchor.constraint(equalToConstant: 120),
            ])
            cell.selectionStyle = .none
        case .none:
            cell.textLabel?.text = NSLocalizedString("sign_none_kept", comment: "")
            cell.textLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .none
        case .keeping(let keeping):
            cell.textLabel?.text = keeping.label
            cell.textLabel?.numberOfLines = 0
            cell.accessoryType = keeping == Signature.keeping ? .checkmark : .none
        case .draw:
            cell.textLabel?.text = NSLocalizedString("sign_new", comment: "")
            cell.textLabel?.textColor = tableView.tintColor
            cell.accessibilityTraits.insert(.button)
        case .delete:
            cell.textLabel?.text = NSLocalizedString("sign_delete", comment: "")
            cell.textLabel?.textColor = .systemRed
            cell.accessibilityTraits.insert(.button)
        }

        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch sections[indexPath.section][indexPath.row] {
        case .drawing, .none:
            break
        case .keeping(let keeping):
            choose(keeping)
        case .draw:
            draw()
        case .delete:
            askToDelete()
        }
    }

    func choose(_ keeping: Signature.Keeping) {
        do {
            try Signature.keep(as: keeping)
        } catch {
            CrashManager.shared.log(error)
        }
        reload()
    }

    private func draw() {
        let pad = SignatureViewController(
            onKeepingChange: { [weak self] in self?.choose(Signature.keeping) },
            onDone: { [weak self] strokes in
                do {
                    try Signature.save(strokes)
                } catch {
                    CrashManager.shared.log(error)
                }
                self?.dismiss(animated: true)
                self?.reload()
            })
        present(UINavigationController(rootViewController: pad), animated: true)
    }

    private func askToDelete() {
        let alert = UIAlertController(
            title: NSLocalizedString("sign_delete_question", comment: ""), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("cancel", comment: ""), style: .cancel))
        alert.addAction(
            UIAlertAction(title: NSLocalizedString("sign_delete_confirm", comment: ""), style: .destructive) {
                [weak self] _ in self?.delete()
            })
        present(alert, animated: true)
    }

    func delete() {
        do {
            try Signature.remove()
        } catch {
            CrashManager.shared.log(error)
        }
        reload()
    }
}
