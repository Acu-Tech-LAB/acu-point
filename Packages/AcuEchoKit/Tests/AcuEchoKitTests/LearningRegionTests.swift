import Testing
@testable import AcuEchoKit

struct LearningRegionTests {
    private func point(_ code: String, _ z: Double, side: String = "right", source: String = "arm") -> LearningRegionPoint {
        .init(locationID: "\(code):\(side)", code: code, side: side, sourceRegion: source, positionMM: SIMD3(-250, -90, z))
    }
    private var arm: [LearningRegionPoint] {
        [point("LI1", 680), point("LI4", 760), point("LI5", 800), point("LU9", 808), point("LI6", 860),
         point("LI10", 960), point("LI11", 1040), point("LU5", 1030), point("LI14", 1200),
         point("LI15", 1320, source: "shoulder"), point("GB21", 1350, source: "shoulder"),
         point("LI5", 800, side: "left"), point("LI11", 1040, side: "left")]
    }
    private func region(_ id: String) throws -> LearningRegion {
        try #require(LearningRegion.all.first { $0.id == id })
    }

    @Test func wristToElbowKeepsBoundaryPointsOfOneSideOnly() throws {
        let resolved = try #require(ResolvedLearningRegion.resolve(try region("wrist_elbow"), side: "right", points: arm))
        #expect(resolved.codes == ["LI5", "LU9", "LI6", "LI10", "LI11", "LU5"])
        #expect(resolved.locationIDs.allSatisfy { $0.hasSuffix(":right") })
    }

    @Test func overlappingRangesShareTheForearm() throws {
        let distal = try #require(ResolvedLearningRegion.resolve(try region("fingertip_forearm"), side: "right", points: arm))
        let middle = try #require(ResolvedLearningRegion.resolve(try region("wrist_elbow"), side: "right", points: arm))
        #expect(distal.codes.contains("LI6") && middle.codes.contains("LI6"))
        #expect(distal.codes.contains("LI1") && !middle.codes.contains("LI1"))
    }

    @Test func extraCodeJoinsTheArmButOtherShoulderPointsDoNot() throws {
        let resolved = try #require(ResolvedLearningRegion.resolve(try region("elbow_shoulder"), side: "right", points: arm))
        #expect(resolved.codes.contains("LI15"))
        #expect(!resolved.codes.contains("GB21"))
    }

    @Test func missingAnchorIsNotGuessed() throws {
        let withoutWrist = arm.filter { !["LI5", "LU9"].contains($0.code) }
        #expect(ResolvedLearningRegion.resolve(try region("wrist_elbow"), side: "right", points: withoutWrist) == nil)
    }

    @Test func sideRequirementMatchesTheRegionKind() throws {
        #expect(ResolvedLearningRegion.resolve(try region("wrist_elbow"), side: nil, points: arm) == nil)
        #expect(ResolvedLearningRegion.resolve(try region("head_neck"), side: "right", points: [point("GV20", 1600, source: "head")]) == nil)
    }

    @Test func trunkRangeSplitsAtItsAnchorAndKeepsBothSides() throws {
        let trunk = [point("CV15", 1200, side: "midline", source: "abdomen"), point("ST18", 1250, side: "left", source: "abdomen"),
                     point("ST18", 1250, side: "right", source: "abdomen"), point("ST25", 1000, side: "right", source: "abdomen")]
        let chest = try #require(ResolvedLearningRegion.resolve(try region("chest"), side: nil, points: trunk))
        #expect(chest.locationIDs == ["CV15:midline", "ST18:left", "ST18:right"])
        let abdomen = try #require(ResolvedLearningRegion.resolve(try region("abdomen"), side: nil, points: trunk))
        #expect(abdomen.codes == ["CV15", "ST25"])
    }
}
