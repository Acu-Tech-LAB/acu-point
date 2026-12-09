import XCTest
@testable import AcuPointKit

final class VicinityGroupsTests: XCTestCase {
    private func item(_ id: Int, _ group: VicinityGroups.Group, named: Bool = false, depth: Double) -> VicinityGroups.Item {
        .init(id: id, group: group, isNamedInTextbook: named, depthMM: depth)
    }

    func testTissueKindsMapToGroups() {
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "muscle"), .muscle)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "tendon"), .muscle)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "nerve"), .nerve)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "artery"), .vessel)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "vein"), .vessel)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "bone"), .other)
        XCTAssertEqual(VicinityGroups.Group(tissueKind: "unknown"), .other)
    }

    func testTextbookNamesComeFirstThenNearest() {
        let sections = VicinityGroups.sections([item(1, .muscle, depth: 3), item(2, .muscle, named: true, depth: 20), item(3, .muscle, depth: 8), item(4, .muscle, named: true, depth: 10)])
        XCTAssertEqual(sections[0].top.map(\.id), [4, 2])
        XCTAssertEqual(sections[0].rest.map(\.id), [1, 3])
    }

    func testNothingIsLost() {
        let items = (0..<20).map { item($0, VicinityGroups.Group.allCases[$0 % 4], depth: Double($0)) }
        let sections = VicinityGroups.sections(items)
        XCTAssertEqual(Set(sections.flatMap { $0.top + $0.rest }.map(\.id)), Set(0..<20))
        for section in sections { XCTAssertEqual(section.top.count, 2) }
    }

    func testGroupsKeepOrderAndEmptyOnesAreLeftOut() {
        let sections = VicinityGroups.sections([item(1, .vessel, depth: 1), item(2, .muscle, depth: 2)])
        XCTAssertEqual(sections.map(\.group), [.muscle, .vessel])
        XCTAssertEqual(sections[0].rest, [])
    }
}
