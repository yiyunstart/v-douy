import Foundation
import os

/// 人员库文件布局：`Application Support/PersonLibrary/`（用户数据，非 Caches）。
enum PersonLibraryStorage {
    private static let legacyDatabaseName = "person-library.sqlite"
    private static let legacyPortraitFolderName = "person-portraits"
    private static let databaseName = "person-library.sqlite"
    private static let portraitFolderName = "portraits"

    static var libraryDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("PersonLibrary", isDirectory: true)
    }

    static var databaseURL: URL {
        libraryDirectory.appendingPathComponent(databaseName, isDirectory: false)
    }

    static var portraitRootURL: URL {
        libraryDirectory.appendingPathComponent(portraitFolderName, isDirectory: true)
    }

    static var alignedChipRootURL: URL {
        libraryDirectory.appendingPathComponent("aligned-chips", isDirectory: true)
    }

    static var portraitCacheRootURL: URL {
        libraryDirectory.appendingPathComponent("portrait-cache", isDirectory: true)
    }

    static var embeddingIndexDirectoryURL: URL {
        libraryDirectory.appendingPathComponent("embedding_index", isDirectory: true)
    }

    static var embeddingIndexURL: URL {
        embeddingIndexDirectoryURL.appendingPathComponent("hnsw_cosine_512.bin", isDirectory: false)
    }

    static var legacyDatabaseURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent(legacyDatabaseName, isDirectory: false)
    }

    static var legacyPortraitRootURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent(legacyPortraitFolderName, isDirectory: true)
    }

    /// 启动时把旧 Caches 目录下的库与头像迁到 Application Support。
    static func migrateLegacyStorageIfNeeded() {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)

            if !fileManager.fileExists(atPath: databaseURL.path),
               fileManager.fileExists(atPath: legacyDatabaseURL.path) {
                try fileManager.moveItem(at: legacyDatabaseURL, to: databaseURL)
                try moveSQLiteSidecars(from: legacyDatabaseURL, to: databaseURL, fileManager: fileManager)
            }

            if fileManager.fileExists(atPath: legacyPortraitRootURL.path) {
                if !fileManager.fileExists(atPath: portraitRootURL.path) {
                    try fileManager.moveItem(at: legacyPortraitRootURL, to: portraitRootURL)
                } else {
                    try mergePortraitDirectory(from: legacyPortraitRootURL, into: portraitRootURL, fileManager: fileManager)
                    try? fileManager.removeItem(at: legacyPortraitRootURL)
                }
            }
        } catch {
            PersonLibraryStorageLog.logger.error(
                "Person library storage migration failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static func moveSQLiteSidecars(from sourceDB: URL, to targetDB: URL, fileManager: FileManager) throws {
        for suffix in ["-wal", "-shm"] {
            let source = URL(fileURLWithPath: sourceDB.path + suffix)
            let target = URL(fileURLWithPath: targetDB.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            if fileManager.fileExists(atPath: target.path) {
                try? fileManager.removeItem(at: target)
            }
            try fileManager.moveItem(at: source, to: target)
        }
    }

    private static func mergePortraitDirectory(from source: URL, into destination: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let entries = try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        for entry in entries {
            let target = destination.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
            if fileManager.fileExists(atPath: target.path) {
                let nested = try fileManager.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                for file in nested {
                    let fileTarget = target.appendingPathComponent(file.lastPathComponent)
                    if !fileManager.fileExists(atPath: fileTarget.path) {
                        try fileManager.moveItem(at: file, to: fileTarget)
                    }
                }
            } else {
                try fileManager.moveItem(at: entry, to: target)
            }
        }
    }
}

private enum PersonLibraryStorageLog {
    static let logger = Logger(subsystem: "com.qitengfei.LocalDouyin", category: "PersonLibraryStorage")
}
