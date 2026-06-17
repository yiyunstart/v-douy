import CoreGraphics
import Foundation
import UIKit

enum AlignedChipStore {
    static var rootURL: URL {
        PersonLibraryStorage.alignedChipRootURL
    }

    static func save(chip: CGImage, personID: UUID, recordID: UUID) throws -> String {
        let directory = rootURL.appendingPathComponent(personID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("\(recordID.uuidString).png")
        guard let data = UIImage(cgImage: chip).pngData() else {
            throw PersonLibraryStoreError.portraitSaveFailed
        }
        try data.write(to: fileURL, options: .atomic)
        return fileURL.path
    }

    static func delete(at path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }
}
