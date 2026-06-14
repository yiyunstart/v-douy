import Foundation

/// 持久化各内容来源的启用状态；未记录的来源默认启用。
final class SourceEnablementStore {
    private let photoLibraryKey = "source_enablement_photo_library"
    private let foldersKey = "source_enablement_folders"

    func isPhotoLibraryEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: photoLibraryKey) != nil else { return true }
        return UserDefaults.standard.bool(forKey: photoLibraryKey)
    }

    func setPhotoLibraryEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: photoLibraryKey)
    }

    func isFolderEnabled(_ url: URL) -> Bool {
        let folders = loadFolders()
        return folders[folderKey(for: url)] ?? true
    }

    func setFolderEnabled(_ url: URL, enabled: Bool) {
        var folders = loadFolders()
        folders[folderKey(for: url)] = enabled
        saveFolders(folders)
    }

    func removeFolder(_ url: URL) {
        var folders = loadFolders()
        folders.removeValue(forKey: folderKey(for: url))
        saveFolders(folders)
    }

    func pruneFolders(validURLs: [URL]) {
        let validKeys = Set(validURLs.map { folderKey(for: $0) })
        var folders = loadFolders()
        folders = folders.filter { validKeys.contains($0.key) }
        saveFolders(folders)
    }

    private func folderKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    private func loadFolders() -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: foldersKey) as? [String: Bool] ?? [:]
    }

    private func saveFolders(_ folders: [String: Bool]) {
        UserDefaults.standard.set(folders, forKey: foldersKey)
    }
}
