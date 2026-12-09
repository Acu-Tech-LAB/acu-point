import XCTest
@testable import AcuPointKit

final class SpecialPointMapTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }

    /// The real catalog, read directly from the app's resources.
    private func realPoints() throws -> [QuizPoint] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        struct Catalog: Decodable {
            struct Point: Decodable { let code, name, meridianID, meridianName, sourceRegion, locationDescription: String; let pointOrder: Int? }
            let points: [Point]
        }
        let url = root.appendingPathComponent("App/Resources/Acupoints/jicio-acupoints.json")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).points.filter { !$0.name.isEmpty }.map {
            QuizPoint(code: $0.code, name: $0.name, meridianID: $0.meridianID, meridianName: $0.meridianName, order: $0.pointOrder,
                      region: $0.sourceRegion, location: $0.locationDescription)
        }
    }

    private func positions(_ points: [QuizPoint]) -> [String: SIMD3<Double>] {
        Dictionary(uniqueKeysWithValues: points.enumerated().map { ($1.code, SIMD3(Double($0), 0, 0)) })
    }

    func testEveryTableCodeIsInTheCatalog() throws {
        let codes = Set(try realPoints().map(\.code))
        for group in SpecialPointGroup.all { XCTAssertEqual(group.codes.subtracting(codes), [], group.title) }
    }

    func testGroupSizes() {
        let sizes = Dictionary(uniqueKeysWithValues: SpecialPointGroup.all.map { ($0.id, $0.codes.count) })
        XCTAssertEqual(sizes, ["source": 12, "connecting": 15, "cleft": 16, "fiveShu": 60, "alarm": 12, "backShu": 12,
                               "lowerSea": 6, "eight": 8, "fourCommand": 4, "eightVessel": 8])
    }

    func testLevelsComeFromTheText() throws {
        let points = try realPoints()
        func level(_ code: String) -> String? { PointLandmark.level(in: points.first { $0.code == code }!.location) }
        // 中脘 ― 梁門 ― 陰都, 腎兪 ― 命門, 陽交 ― 外丘.
        XCTAssertEqual(level("CV12"), level("ST21"))
        XCTAssertEqual(level("CV12"), level("KI19"))
        XCTAssertEqual(level("BL23"), level("GV4"))
        XCTAssertEqual(level("GB35"), level("GB36"))
        XCTAssertNotEqual(level("CV12"), level("CV14"))
        XCTAssertNil(level("SP21"), "A rib space on the axillary line is not level with the chest")
    }

    func testCunParsing() {
        XCTAssertEqual(PointLandmark.tenths("5分"), 5)
        XCTAssertEqual(PointLandmark.tenths("1寸5分"), 15)
        XCTAssertEqual(PointLandmark.tenths("7寸"), 70)
    }

    func testEveryGroupMakesValidQuestions() throws {
        let points = try realPoints()
        let byName = Dictionary(points.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var rng = Seeded(state: 7)
        for group in SpecialPointGroup.all {
            let questions = SpecialPointMapQuiz.questions(group: group, points: points, positions: positions(points), count: 500, using: &rng)
            XCTAssertGreaterThanOrEqual(questions.count, group.codes.count, group.title)
            for question in questions {
                XCTAssertEqual(Set(question.choices).count, 4, question.stem)
                XCTAssertTrue(group.codes.contains(question.focusCode ?? ""), question.stem)
                if question.id.hasPrefix("map-level") {
                    let own = PointLandmark.level(in: points.first { $0.code == question.focusCode }!.location)
                    for (index, choice) in question.choices.enumerated() {
                        XCTAssertEqual(PointLandmark.level(in: byName[choice]!.location) == own, index == question.answerIndex, question.stem)
                        XCTAssertEqual(PointLandmark.family(of: PointLandmark.level(in: byName[choice]!.location)!), PointLandmark.family(of: own!), question.stem)
                    }
                }
                if question.id.hasPrefix("map-far") {
                    let distances = question.choices.map { PointLandmark.distance(in: byName[$0]!.location)!.tenths }
                    let best = question.stem.contains("遠い") ? distances.max() : distances.min()
                    XCTAssertEqual(distances[question.answerIndex], best, question.stem)
                    XCTAssertEqual(distances.filter { $0 == best }.count, 1, question.stem)
                }
            }
        }
    }

    func testWeakPointsComeFirst() throws {
        let points = try realPoints()
        var rng = Seeded(state: 3)
        let questions = SpecialPointMapQuiz.questions(group: SpecialPointGroup.all[0], points: points, positions: positions(points), count: 1, weakCodes: ["LI4"], using: &rng)
        XCTAssertEqual(questions.first?.focusCode, "LI4")
    }

    func testLabelNamesOnlyWhatColorCannot() {
        let group = { (id: String) in SpecialPointGroup.all.first { $0.id == id }! }
        XCTAssertEqual(group("source").label(code: "LU9", name: "太淵"), "太淵")
        XCTAssertEqual(group("eight").label(code: "CV12", name: "中脘"), "中脘 腑会")
        XCTAssertEqual(group("fiveShu").label(code: "LU11", name: "少商"), "少商 井")
        XCTAssertEqual(group("backShu").label(code: "BL13", name: "肺兪"), "肺兪")
        XCTAssertEqual(group("backShu").label(code: "BL14", name: "厥陰兪"), "厥陰兪 心包")
    }

    func testPhraseMatchesExamWording() {
        let entry = SpecialPointTable.roles(of: "CV12").first { $0.role == "八会穴" }!
        XCTAssertEqual(SpecialPointMapQuiz.phrase(entry, meridianID: "CV"), "八会穴の腑会")
        let metal = SpecialPointTable.roles(of: "KI7").first!
        XCTAssertEqual(SpecialPointMapQuiz.phrase(metal, meridianID: "KI"), "足少陰腎経の経穴（金）")
    }
}
