import Photos
import UIKit
import UniformTypeIdentifiers

final class SourceSelectionViewController: UIViewController {
    private enum Section: Int, CaseIterable {
        case photoLibrary
        case folders
    }

    private enum PhotoRow {
        static let tag = -1
    }

    private let catalog: ContentCatalog
    private let photoRepository = PhotoLibraryRepository()

    private lazy var tableView: UITableView = {
        let table = UITableView(frame: .zero, style: .insetGrouped)
        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        table.translatesAutoresizingMaskIntoConstraints = false
        return table
    }()

    private var folderURLs: [URL] = []

    init(catalog: ContentCatalog) {
        self.catalog = catalog
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let navigationBar = navigationController?.navigationBar {
            AppAppearance.applySettingsNavigationStyle(to: navigationItem, in: navigationBar)
        }
        reloadFolderList()
        tableView.reloadData()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "内容来源"
        view.backgroundColor = .systemGroupedBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "刷新",
            style: .plain,
            target: self,
            action: #selector(reloadCatalog)
        )

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        reloadFolderList()
    }

    private var isPhotoAuthorized: Bool {
        switch photoRepository.authorizationStatus() {
        case .authorized, .limited:
            return true
        case .denied, .restricted, .notDetermined:
            return false
        @unknown default:
            return false
        }
    }

    private func reloadFolderList() {
        folderURLs = catalog.folderBookmarks
    }

    @objc private func reloadCatalog() {
        applySourceChanges(showSuccessMessage: true)
    }

    private func applySourceChanges(showSuccessMessage: Bool) {
        Task {
            do {
                try await catalog.reload()
                await MainActor.run {
                    if showSuccessMessage {
                        self.showMessage("内容已刷新")
                    }
                }
            } catch {
                await MainActor.run {
                    self.showMessage(error.localizedDescription)
                }
            }
        }
    }

    private func requestPhotoAccess() {
        Task {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            await MainActor.run {
                self.tableView.reloadData()
                if self.isPhotoAuthorized {
                    self.applySourceChanges(showSuccessMessage: false)
                }
            }
        }
    }

    private func pickFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    private func makeSwitch(isOn: Bool, tag: Int, enabled: Bool = true) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.isEnabled = enabled
        toggle.tag = tag
        toggle.addTarget(self, action: #selector(sourceSwitchChanged(_:)), for: .valueChanged)
        return toggle
    }

    @objc private func sourceSwitchChanged(_ sender: UISwitch) {
        if sender.tag == PhotoRow.tag {
            catalog.setPhotoLibrarySourceEnabled(sender.isOn)
        } else if folderURLs.indices.contains(sender.tag) {
            catalog.setFolderSourceEnabled(folderURLs[sender.tag], enabled: sender.isOn)
        } else {
            return
        }
        applySourceChanges(showSuccessMessage: false)
    }

    private func showMessage(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            alert.dismiss(animated: true)
        }
    }

    private func photoStatusText() -> String {
        switch photoRepository.authorizationStatus() {
        case .authorized:
            return "已授权，关闭开关后将不播放相册视频"
        case .limited:
            return "已授权部分照片，关闭开关后将不播放相册视频"
        case .denied, .restricted:
            return "未授权，点击此行前往系统设置"
        case .notDetermined:
            return "点击此行请求相册权限"
        @unknown default:
            return ""
        }
    }
}

extension SourceSelectionViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let section = Section(rawValue: section) else { return 0 }
        switch section {
        case .photoLibrary:
            return 1
        case .folders:
            return folderURLs.count + 1
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let section = Section(rawValue: section) else { return nil }
        switch section {
        case .photoLibrary:
            return "相册"
        case .folders:
            return "文件夹"
        }
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let section = Section(rawValue: section) else { return nil }
        switch section {
        case .photoLibrary:
            return "仅播放已开启的来源。新授权的来源默认开启。"
        case .folders:
            return folderURLs.isEmpty ? "从文件 App 添加本地文件夹后，可单独开关是否参与播放。" : nil
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        cell.selectionStyle = .default
        cell.accessoryView = nil
        cell.accessoryType = .none

        guard let section = Section(rawValue: indexPath.section) else { return cell }

        switch section {
        case .photoLibrary:
            config.text = "相册视频"
            config.secondaryText = photoStatusText()
            cell.selectionStyle = isPhotoAuthorized ? .none : .default
            if isPhotoAuthorized {
                cell.accessoryView = makeSwitch(
                    isOn: catalog.isPhotoLibrarySourceEnabled,
                    tag: PhotoRow.tag
                )
            } else {
                cell.accessoryType = .disclosureIndicator
            }
        case .folders:
            if indexPath.row == folderURLs.count {
                config.text = "添加文件夹"
                config.secondaryText = "从文件 App 选择本地目录"
                cell.accessoryType = .disclosureIndicator
            } else {
                let url = folderURLs[indexPath.row]
                config.text = url.lastPathComponent
                config.secondaryText = url.path
                cell.selectionStyle = .none
                cell.accessoryView = makeSwitch(
                    isOn: catalog.isFolderSourceEnabled(url),
                    tag: indexPath.row
                )
            }
        }

        cell.contentConfiguration = config
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let section = Section(rawValue: indexPath.section) else { return }

        switch section {
        case .photoLibrary:
            guard !isPhotoAuthorized else { return }
            switch photoRepository.authorizationStatus() {
            case .denied, .restricted:
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            case .notDetermined:
                requestPhotoAccess()
            default:
                break
            }
        case .folders:
            if indexPath.row == folderURLs.count {
                pickFolder()
            }
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard Section(rawValue: indexPath.section) == .folders,
              indexPath.row < folderURLs.count else { return nil }
        let url = folderURLs[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: "移除") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            self.catalog.removeFolder(at: url)
            self.reloadFolderList()
            tableView.reloadData()
            self.applySourceChanges(showSuccessMessage: false)
            completion(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }
}

extension SourceSelectionViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }

        guard url.startAccessingSecurityScopedResource() else {
            showMessage(ContentCatalogError.folderAccessFailed.localizedDescription)
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }

        do {
            try catalog.addFolderBookmark(from: url)
            reloadFolderList()
            tableView.reloadData()
            applySourceChanges(showSuccessMessage: false)
        } catch {
            showMessage(error.localizedDescription)
        }
    }
}
