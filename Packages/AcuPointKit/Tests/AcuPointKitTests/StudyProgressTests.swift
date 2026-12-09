import Foundation
import XCTest
@testable import AcuPointKit

final class StudyProgressTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("study-progress.json")
    }

    func testAssessmentPersistsAcrossRestartWithNotesAndIndependentSides() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try StudyProgressStore(fileURL: url)
        try await store.record(pointCode: "LI4", side: "left", lessonVersion: "source-v1", rating: .again, notes: "ランドマークを復習")
        try await store.record(pointCode: "LI4", side: "right", lessonVersion: "source-v1", rating: .explained)

        let reopened = try StudyProgressStore(fileURL: url)
        let left = await reopened.entry(pointCode: "LI4", side: "left")
        let right = await reopened.entry(pointCode: "LI4", side: "right")
        let unstudied = await reopened.entry(pointCode: "ST36", side: "left")
        XCTAssertEqual(left?.rating, .again)
        XCTAssertEqual(left?.notes, "ランドマークを復習")
        XCTAssertEqual(left?.lessonVersion, "source-v1")
        XCTAssertNotNil(left.flatMap { ISO8601DateFormatter().date(from: $0.lastReviewedAt) })
        XCTAssertEqual(right?.rating, .explained)
        XCTAssertEqual(right?.notes, "")
        XCTAssertNil(unstudied)
    }

    func testExistingVersionRemainsUntilLearnerReviewsUpdatedMaterial() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try StudyProgressStore(fileURL: url)
        try await store.record(pointCode: "PC6", side: "left", lessonVersion: "old-source", rating: .explained, notes: "前版の自己評価")
        let reopened = try StudyProgressStore(fileURL: url)
        let before = await reopened.entry(pointCode: "PC6", side: "left")
        XCTAssertEqual(before?.lessonVersion, "old-source")
        XCTAssertNotEqual(before?.lessonVersion, "updated-source")
        try await reopened.record(pointCode: "PC6", side: "left", lessonVersion: "updated-source", rating: .again, notes: "更新後に再確認")
        let updated = try StudyProgressStore(fileURL: url)
        let after = await updated.entry(pointCode: "PC6", side: "left")
        XCTAssertEqual(after?.lessonVersion, "updated-source")
        XCTAssertEqual(after?.rating, .again)
        XCTAssertEqual(after?.notes, "更新後に再確認")
    }

    func testFailedDiskWriteDoesNotChangeInMemoryAssessment() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try StudyProgressStore(fileURL: url)
        try await store.record(pointCode: "LI4", side: "left", lessonVersion: "v1", rating: .again, notes: "保存済み")
        let before = await store.entry(pointCode: "LI4", side: "left")
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        do {
            try await store.record(pointCode: "LI4", side: "left", lessonVersion: "v2", rating: .explained, notes: "保存失敗")
            XCTFail("A directory cannot be replaced with the archive file")
        } catch { }
        let after = await store.entry(pointCode: "LI4", side: "left")
        XCTAssertEqual(after, before)
    }

    func testInvalidRecordDoesNotReplaceValidDiskOrMemoryState() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try StudyProgressStore(fileURL: url)
        let before = try Data(contentsOf: url)
        do {
            try await store.record(pointCode: "LI4", side: "", lessonVersion: "v1", rating: .explained)
            XCTFail("Missing laterality must not be accepted")
        } catch let error as StudyProgressError {
            XCTAssertEqual(error, .invalidRecord("side"))
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
        let entry = await store.entry(pointCode: "LI4", side: "")
        XCTAssertNil(entry)
    }

    func testCorruptSavedArchiveIsReportedWithoutOverwritingIt() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("{broken-json".utf8)
        try data.write(to: url)
        XCTAssertThrowsError(try StudyProgressStore(fileURL: url))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testSavedArchiveRejectsUnsupportedSchemaAndDuplicateKeys() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":2,"records":[]}"#.utf8).write(to: url)
        XCTAssertThrowsError(try StudyProgressStore(fileURL: url)) { error in
            XCTAssertEqual(error as? StudyProgressError, .unsupportedSchema(2))
        }
        let record: [String: Any] = ["pointCode": "LI4", "side": "left", "lessonVersion": "v1",
            "lastReviewedAt": "2026-10-20T00:00:00Z", "rating": "again", "notes": ""]
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "records": [record, record]]).write(to: url)
        XCTAssertThrowsError(try StudyProgressStore(fileURL: url)) { error in
            XCTAssertEqual(error as? StudyProgressError, .duplicateRecord(pointCode: "LI4", side: "left"))
        }
    }

    private func catalog() -> TextbookLessonCatalog {
        .init(source: .init(id: "provided-textbook", title: "提供された教科書", edition: "第2版", publisher: "出版社",
            providedFile: "source.md", fileSHA256: String(repeating: "a", count: 64), reviewStatus: "ocr-unreviewed"),
            lessons: [.init(code: "LI4", heading: "合谷 LI4", locationText: "原文の部位", locatingText: "原文の取り方",
                anatomyText: "原文の関連解剖", rawExcerpt: "原文OCR", extractionStatus: "parsed-unreviewed", startLine: 12, endLine: 18,
                anatomyFields: [.init(kind: "muscle", text: "原文筋名")], notes: [], issues: ["OCR未校閲"])])
    }

    func testTextbookDecodeRetainsSourceAndOCRWithoutImplyingDepthOrder() throws {
        let original = catalog()
        let decoded = try JSONDecoder().decode(TextbookLessonCatalog.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.lessons.first?.id, "LI4")
        XCTAssertEqual(decoded.lessons.first?.anatomyFields.first?.kind, "muscle")
        XCTAssertEqual(decoded.lessons.first?.issues, ["OCR未校閲"])
    }

    func testTextbookDecodeRejectsInvalidSchemaHashDuplicateCodeAndSourceLines() throws {
        var invalid = catalog()
        invalid.schemaVersion = 2
        try assertDecodeRejects(invalid, .unsupportedSchema(2))
        invalid = catalog()
        invalid.source.fileSHA256 = String(repeating: "x", count: 64)
        try assertDecodeRejects(invalid, .invalidSourceHash)
        invalid.source.fileSHA256 = "abc"
        try assertDecodeRejects(invalid, .invalidSourceHash)
        invalid = catalog()
        invalid.lessons.append(invalid.lessons[0])
        try assertDecodeRejects(invalid, .duplicateCode("LI4"))
        invalid = catalog()
        invalid.lessons[0].startLine = 0
        try assertDecodeRejects(invalid, .invalidLineRange(code: "LI4", start: 0, end: 18))
        invalid = catalog()
        invalid.lessons[0].endLine = 11
        try assertDecodeRejects(invalid, .invalidLineRange(code: "LI4", start: 12, end: 11))
    }

    private func assertDecodeRejects(_ catalog: TextbookLessonCatalog, _ expected: TextbookCatalogError,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try JSONEncoder().encode(catalog)
        XCTAssertThrowsError(try JSONDecoder().decode(TextbookLessonCatalog.self, from: data), file: file, line: line) { error in
            XCTAssertEqual(error as? TextbookCatalogError, expected, file: file, line: line)
        }
    }
}
