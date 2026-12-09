import XCTest
@testable import AcuPointKit

final class AnatomyMapTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }

    private var resources: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("App/Resources/Acupoints")
    }

    private func entries() throws -> [AnatomyMapEntry] {
        try JSONDecoder().decode(AnatomyMapFile.self, from: Data(contentsOf: resources.appendingPathComponent("anatomy-map.json"))).entries
    }

    private func names() throws -> [String: String] {
        struct Catalog: Decodable { struct Point: Decodable { let code, name: String }; let points: [Point] }
        let points = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-acupoints.json"))).points
        return Dictionary(points.filter { !$0.name.isEmpty }.map { ($0.code, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    func testTableIsConsistent() throws {
        let names = try names()
        for entry in try entries() {
            XCTAssertTrue(Set(entry.answers).isDisjoint(with: entry.wrong), entry.title)
            XCTAssertFalse(entry.structures["right", default: []].isEmpty, entry.title)
            XCTAssertFalse(entry.structures["left", default: []].isEmpty, entry.title)
            for code in entry.answers + entry.wrong { XCTAssertNotNil(names[code], "\(entry.title) \(code)") }
        }
    }

    /// A wrong answer from another part of the body would be answered by the part alone.
    func testWrongAnswersShareAPartOfTheBodyWithAnAnswer() throws {
        struct Catalog: Decodable { struct Point: Decodable { let code, sourceRegion: String }; let points: [Point] }
        let points = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-acupoints.json"))).points
        let region = Dictionary(points.map { ($0.code, $0.sourceRegion) }, uniquingKeysWith: { a, _ in a })
        for entry in try entries() {
            let parts = Set(entry.answers.compactMap { region[$0] })
            for code in entry.wrong { XCTAssertTrue(parts.contains(region[code] ?? ""), "\(entry.title) \(code)") }
        }
    }

    func testEveryCourseHasDrillsAndAnswersComeFromTheTable() throws {
        let entries = try entries(), names = try names()
        var rng = Seeded(state: 8)
        // The model has no skin nerves with BodyParts3D alone, so that course stays hidden until a source provides them.
        let nerveCourse = AnatomyCourse.all.first { $0.id == "nerve" }!
        XCTAssertTrue(AnatomyDrills.drills(course: nerveCourse, entries: entries, names: names, count: 100, using: &rng).isEmpty)
        for course in AnatomyCourse.all where course.id != "nerve" {
            let drills = AnatomyDrills.drills(course: course, entries: entries, names: names, count: 100, using: &rng)
            XCTAssertGreaterThanOrEqual(drills.count, 5, course.id)
            for drill in drills {
                XCTAssertTrue(drill.entry.answers.contains(drill.code))
                let point = drill.steps.last!
                XCTAssertEqual(point.kind, .point)
                XCTAssertEqual(point.answer, names[drill.code])
                for (index, choice) in point.choices.enumerated() where index != point.answerIndex {
                    XCTAssertFalse(drill.entry.answers.compactMap { names[$0] }.contains(choice), point.stem)
                }
                for step in drill.steps { XCTAssertEqual(Set(step.choices).count, 4, step.stem) }
            }
        }
    }

    /// The first step asks which muscle is lit, so its stem must not name it.
    func testIdentifyingStepHidesTheName() throws {
        let entries = try entries(), names = try names()
        var rng = Seeded(state: 3)
        for course in AnatomyCourse.all {
            for drill in AnatomyDrills.drills(course: course, entries: entries, names: names, count: 100, using: &rng) {
                guard drill.entry.kind == .muscle else { continue }
                XCTAssertEqual(drill.steps.first?.kind, .identify)
                XCTAssertFalse(drill.steps.first?.stem.contains(drill.entry.title) ?? true)
            }
        }
    }

    func testWeakPointIsAsked() throws {
        let entries = try entries(), names = try names()
        var rng = Seeded(state: 1)
        let course = AnatomyCourse.all[0]
        let entry = entries.first { $0.group == "upper" && $0.answers.contains("PC6") }!
        let drill = AnatomyDrills.drills(course: course, entries: entries, names: names, count: 1, weakCodes: ["PC6"], using: &rng).first
        XCTAssertEqual(drill?.code, "PC6")
        XCTAssertTrue(entry.answers.contains("PC6"))
    }
}
