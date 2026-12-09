import XCTest
@testable import AcuPointKit

final class CunTrainingTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }

    private var resources: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("App/Resources/Acupoints")
    }

    private func realPoints() throws -> [QuizPoint] {
        struct Catalog: Decodable {
            struct Point: Decodable { let code, name, meridianID, meridianName, sourceRegion, locationDescription: String; let pointOrder: Int? }
            let points: [Point]
        }
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-acupoints.json"))).points.filter { !$0.name.isEmpty }.map {
            QuizPoint(code: $0.code, name: $0.name, meridianID: $0.meridianID, meridianName: $0.meridianName, order: $0.pointOrder,
                      region: $0.sourceRegion, location: $0.locationDescription)
        }
    }

    /// Right-side (or midline) display positions, in mm.
    private func positions() throws -> [String: SIMD3<Double>] {
        struct Surface: Decodable {
            struct Point: Decodable { struct Target: Decodable { let position: [Double] }; let key: String; let target: Target }
            let points: [Point]
        }
        var result: [String: SIMD3<Double>] = [:]
        for point in try JSONDecoder().decode(Surface.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-meridian-surface.json"))).points {
            let parts = point.key.split(separator: ":"), p = point.target.position
            let value = SIMD3(p[0] * 1000, -(p[2] + 0.1) * 1000, (p[1] - 0.0781112) * 1000)
            if parts[1] == "-1" || result[String(parts[0])] == nil { result[String(parts[0])] = value }
        }
        return result
    }

    /// The owner's CSV had 晴明 for BL1; the name is 睛明, also where BL2's locating text refers to it.
    func testBL1IsSpelledWithTheEyeRadical() throws {
        let raw = try String(contentsOf: resources.appendingPathComponent("jicio-acupoints.json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("晴明"))
        XCTAssertEqual(try realPoints().first { $0.code == "BL1" }?.name, "睛明")
    }

    func testEveryAskedPointHasAStatedDistance() throws {
        let byCode = Dictionary(uniqueKeysWithValues: try realPoints().map { ($0.code, $0) })
        for course in CunCourse.all {
            for ruler in course.rulers {
                for code in ruler.codes {
                    XCTAssertNotNil(ruler.tenths(in: byCode[code]?.location ?? ""), "\(ruler.id) \(code) \(byCode[code]?.location ?? "missing")")
                }
                for code in [ruler.zeroCode, ruler.endCode].compactMap({ $0 }) { XCTAssertNotNil(byCode[code], code) }
            }
        }
    }

    /// A scale is only shown where the model's points agree with its ticks, or it would teach something the text does not say.
    func testScalesAgreeWithTheDisplayedPoints() throws {
        let byCode = Dictionary(uniqueKeysWithValues: try realPoints().map { ($0.code, $0) })
        let at = try positions()
        for course in CunCourse.all {
            for ruler in course.rulers {
                let samples = ruler.samples { byCode[$0]?.location ?? "" }.compactMap { sample in at[sample.code].map { (sample.tenths, $0, sample.code) } }
                guard let line = CunLine(samples: samples.map { (tenths: $0.0, position: $0.1) }) else { XCTFail("\(ruler.id): no line"); continue }
                let unit = (line.perCun * line.perCun).sum().squareRoot()
                var report: [String] = []
                let axis = line.perCun / unit
                for (tenths, position, code) in samples {
                    let error = position - line.position(tenths: tenths)
                    let along = abs((error * axis).sum()), across = ((error * error).sum() - along * along).squareRoot()
                    // Acu361's points are expert-consensus places, not generated from the cun, so a point may sit up to
                    // a third of a cun off its tick along the scale. Across is around the limb: points sit on their own
                    // face, and the scale follows the skin.
                    if along > unit * 0.35 || across > 25 { report.append("\(code) along \(Int(along)) across \(Int(across))") }
                }
                print("RULER", ruler.id, "1寸", Int(unit * 10), "/10mm", report)
                XCTAssertTrue(report.isEmpty, "\(ruler.id): \(report)")
                // The Acu361 body's lower abdomen (navel to pubis, 5 cun) is about 35 mm per cun.
                XCTAssertTrue((17...37).contains(unit), "\(ruler.id): 1寸 \(unit) mm")
                // A forearm scale reaches the elbow only if it keeps the forearm's cun (about 21-23 mm on Acu361).
                if course.id == "forearm" { XCTAssertTrue((18...24).contains(unit), "\(ruler.id): 1寸 \(unit) mm") }
            }
        }
    }

    func testDrillsAreAnsweredFromTheText() throws {
        let points = try realPoints()
        var rng = Seeded(state: 5)
        for course in CunCourse.all {
            let drills = CunTraining.drills(course: course, points: points, count: 100, using: &rng)
            XCTAssertEqual(drills.count, course.codes.count, course.id)
            for drill in drills {
                let place = drill.steps.last!
                XCTAssertEqual(place.kind, .place)
                XCTAssertTrue(place.choices.isEmpty, drill.name)
                // The answer must lie on the drawn scale, or it could not be placed.
                let ruler = course.rulers.first { $0.id == drill.rulerID }!
                let asked = ruler.samples { code in points.first { $0.code == code }?.location ?? "" }.map(\.tenths)
                XCTAssertLessThan(drill.tenths, ruler.topTenths(asked: asked), drill.name)
                for step in drill.steps where step.kind != .place {
                    XCTAssertEqual(Set(step.choices).count, 4, step.stem)
                }
            }
        }
    }

    func testSpanIsAskedOncePerScale() throws {
        let points = try realPoints()
        var rng = Seeded(state: 9)
        let course = CunCourse.all.first { $0.id == "forearm" }!
        let drills = CunTraining.drills(course: course, points: points, count: 100, using: &rng)
        let spans = drills.filter { $0.steps.contains { $0.kind == .span } }
        XCTAssertEqual(spans.count, Set(spans.map(\.rulerID)).count)
        XCTAssertEqual(Set(spans.map(\.rulerID)), ["pc", "lu", "ht"])
    }

    func testBackPointsAskTheVertebra() throws {
        let points = try realPoints()
        var rng = Seeded(state: 2)
        let course = CunCourse.all.first { $0.id == "back" }!
        let drill = CunTraining.drills(course: course, points: points, count: 100, using: &rng).first { $0.code == "BL15" }!
        XCTAssertEqual(drill.steps[0].answer, "第5胸椎棘突起")
        XCTAssertEqual(drill.tenths, 15)
    }

    /// Titles stay on screen during the steps, so they must not hold an answer. A midline is never asked:
    /// on the back and chest the first step asks for the vertebra, foramen or intercostal space.
    func testTitlesDoNotGiveAwayAnAnswer() {
        for course in CunCourse.all {
            XCTAssertFalse(course.detail.contains("寸"), course.detail)
            for ruler in course.rulers {
                XCTAssertFalse(ruler.title.contains { $0.isASCII && $0.isNumber }, ruler.title)
                XCTAssertFalse(ruler.title.contains("椎"), ruler.title)
                // A level scale asks its height first, so naming its midline gives nothing away.
                if ["後正中線", "前正中線", "正中仙骨稜"].contains(ruler.reference) { continue }
                XCTAssertFalse(ruler.title.contains(ruler.reference.prefix(2)), ruler.title)
                XCTAssertFalse(course.detail.contains(ruler.reference), course.detail)
            }
        }
    }

    /// The scale and the span are asked once per scale; the next point on it starts at the distance.
    func testStartingPointIsAskedOncePerScale() throws {
        let points = try realPoints()
        var rng = Seeded(state: 11)
        let course = CunCourse.all.first { $0.id == "forearm" }!
        let drills = CunTraining.drills(course: course, points: points, count: 100, using: &rng)
        for ruler in course.rulers {
            XCTAssertEqual(drills.filter { $0.rulerID == ruler.id && $0.steps.first?.kind == .landmark }.count, 1, ruler.id)
        }
    }

    func testChestAndSacrumAskTheirLevel() throws {
        let points = try realPoints()
        var rng = Seeded(state: 3)
        let chest = CunTraining.drills(course: CunCourse.all.first { $0.id == "chest" }!, points: points, count: 100, using: &rng)
        let kidney = chest.first { $0.code == "KI23" }!
        XCTAssertEqual(kidney.steps[0].answer, "第4肋間")
        XCTAssertTrue(kidney.steps[0].choices.allSatisfy { $0.hasSuffix("肋間") })
        XCTAssertEqual(kidney.tenths, 20)
        let sacrum = CunTraining.drills(course: CunCourse.all.first { $0.id == "lowBack" }!, points: points, count: 100, using: &rng)
        XCTAssertEqual(sacrum.first { $0.code == "BL54" }!.steps[0].answer, "第4後仙骨孔")
    }

    /// Feedback says why, and never what a later step of the same point asks.
    func testExplanationsDoNotAnswerALaterStep() throws {
        let points = try realPoints()
        var rng = Seeded(state: 7)
        for course in CunCourse.all {
            for drill in CunTraining.drills(course: course, points: points, count: 100, using: &rng) {
                for (index, step) in drill.steps.enumerated() where step.kind != .place {
                    XCTAssertFalse(step.explanation.isEmpty, step.stem)
                    for later in drill.steps[(index + 1)...] where later.kind != .place {
                        XCTAssertFalse(step.explanation.contains(later.answer), "\(drill.code): \(step.explanation) / \(later.answer)")
                    }
                }
            }
        }
    }

    func testReshuffleKeepsTheAnswers() throws {
        let points = try realPoints()
        var rng = Seeded(state: 8)
        let drill = CunTraining.drills(course: CunCourse.all.first { $0.id == "lowerLeg" }!, points: points, count: 1, using: &rng)[0]
        let again = drill.reshuffled(using: &rng)
        XCTAssertEqual(drill.steps.map(\.answer), again.steps.map(\.answer))
        XCTAssertEqual(again.steps.last?.kind, .place)
    }

    func testPlacementIsGradedWithinOneNotch() throws {
        let points = try realPoints()
        var rng = Seeded(state: 12)
        let drill = CunTraining.drills(course: CunCourse.all.first { $0.id == "forearm" }!, points: points, count: 100, using: &rng).first { $0.code == "PC6" }!
        XCTAssertEqual(drill.tenths, 20)
        XCTAssertTrue(CunTraining.isPlacedRight(20, drill: drill))
        XCTAssertTrue(CunTraining.isPlacedRight(25, drill: drill))
        XCTAssertFalse(CunTraining.isPlacedRight(30, drill: drill))
        XCTAssertNil(CunTraining.miss(20, drill: drill))
        XCTAssertEqual(CunTraining.miss(15, drill: drill), "5分基準寄り")
        XCTAssertEqual(CunTraining.miss(35, drill: drill), "1寸5分基準から遠い側")
    }

    /// 物差し: 基準線 → 骨度法 → 置く. The distance is never offered as a choice before the point is placed.
    func testRulerModeNeverShowsTheDistanceBeforePlacing() throws {
        let points = try realPoints()
        var rng = Seeded(state: 13)
        for course in CunCourse.all {
            for drill in CunTraining.drills(course: course, points: points, count: 100, mode: .ruler, using: &rng) {
                XCTAssertFalse(drill.steps.contains { $0.kind == .distance }, drill.code)
                XCTAssertEqual(drill.steps.last?.kind, .place, drill.code)
                for step in drill.steps where step.kind != .place {
                    XCTAssertFalse(step.explanation.contains(CunText.format(tenths: drill.tenths)) && step.kind != .span, "\(drill.code): \(step.explanation)")
                }
            }
        }
    }

    /// 4択: 基準 → 何寸か, all four choices, nothing to place.
    func testChoiceModeAsksTheDistance() throws {
        let points = try realPoints()
        var rng = Seeded(state: 14)
        let drills = CunTraining.drills(course: CunCourse.all.first { $0.id == "forearm" }!, points: points, count: 100, mode: .choice, using: &rng)
        XCTAssertFalse(drills.isEmpty)
        for drill in drills {
            XCTAssertEqual(drill.steps.last?.kind, .distance, drill.code)
            XCTAssertFalse(drill.steps.contains { $0.kind == .place || $0.kind == .span }, drill.code)
            for step in drill.steps { XCTAssertEqual(Set(step.choices).count, 4, step.stem) }
        }
        let pc6 = drills.first { $0.code == "PC6" }!
        XCTAssertEqual(pc6.steps.last?.answer, "上方2寸")
    }

    func testFormat() {
        XCTAssertEqual(CunText.format(tenths: 5), "5分")
        XCTAssertEqual(CunText.format(tenths: 15), "1寸5分")
        XCTAssertEqual(CunText.format(tenths: 120), "12寸")
    }

    func testAccessLimitsTheDrills() throws {
        let points = try realPoints()
        var rng = Seeded(state: 4)
        let course = CunCourse.all.first { $0.id == "forearm" }!
        let drills = CunTraining.drills(course: course, points: points, count: 100, access: ["PC6"], using: &rng)
        XCTAssertEqual(drills.map(\.code), ["PC6"])
    }
}
