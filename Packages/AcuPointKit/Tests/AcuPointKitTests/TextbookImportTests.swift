import CryptoKit
import Foundation
import XCTest
@testable import AcuPointKit

/// The importer writes the full catalog to Docs/CommercialHold, which is kept for provenance and not shipped.
/// The app bundles a copy with the book's prose removed. These checks read the held catalog and the retained
/// source, so a successful importer run alone cannot hide incompatibility with the Swift runtime or source locators.
final class TextbookImportTests: XCTestCase {
    private var projectRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    /// The held catalog and the OCR source are private and absent from the public repository; skip there.
    private func loadCatalog() throws -> TextbookLessonCatalog {
        let path = "Docs/CommercialHold/2026-10-24/textbook-lessons.json"
        guard FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent(path).path) else {
            throw XCTSkip("Held textbook catalog is not part of this checkout.")
        }
        return try decodeCatalog(path)
    }

    private func decodeCatalog(_ path: String) throws -> TextbookLessonCatalog {
        try JSONDecoder().decode(TextbookLessonCatalog.self, from: Data(contentsOf: projectRoot.appendingPathComponent(path)))
    }

    func testBundledCatalogCarriesNoTextbookProse() throws {
        let bundled = try decodeCatalog("App/Resources/Acupoints/textbook-lessons.json")
        let held = try loadCatalog()
        XCTAssertEqual(bundled.schemaVersion, 1)
        XCTAssertEqual(bundled.source.fileSHA256, held.source.fileSHA256)
        XCTAssertEqual(bundled.lessons.map(\.code), held.lessons.map(\.code))
        for (lesson, original) in zip(bundled.lessons, held.lessons) {
            XCTAssertEqual(lesson.heading, lesson.code)
            XCTAssertEqual(lesson.locationText, "", lesson.code)
            XCTAssertEqual(lesson.locatingText, "", lesson.code)
            XCTAssertEqual(lesson.anatomyText, "", lesson.code)
            XCTAssertEqual(lesson.rawExcerpt, "", lesson.code)
            XCTAssertEqual(lesson.notes, [], lesson.code)
            XCTAssertEqual(lesson.anatomyFields, original.anatomyFields, lesson.code)
        }
    }

    func testHeldCatalogDecodesAndEveryExcerptMatchesHashedSourceLines() throws {
        let catalog = try loadCatalog()
        let sourceURL = projectRoot.appendingPathComponent("ContentSource/Textbooks/経絡経穴.md")
        let source = try Data(contentsOf: sourceURL)
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(catalog.source.fileSHA256, digest)
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertEqual(catalog.lessons.count, 358)
        XCTAssertEqual(Set(catalog.lessons.map(\.code)).count, 358)
        XCTAssertEqual(catalog.source.reviewStatus, "ocrUnreviewed")

        let text = try XCTUnwrap(String(data: source, encoding: .utf8))
        let lines = text.components(separatedBy: "\n")
        for lesson in catalog.lessons {
            XCTAssertGreaterThan(lesson.startLine, 0, lesson.code)
            XCTAssertGreaterThanOrEqual(lesson.endLine, lesson.startLine, lesson.code)
            XCTAssertLessThanOrEqual(lesson.endLine, lines.count, lesson.code)
            guard lesson.startLine > 0, lesson.endLine >= lesson.startLine, lesson.endLine <= lines.count else { continue }
            let excerpt = lines[(lesson.startLine - 1)..<lesson.endLine].joined(separator: "\n")
            XCTAssertEqual(lesson.rawExcerpt, excerpt, "\(lesson.code): source line range must identify exact retained OCR")
            XCTAssertEqual(lesson.heading, lines[lesson.startLine - 1], lesson.code)
            XCTAssertTrue(["extractedUnreviewed", "codeAliasUnreviewed"].contains(lesson.extractionStatus), lesson.code)
        }
    }

    func testRepresentativePointsKeepMuscleMotorCutaneousAndVesselRolesSeparate() throws {
        let catalog = try loadCatalog()
        let examples: [(String, [String: String])] = [
            ("LI4", ["muscleTendon": "第1背侧骨間筋", "motorNerve": "尺骨神経",
                     "cutaneousNerve": "橈骨神释浅枝", "vessel": "第1背侧中手動脈"]),
            ("ST36", ["muscleTendon": "前脛骨筋", "motorNerve": "深腓骨神経",
                      "cutaneousNerve": "外侧腓腹皮神経", "vessel": "前脛骨動脈"])
        ]
        for (code, expected) in examples {
            let lesson = try XCTUnwrap(catalog.lessons.first { $0.code == code })
            XCTAssertEqual(lesson.anatomyFields.count, expected.count, code)
            XCTAssertEqual(Set(lesson.anatomyFields.map(\.kind)), Set(expected.keys), code)
            for (role, originalText) in expected {
                let field = try XCTUnwrap(lesson.anatomyFields.first { $0.kind == role })
                XCTAssertEqual(field.text, originalText, "\(code): preserve the role and uncorrected OCR")
                XCTAssertTrue(lesson.anatomyText.contains(field.text), "\(code): typed values must come from anatomy source text")
            }
        }
    }

    func testLU9DoesNotInventMuscleOrMotorNerveFromLocationLandmarks() throws {
        let catalog = try loadCatalog()
        let lesson = try XCTUnwrap(catalog.lessons.first { $0.code == "LU9" })
        XCTAssertTrue(lesson.locationText.contains("長母指外転筋腱"))
        XCTAssertFalse(lesson.anatomyText.contains("長母指外転筋腱"))
        XCTAssertEqual(Set(lesson.anatomyFields.map(\.kind)), ["cutaneousNerve", "vessel"])
        XCTAssertFalse(lesson.anatomyFields.contains { $0.kind == "muscleTendon" || $0.kind == "motorNerve" })
        XCTAssertEqual(lesson.anatomyFields.first { $0.kind == "vessel" }?.text, "橈骨動脈")
    }

    func testOCRAliasesRemainFlaggedAndUnmatchedCatalogPointsRemainUnfilled() throws {
        let catalog = try loadCatalog()
        let aliases = ["CV1": "CVI", "TE11": "TEll", "LR1": "LRI"]
        let aliasedLessons = catalog.lessons.filter { $0.issues.contains { $0.contains("見出しコードOCR別名") } }
        XCTAssertEqual(Set(aliasedLessons.map(\.code)), Set(aliases.keys))
        for (code, originalAlias) in aliases {
            let lesson = try XCTUnwrap(catalog.lessons.first { $0.code == code })
            XCTAssertTrue(lesson.heading.contains(originalAlias), code)
            XCTAssertTrue(lesson.rawExcerpt.contains(originalAlias), code)
            XCTAssertEqual(lesson.extractionStatus, "codeAliasUnreviewed", code)
            XCTAssertTrue(lesson.issues.contains { $0.contains("\(originalAlias) → \(code)") && $0.contains("未校閲") }, code)
        }

        struct PointCatalog: Decodable {
            struct Point: Decodable { let code: String }
            let points: [Point]
        }
        let pointURL = projectRoot.appendingPathComponent("App/Resources/Acupoints/jicio-acupoints.json")
        let pointCatalog = try JSONDecoder().decode(PointCatalog.self, from: Data(contentsOf: pointURL))
        let pointCodes = Set(pointCatalog.points.map(\.code))
        let lessonCodes = Set(catalog.lessons.map(\.code))
        XCTAssertEqual(pointCodes.count, 362)
        XCTAssertEqual(pointCodes.subtracting(lessonCodes), ["SP4", "KI2", "BL64", "GV24+"])
        XCTAssertTrue(lessonCodes.subtracting(pointCodes).isEmpty)
    }
}
