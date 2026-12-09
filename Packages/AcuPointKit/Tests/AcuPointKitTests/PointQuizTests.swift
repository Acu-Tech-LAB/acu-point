import XCTest
@testable import AcuPointKit

final class PointQuizTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }

    /// The real catalog and anatomy fields, read directly from the app's resources.
    private func realPoints() throws -> [QuizPoint] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let resources = root.appendingPathComponent("App/Resources/Acupoints")
        struct Catalog: Decodable {
            struct Point: Decodable { let code, name, meridianID, meridianName, sourceRegion, locationDescription: String; let pointOrder: Int? }
            let points: [Point]
        }
        struct Lessons: Decodable {
            struct Lesson: Decodable { struct Field: Decodable { let kind, text: String }; let code: String; let anatomyFields: [Field] }
            let lessons: [Lesson]
        }
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-acupoints.json")))
        let lessons = try JSONDecoder().decode(Lessons.self, from: Data(contentsOf: resources.appendingPathComponent("textbook-lessons.json")))
        let kinds: [String: QuizAnatomyKind] = ["muscleTendon": .muscle, "motorNerve": .motorNerve, "cutaneousNerve": .cutaneousNerve, "vessel": .vessel]
        let anatomy = Dictionary(uniqueKeysWithValues: lessons.lessons.map { ($0.code, $0.anatomyFields) })
        return QuizAnatomyText.keepingRepeatedTerms(catalog.points.filter { !$0.name.isEmpty }.map { point in
            var fields: [QuizAnatomyKind: [String]] = [:]
            for field in anatomy[point.code] ?? [] {
                if let kind = kinds[field.kind] { fields[kind, default: []] += QuizAnatomyText.terms(in: field.text, kind: kind) }
            }
            return QuizPoint(code: point.code, name: point.name, meridianID: point.meridianID, meridianName: point.meridianName,
                             order: point.pointOrder, region: point.sourceRegion, location: point.locationDescription, anatomy: fields)
        })
    }

    private func fixture() -> [QuizPoint] {
        (1...8).map { n in
            QuizPoint(code: "LU\(n)", name: "穴\(n)", meridianID: "LU", meridianName: "手の太陰肺経", order: n, region: "arm",
                      location: "前腕、手関節掌側横紋の上方\(n)寸。", anatomy: [.muscle: ["筋\(n)"], .vessel: [n % 2 == 0 ? "橈骨動脈" : "尺骨動脈"]])
        } + [QuizPoint(code: "ST1", name: "別経", meridianID: "ST", meridianName: "足の陽明胃経", order: 1, region: "head", location: "顔面部。")]
    }

    func testEveryQuestionHasFourDistinctChoicesAndItsAnswer() throws {
        let points = try realPoints()
        var rng = Seeded(state: 7)
        for topic in QuizTopic.allCases {
            let questions = PointQuizGenerator.questions(topics: [topic], targets: points, universe: points, count: 5000, using: &rng)
            XCTAssertGreaterThan(questions.count, 50, topic.rawValue)
            for question in questions {
                XCTAssertEqual(Set(question.choices).count, 4, question.stem)
                XCTAssertEqual(question.choices[question.answerIndex], question.answer)
            }
        }
    }

    func testSampleQuestionsCanBeReadByAPerson() throws {
        let points = try realPoints()
        var rng = Seeded(state: 21)
        var lines: [String] = []
        for topic in QuizTopic.allCases {
            for question in PointQuizGenerator.questions(topics: [topic], targets: points, universe: points, count: 14, using: &rng) {
                lines.append("[\(topic.rawValue)] \(question.stem) => \(question.answer) | \(question.choices.joined(separator: " / "))")
            }
        }
        try lines.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "acupoints-quiz-sample.txt", atomically: true, encoding: .utf8)
        XCTAssertFalse(lines.isEmpty)
    }

    func testLocationQuestionAnswerIsThePointWithThatLocation() throws {
        let points = try realPoints()
        var rng = Seeded(state: 3)
        for question in PointQuizGenerator.questions(topics: [.location], targets: points, universe: points, count: 400, using: &rng) {
            let point = try XCTUnwrap(points.first { $0.code == question.focusCode })
            XCTAssertEqual(point.name, question.answer)
            XCTAssertTrue(question.stem.contains(point.location))
            for choice in question.choices where choice != question.answer {
                XCTAssertNotEqual(points.first { $0.name == choice }?.location, point.location, "別の選択肢も同じ部位文: \(question.stem)")
            }
        }
    }

    func testAnatomyWrongChoicesDoNotHaveTheAskedTerm() throws {
        let points = try realPoints()
        var rng = Seeded(state: 11)
        let byName = Dictionary(points.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let questions = PointQuizGenerator.questions(topics: [.anatomy], targets: points, universe: points, count: 4000, using: &rng)
        for question in questions where !question.asksForWrongOne {
            let parts = question.id.split(separator: "|").map(String.init)
            let kind = try XCTUnwrap(QuizAnatomyKind(rawValue: parts[2])), term = parts[3]
            XCTAssertTrue(byName[question.answer]?.anatomy[kind]?.contains(term) ?? false, question.stem)
            for choice in question.choices where choice != question.answer {
                XCTAssertFalse(byName[choice]?.anatomy[kind]?.contains { $0.contains(term) || term.contains($0) } ?? true, question.stem)
            }
        }
        for question in questions where question.asksForWrongOne {
            let kind = try XCTUnwrap(QuizAnatomyKind(rawValue: question.id.split(separator: "|").map(String.init)[2]))
            for choice in question.choices {
                let pair = choice.components(separatedBy: " ― ")
                let holds = byName[pair[0]]?.anatomy[kind]?.contains(pair[1]) ?? false
                XCTAssertEqual(holds, choice != question.answer, "\(question.stem) \(choice)")
            }
        }
    }

    func testAnatomyTextDropsOCRJunkAndFixesCommonErrors() {
        XCTAssertEqual(QuizAnatomyText.terms(in: "外侧前腕皮神经", kind: .cutaneousNerve), ["外側前腕皮神経"])
        XCTAssertEqual(QuizAnatomyText.terms(in: "了キレス腱", kind: .motorNerve), [])
        XCTAssertEqual(QuizAnatomyText.terms(in: "肋間神経(前皮枝)·腸骨下腹神経(前皮枝)", kind: .cutaneousNerve), ["肋間神経", "腸骨下腹神経"])
        XCTAssertEqual(QuizAnatomyText.terms(in: "頸横動脈の枝·肋間動脲背枝", kind: .vessel), ["頸横動脈"])
    }

    func testRealVocabularyHasNoSimplifiedOCRCharacters() throws {
        let points = try realPoints()
        let terms = Set(points.flatMap { $0.anatomy.values.flatMap { $0 } })
        XCTAssertGreaterThan(terms.count, 80)
        for term in terms { XCTAssertNil(term.rangeOfCharacter(from: CharacterSet(charactersIn: "侧脲颜顏释榜肼经动窝")), term) }
        try terms.sorted().joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "acupoints-quiz-terms.txt", atomically: true, encoding: .utf8)
    }

    func testSpecialPointTableMatchesCatalogAndCounts() throws {
        let codes = Set(try realPoints().map(\.code))
        for entry in SpecialPointTable.entries { XCTAssertTrue(codes.contains(entry.code), entry.code) }
        let count = { (role: String) in SpecialPointTable.entries.filter { $0.role == role }.count }
        XCTAssertEqual(count("原穴"), 12); XCTAssertEqual(count("絡穴"), 15); XCTAssertEqual(count("郄穴"), 16)
        XCTAssertEqual(count("募穴"), 12); XCTAssertEqual(count("背部兪穴"), 12); XCTAssertEqual(count("下合穴"), 6)
        XCTAssertEqual(count("八会穴"), 8); XCTAssertEqual(count("四総穴"), 4); XCTAssertEqual(count("八脈交会穴"), 8)
        XCTAssertEqual(SpecialPointTable.element(role: "合穴", meridianID: "LU"), "水")
        XCTAssertEqual(SpecialPointTable.element(role: "井穴", meridianID: "LI"), "金")
    }

    func testCunQuestionsAreReadFromTheStatement() {
        var rng = Seeded(state: 1)
        let points = fixture()
        let questions = PointQuizGenerator.questions(topics: [.cun], targets: [points[2]], universe: points, count: 40, using: &rng)
        let own = questions.first { $0.focusCode == "LU3" }
        XCTAssertEqual(own?.stem, "穴3は手関節掌側横紋の上方何寸か。")
        XCTAssertEqual(own?.answer, "3寸")
        XCTAssertTrue(questions.contains { $0.focusCode == nil && $0.answer == "12寸" })
    }

    func testWeakPointsComeFirstAndSmallRangeUsesWholeUniverseForChoices() {
        var rng = Seeded(state: 5)
        let points = fixture()
        let questions = PointQuizGenerator.questions(topics: [.location], targets: Array(points.prefix(8)), universe: points, count: 1, weakCodes: ["LU6"], using: &rng)
        XCTAssertEqual(questions.first?.focusCode, "LU6")
        let single = PointQuizGenerator.questions(topics: [.location], targets: [points[0]], universe: points, count: 1, using: &rng)
        XCTAssertEqual(single.first?.choices.count, 4)
    }

    func testProgressStoreKeepsPointWeakUntilAnsweredRight() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("quiz.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var store: QuizProgressStore? = try QuizProgressStore(fileURL: url)
        try await store?.record(code: "LI4", topicKey: "location", correct: false)
        store = try QuizProgressStore(fileURL: url)
        var weak = await store?.weakCodes()
        XCTAssertEqual(weak, ["LI4"])
        try await store?.record(code: "LI4", topicKey: "location", correct: true)
        weak = await store?.weakCodes()
        XCTAssertEqual(weak, [])
        let tally = await store?.topicTallies()["location"]
        XCTAssertEqual(tally?.answered, 2); XCTAssertEqual(tally?.correct, 1)
    }
}
