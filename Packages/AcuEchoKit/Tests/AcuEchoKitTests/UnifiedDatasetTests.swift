import Foundation
import Testing
@testable import AcuEchoKit

private let packDirectory: URL = {
    // Tests/AcuEchoCoreTests/<file> -> repo root is four levels up from this file's directory.
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url.appendingPathComponent("Content/Models/UnifiedAnatomyDataset")
}()

@Suite struct UnifiedDatasetTests {
    @Test func realPackLoadsWithBothSourcesAndSkin() throws {
        let dataset = try UnifiedDatasetLoader.load(directory: packDirectory)
        #expect(dataset.contributingSourceIDs == ["bodyparts3d", "z_anatomy"])
        #expect(dataset.contactSurface.triangles.count > 200_000)
        #expect(dataset.sectionMeshes.count == 9)
    }

    @Test func initialPoseTouchesRealSkinAndCutsRealStructures() throws {
        let dataset = try UnifiedDatasetLoader.load(directory: packDirectory)
        let pose = try ScanPoseFactory.initialPose(dataset: dataset)
        #expect(ProbeContactPoseValidator.validate(pose).isEmpty)
        let result = try ScanPipeline.compute(dataset: dataset, pose: pose)
        let counts = Dictionary(grouping: result.frame.structureIDByPixel.compactMap { $0 }, by: { $0 }).mapValues(\.count)
        print("POSE contact", pose.contactPointMM, "depth", pose.depthAxis, "width", pose.widthAxis)
        print("SEGMENTS", result.segmentCount, "contours", result.geometry.contours.map { "\($0.structureID):\($0.state.rawValue):\($0.points.count)" })
        print("FILL issues", result.geometry.fillIssues.map { "\($0.structureID):\($0.code.rawValue)" })
        print("PIXELS", counts.sorted { $0.key < $1.key }, "sources", result.contributingSourceIDs)
        #expect(result.segmentCount > 0)
    }

    @Test func movingAlongSkinRecomputesFrameWithNewRevisionAndKeepsContact() throws {
        let dataset = try UnifiedDatasetLoader.load(directory: packDirectory)
        let start = try ScanPoseFactory.initialPose(dataset: dataset)
        let startFrame = try ScanPipeline.compute(dataset: dataset, pose: start).frame
        let moved = try #require(ScanPoseFactory.moved(dataset: dataset, from: start, deltaMM: SIMD3(0, 0, 40), revision: 2))
        #expect(ProbeContactPoseValidator.validate(moved).isEmpty)
        #expect(moved.poseRevision == 2)
        #expect(abs(moved.contactPointMM[2] - start.contactPointMM[2] - 40) < 5)
        let movedFrame = try ScanPipeline.compute(dataset: dataset, pose: moved).frame
        #expect(movedFrame.structureIDByPixel != startFrame.structureIDByPixel)
        #expect(movedFrame.poseRevision == 2)

        let longAxis = try #require(ScanPoseFactory.reorient(dataset: dataset, from: start, widthAxis: SIMD3(0, 0, 1), revision: 3))
        #expect(abs(longAxis.widthAxis[2]) > 0.9)
        let longFrame = try ScanPipeline.compute(dataset: dataset, pose: longAxis).frame
        let ids = Set(longFrame.structureIDByPixel.compactMap { $0 })
        print("LONGAXIS structures", ids.sorted())
        #expect(ids.contains("fma-24477"))
    }
}
