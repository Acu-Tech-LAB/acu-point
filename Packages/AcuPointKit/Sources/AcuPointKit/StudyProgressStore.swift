import Foundation

/// Learner-reported confidence, not a correctness score or clinical qualification.
public enum StudySelfRating: String, Codable, CaseIterable, Sendable {
    case again
    case explained
}

public struct StudyProgressRecord: Codable, Equatable, Sendable {
    public var pointCode: String
    public var side: String
    public var lessonVersion: String
    public var lastReviewedAt: String
    public var rating: StudySelfRating
    public var notes: String

    public init(pointCode: String, side: String, lessonVersion: String, lastReviewedAt: String,
                rating: StudySelfRating, notes: String = "") {
        self.pointCode = pointCode; self.side = side; self.lessonVersion = lessonVersion
        self.lastReviewedAt = lastReviewedAt; self.rating = rating; self.notes = notes
    }
}

public enum StudyProgressError: Error, Equatable, LocalizedError {
    case unsupportedSchema(Int)
    case invalidRecord(String)
    case duplicateRecord(pointCode: String, side: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version): "復習記録の形式 \(version) は未対応です。"
        case .invalidRecord(let field): "復習記録の値が不正です: \(field)"
        case let .duplicateRecord(code, side): "復習記録が重複しています: \(code) / \(side)"
        }
    }
}

/// Self-assessments are stored separately from the immutable point/textbook catalogs.
/// A source update does not discard an old assessment: compare its lessonVersion in the UI.
public actor StudyProgressStore {
    private struct Archive: Codable {
        var schemaVersion = 1
        var records: [StudyProgressRecord] = []
    }
    private let fileURL: URL
    private var archive: Archive

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let decoded = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: fileURL))
            try Self.validate(decoded)
            archive = decoded
        } else {
            let initial = Archive()
            try Self.write(initial, to: fileURL)
            archive = initial
        }
    }

    public func entry(pointCode: String, side: String) -> StudyProgressRecord? {
        archive.records.first { $0.pointCode == pointCode && $0.side == side }
    }

    public func allRecords() -> [StudyProgressRecord] { archive.records }

    public func record(pointCode: String, side: String, lessonVersion: String,
                       rating: StudySelfRating, notes: String = "") throws {
        let value = StudyProgressRecord(pointCode: pointCode, side: side, lessonVersion: lessonVersion,
            lastReviewedAt: ISO8601DateFormatter().string(from: Date()), rating: rating, notes: notes)
        var candidate = archive
        if let index = candidate.records.firstIndex(where: { $0.pointCode == pointCode && $0.side == side }) {
            candidate.records[index] = value
        } else {
            candidate.records.append(value)
        }
        // Commit to memory only after validation and the atomic disk replacement succeed.
        try Self.write(candidate, to: fileURL)
        archive = candidate
    }

    private static func validate(_ archive: Archive) throws {
        guard archive.schemaVersion == 1 else { throw StudyProgressError.unsupportedSchema(archive.schemaVersion) }
        var keys = Set<[String]>()
        for record in archive.records {
            for (field, value) in [("pointCode", record.pointCode), ("side", record.side), ("lessonVersion", record.lessonVersion)] {
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw StudyProgressError.invalidRecord(field)
                }
            }
            let dateParser = ISO8601DateFormatter()
            dateParser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard dateParser.date(from: record.lastReviewedAt) != nil || ISO8601DateFormatter().date(from: record.lastReviewedAt) != nil else {
                throw StudyProgressError.invalidRecord("lastReviewedAt")
            }
            guard keys.insert([record.pointCode, record.side]).inserted else {
                throw StudyProgressError.duplicateRecord(pointCode: record.pointCode, side: record.side)
            }
        }
    }

    private static func write(_ archive: Archive, to url: URL) throws {
        try validate(archive)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(archive)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
