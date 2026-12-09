import XCTest
@testable import AcuPointKit

final class LayerMapTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }

    private var resources: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("App/Resources/Acupoints")
    }

    private func points() throws -> [LayerMapPoint] {
        try JSONDecoder().decode(LayerMapFile.self, from: Data(contentsOf: resources.appendingPathComponent("layer-map.json"))).points
    }

    private func names() throws -> [String: String] {
        struct Catalog: Decodable { struct Point: Decodable { let code, name: String }; let points: [Point] }
        let points = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: resources.appendingPathComponent("jicio-acupoints.json"))).points
        return Dictionary(points.filter { !$0.name.isEmpty }.map { ($0.code, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    func testTableIsConsistent() throws {
        for point in try points() {
            XCTAssertGreaterThanOrEqual(point.layers.count, 2, point.code)
            for layer in point.layers {
                let listed = Set(layer.terms.map(\.term))
                XCTAssertTrue(listed.isDisjoint(with: layer.wrong), point.code)
                for term in layer.terms {
                    XCTAssertFalse(term.structures["right", default: []].isEmpty, term.term)
                    XCTAssertFalse(term.structures["left", default: []].isEmpty, term.term)
                }
            }
        }
    }

    func testEveryCourseMakesValidDrills() throws {
        let points = try points(), names = try names()
        var rng = Seeded(state: 6)
        for course in LayerCourse.all {
            let drills = LayerDrills.drills(course: course, points: points, names: names, count: 100, using: &rng)
            XCTAssertGreaterThanOrEqual(drills.count, 10, course.id)
            for drill in drills {
                for step in drill.steps {
                    XCTAssertEqual(Set(step.choices).count, 4, step.stem)
                    XCTAssertTrue(step.layer.terms.map(\.term).contains(step.answer), step.stem)
                    for (index, choice) in step.choices.enumerated() where index != step.answerIndex {
                        XCTAssertFalse(step.layer.terms.map(\.term).contains(choice), step.stem)
                    }
                }
            }
        }
    }

    /// The project excludes needling depth and direction, so no question may touch them.
    func testNoStemTouchesDepthOrNeedling() throws {
        let points = try points(), names = try names()
        var rng = Seeded(state: 2)
        for course in LayerCourse.all {
            for drill in LayerDrills.drills(course: course, points: points, names: names, count: 100, using: &rng) {
                for step in drill.steps {
                    for word in ["深", "刺", "mm", "ミリ", "cm", "貫"] { XCTAssertFalse(step.stem.contains(word), step.stem) }
                }
            }
        }
    }

    func testWeakPointComesFirst() throws {
        let points = try points(), names = try names()
        var rng = Seeded(state: 1)
        let code = points.first { $0.group == "upper" }!.code
        let drills = LayerDrills.drills(course: LayerCourse.all[0], points: points, names: names, count: 1, weakCodes: [code], using: &rng)
        XCTAssertEqual(drills.first?.code, code)
    }
}
