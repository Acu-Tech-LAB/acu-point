import Foundation

public enum TextbookCatalogError: Error, Equatable, LocalizedError {
    case unsupportedSchema(Int)
    case invalidSourceHash
    case emptySourceField(String)
    case emptyLessonCode
    case duplicateCode(String)
    case invalidLineRange(code: String, start: Int, end: Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version): "教科書カタログの形式 \(version) は未対応です。"
        case .invalidSourceHash: "教科書原文のSHA-256が64桁の16進数ではありません。"
        case .emptySourceField(let field): "教科書の出典情報が空です: \(field)"
        case .emptyLessonCode: "教科書に経穴コードが空の項目があります。"
        case .duplicateCode(let code): "教科書の経穴コードが重複しています: \(code)"
        case let .invalidLineRange(code, start, end): "\(code) の出典行範囲が不正です: \(start)–\(end)"
        }
    }
}

/// A source-bound, read-only teaching catalog. Parsed anatomy describes related structures;
/// field order does not imply a superficial-to-deep sequence or a needle trajectory.
public struct TextbookLessonCatalog: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var source: TextbookSource
    public var lessons: [TextbookLesson]

    public init(schemaVersion: Int = 1, source: TextbookSource, lessons: [TextbookLesson]) {
        self.schemaVersion = schemaVersion
        self.source = source
        self.lessons = lessons
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        source = try values.decode(TextbookSource.self, forKey: .source)
        lessons = try values.decode([TextbookLesson].self, forKey: .lessons)
        try validate()
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw TextbookCatalogError.unsupportedSchema(schemaVersion) }
        let hash = source.fileSHA256.utf8
        guard hash.count == 64, hash.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw TextbookCatalogError.invalidSourceHash
        }
        for (field, value) in [
            ("id", source.id), ("title", source.title), ("edition", source.edition),
            ("publisher", source.publisher), ("providedFile", source.providedFile), ("reviewStatus", source.reviewStatus)
        ] where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw TextbookCatalogError.emptySourceField(field)
        }
        var codes = Set<String>()
        for lesson in lessons {
            let code = lesson.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !code.isEmpty else { throw TextbookCatalogError.emptyLessonCode }
            guard codes.insert(code).inserted else { throw TextbookCatalogError.duplicateCode(lesson.code) }
            guard lesson.startLine > 0, lesson.endLine >= lesson.startLine else {
                throw TextbookCatalogError.invalidLineRange(code: lesson.code, start: lesson.startLine, end: lesson.endLine)
            }
        }
    }
}

public struct TextbookSource: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var edition: String
    public var publisher: String
    public var providedFile: String
    public var fileSHA256: String
    public var reviewStatus: String

    public init(id: String, title: String, edition: String, publisher: String, providedFile: String,
                fileSHA256: String, reviewStatus: String) {
        self.id = id; self.title = title; self.edition = edition; self.publisher = publisher
        self.providedFile = providedFile; self.fileSHA256 = fileSHA256; self.reviewStatus = reviewStatus
    }
}

public struct TextbookAnatomyField: Codable, Equatable, Sendable {
    public var kind: String
    public var text: String

    public init(kind: String, text: String) { self.kind = kind; self.text = text }
}

/// OCR source text is retained even when typed extraction is incomplete. Empty anatomy text
/// means unavailable source data, never that no anatomical structure exists at the point.
public struct TextbookLesson: Codable, Equatable, Identifiable, Sendable {
    public var code: String
    public var heading: String
    public var locationText: String
    public var locatingText: String
    public var anatomyText: String
    public var rawExcerpt: String
    public var extractionStatus: String
    public var startLine: Int
    public var endLine: Int
    public var anatomyFields: [TextbookAnatomyField]
    public var notes: [String]
    public var issues: [String]
    public var id: String { code }

    /// Roles explicitly named in the textbook's point heading. This deliberately avoids
    /// inferring classifications from acupuncture-point coordinates or meridian membership.
    public var specialRoles: [String] {
        let candidates = [
            ("八脈交会穴", "八脈交会穴"), ("八会穴", "八会穴"), ("四総穴", "四総穴"),
            ("下合穴", "下合穴"), ("交会穴", "交会穴"), ("原穴", "原穴"),
            ("郄穴", "郄穴"), ("絡穴", "絡穴"), ("募穴", "募穴"),
            ("背部俞穴", "背部俞穴"), ("俞土穴", "五俞穴・俞土穴"),
            ("俞木穴", "五俞穴・俞木穴"), ("合土穴", "五俞穴・合土穴"),
            ("脾の大絡", "脾の大絡")
        ]
        return candidates.compactMap { token, label in
            guard heading.contains(token) else { return nil }
            if token == "交会穴", heading.contains("八脈交会穴") { return nil }
            return label
        }
    }

    public init(code: String, heading: String, locationText: String, locatingText: String, anatomyText: String,
                rawExcerpt: String, extractionStatus: String, startLine: Int, endLine: Int,
                anatomyFields: [TextbookAnatomyField] = [], notes: [String] = [], issues: [String] = []) {
        self.code = code; self.heading = heading; self.locationText = locationText; self.locatingText = locatingText
        self.anatomyText = anatomyText; self.rawExcerpt = rawExcerpt; self.extractionStatus = extractionStatus
        self.startLine = startLine; self.endLine = endLine; self.anatomyFields = anatomyFields
        self.notes = notes; self.issues = issues
    }
}
