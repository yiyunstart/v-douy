import Foundation

enum HardPairLabel: String, Codable, Sendable {
    case positive
    case negative
}

enum HardPairSource: String, Codable, Sendable {
    case userMerge
    case userSplit
    case userConfirm
    case golden
}

struct HardPairRecord: Sendable, Identifiable {
    let id: Int64
    let faceRecordIDA: UUID
    let faceRecordIDB: UUID
    let label: HardPairLabel
    let source: HardPairSource
    let createdAt: Date
}

/// M4：用户反馈 hard pairs（本地 SQLite）。
enum PersonFeedbackStore {
    static func recordMerge(
        database: PersonLibraryDatabase,
        sourcePersonID: UUID,
        targetPersonID: UUID
    ) throws {
        let sourceRecords = try database.fetchFaceRecords(forPersonID: sourcePersonID)
        let targetRecords = try database.fetchFaceRecords(forPersonID: targetPersonID)
        guard let sourceFace = sourceRecords.first(where: { !$0.portraitSquarePath.isEmpty }),
              let targetFace = targetRecords.first(where: { !$0.portraitSquarePath.isEmpty }) else {
            return
        }
        try database.insertHardPair(
            faceRecordIDA: sourceFace.id,
            faceRecordIDB: targetFace.id,
            label: .positive,
            source: .userMerge
        )
    }

    static func recordSplit(
        database: PersonLibraryDatabase,
        movedRecordID: UUID,
        remainingPersonID: UUID
    ) throws {
        let remaining = try database.fetchFaceRecords(forPersonID: remainingPersonID)
        guard let anchor = remaining.first(where: { !$0.portraitSquarePath.isEmpty }) else { return }
        try database.insertHardPair(
            faceRecordIDA: movedRecordID,
            faceRecordIDB: anchor.id,
            label: .negative,
            source: .userSplit
        )
    }

    static func recordConfirm(
        database: PersonLibraryDatabase,
        confirmedRecordID: UUID,
        personID: UUID
    ) throws {
        let records = try database.fetchFaceRecords(forPersonID: personID)
            .filter { $0.id != confirmedRecordID && !$0.portraitSquarePath.isEmpty }
        guard let anchor = records.first else { return }
        try database.insertHardPair(
            faceRecordIDA: confirmedRecordID,
            faceRecordIDB: anchor.id,
            label: .positive,
            source: .userConfirm
        )
    }

    static func count(database: PersonLibraryDatabase) throws -> Int {
        try database.countHardPairs()
    }
}
