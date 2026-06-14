import Foundation

/// 统一管理 Security-Scoped Bookmark 的访问生命周期。
final class BookmarkAccessManager {
    static let shared = BookmarkAccessManager()

    private var activeScopes: [String: Int] = [:]
    private let lock = NSLock()

    private init() {}

    func beginAccess(_ url: URL) -> Bool {
        let key = scopeKey(for: url)
        lock.lock()
        defer { lock.unlock() }

        if let count = activeScopes[key], count > 0 {
            activeScopes[key] = count + 1
            return true
        }

        guard url.startAccessingSecurityScopedResource() else {
            return false
        }
        activeScopes[key] = 1
        return true
    }

    func endAccess(_ url: URL) {
        let key = scopeKey(for: url)
        lock.lock()
        defer { lock.unlock() }

        guard let count = activeScopes[key] else { return }
        if count <= 1 {
            url.stopAccessingSecurityScopedResource()
            activeScopes.removeValue(forKey: key)
        } else {
            activeScopes[key] = count - 1
        }
    }

    func withAccess<T>(_ url: URL, perform: () throws -> T) rethrows -> T {
        guard beginAccess(url) else {
            return try perform()
        }
        defer { endAccess(url) }
        return try perform()
    }

    private func scopeKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }
}
