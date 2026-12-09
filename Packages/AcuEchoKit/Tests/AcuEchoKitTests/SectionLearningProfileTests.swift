import XCTest
@testable import AcuEchoKit

final class SectionLearningProfileTests: XCTestCase {
    func testOffCentreStructureNeverBecomesACentreLayer() {
        let frame = fixture(columns: 3, owners: [[9, 1, 9], [9, 1, 9], [9, 2, 9]])
        let profile = SectionLearningProfile.analyze(frame: frame)
        XCTAssertEqual(profile.column, 1)
        XCTAssertEqual(profile.columnOffsetMM, 0)
        XCTAssertEqual(profile.intervals.compactMap(\.structureIndex), [1, 2])
        XCTAssertEqual(profile.revision, 42)
    }

    func testReappearingStructureKeepsSeparateIntervalsAndModelDistances() {
        let frame = fixture(columns: 1, owners: [[1], [1], [2], [1]], mmPerPixel: 0.5)
        let profile = SectionLearningProfile.analyze(frame: frame)
        XCTAssertEqual(profile.intervals.compactMap(\.structureIndex), [1, 2, 1])
        XCTAssertEqual(profile.intervals.map(\.startDepthMM), [0, 1, 1.5])
        XCTAssertEqual(profile.intervals.map(\.endDepthMM), [1, 1.5, 2])
        XCTAssertEqual(Set(profile.intervals.map(\.id)).count, 3)
    }

    func testUnknownInsideBodyAndOutsideAreNotInferredAsTissue() {
        let frame = fixture(columns: 1, owners: [[-1], [-1], [-1], [3]],
                            inside: [[false], [true], [true], [true]])
        let profile = SectionLearningProfile.analyze(frame: frame)
        XCTAssertEqual(profile.intervals.map(\.classification), ["outside", "unclassified", "structure"])
        XCTAssertNil(profile.intervals[0].structureIndex)
        XCTAssertNil(profile.intervals[1].structureIndex)
        XCTAssertEqual(profile.intervals[1].startDepthMM, 1)
        XCTAssertEqual(profile.intervals[1].endDepthMM, 3)
    }

    func testEvenWidthUsesLeftCentreColumnAndReportsItsRealOffset() {
        let frame = fixture(columns: 4, owners: [[0, 1, 2, 3]], mmPerPixel: 0.2)
        let profile = SectionLearningProfile.analyze(frame: frame)
        XCTAssertEqual(profile.column, 1)
        XCTAssertEqual(profile.columnOffsetMM, -0.1, accuracy: 1e-12)
        XCTAssertEqual(profile.intervals.first?.structureIndex, 1)
    }

    func testBoundariesSurviveDifferentFilledOwnerAndReappearSeparately() {
        let frame = fixture(columns: 3, owners: [[1, 1, 1], [1, 1, 1], [1, 1, 1], [1, 1, 1]],
                            lines: [[8, 7, 8], [8, 7, 8], [8, -1, 8], [8, 7, 8]])
        let profile = SectionLearningProfile.analyze(frame: frame)
        XCTAssertEqual(profile.intervals.count, 1)
        XCTAssertEqual(profile.intervals.first?.structureIndex, 1)
        XCTAssertEqual(profile.boundaryIntervals.compactMap(\.structureIndex), [7, 7])
        XCTAssertEqual(profile.boundaryIntervals.map(\.classification), ["boundary", "boundary"])
        XCTAssertEqual(profile.boundaryIntervals.map(\.startDepthMM), [0, 3])
        XCTAssertEqual(profile.boundaryIntervals.map(\.endDepthMM), [2, 4])
    }

    private func fixture(columns: Int, owners: [[Int32]], inside: [[Bool]]? = nil,
                         lines: [[Int32]]? = nil, mmPerPixel: Double = 1) -> SectionFrame {
        let rows = owners.count
        return SectionFrame(revision: 42,
                            state: .init(contactMM: .zero, outwardNormal: SIMD3(0, -1, 0),
                                         apertureMM: Double(columns) * mmPerPixel, depthMM: Double(rows) * mmPerPixel),
                            axes: .init(width: SIMD3(1, 0, 0), lateral: SIMD3(0, 0, 1), depth: SIMD3(0, 1, 0)),
                            columns: columns, rows: rows, mmPerPixel: mmPerPixel,
                            owner: owners.flatMap { $0 },
                            insideBody: inside?.flatMap { $0 } ?? Array(repeating: true, count: columns * rows),
                            line: lines?.flatMap { $0 } ?? Array(repeating: -1, count: columns * rows),
                            overlapResolvedCount: 0, unpairedCrossingCount: 0, stats: [], computeMilliseconds: 0)
    }
}
