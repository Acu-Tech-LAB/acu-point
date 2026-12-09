import Foundation

public enum ScanCoordinatorError: Error, Equatable, Sendable {
    case invalidPose
    case datasetIdentityChanged
    case stalePoseRevision
}

public struct ScanCoordinatorSnapshot: Sendable {
    public let pose: ProbeContactPose
    public let frame: ScanFrame?
    public let selectedStructureID: String?
}

/// Owns the pose/frame/selection revision used by all scan views.
public actor ScanCoordinator {
    private var pose: ProbeContactPose
    private var frame: ScanFrame?
    private var selectedStructureID: String?
    private var generation: UInt64 = 0

    public init(initialPose: ProbeContactPose) throws {
        guard ProbeContactPoseValidator.validate(initialPose).isEmpty else { throw ScanCoordinatorError.invalidPose }
        self.pose = initialPose
    }

    public func snapshot() -> ScanCoordinatorSnapshot {
        ScanCoordinatorSnapshot(pose: pose, frame: frame, selectedStructureID: selectedStructureID)
    }

    public func updatePose(_ next: ProbeContactPose) throws {
        guard ProbeContactPoseValidator.validate(next).isEmpty else { throw ScanCoordinatorError.invalidPose }
        guard next.datasetID == pose.datasetID,
              next.datasetVersion == pose.datasetVersion,
              next.coordinateFrameID == pose.coordinateFrameID else {
            throw ScanCoordinatorError.datasetIdentityChanged
        }
        guard next.poseRevision > pose.poseRevision else { throw ScanCoordinatorError.stalePoseRevision }
        pose = next
        frame = nil
        selectedStructureID = nil
        generation &+= 1
    }

    /// Returns false when a newer pose arrived while this frame was being computed.
    @discardableResult
    public func computeFrame(
        using build: @Sendable (ProbeContactPose) async throws -> ScanFrame
    ) async throws -> Bool {
        generation &+= 1
        let requestedGeneration = generation
        let requestedPose = pose
        let result = try await build(requestedPose)
        guard generation == requestedGeneration,
              result.probePose == requestedPose,
              result.scanFrameID == requestedPose.scanFrameID,
              result.datasetID == requestedPose.datasetID,
              result.datasetVersion == requestedPose.datasetVersion,
              result.poseRevision == requestedPose.poseRevision else { return false }
        frame = result
        selectedStructureID = nil
        return true
    }

    @discardableResult
    public func selectStructure(_ structureID: String?) -> Bool {
        guard let structureID else {
            selectedStructureID = nil
            return true
        }
        guard let frame, frame.structureIDByPixel.contains(where: { $0 == structureID }) else { return false }
        selectedStructureID = structureID
        return true
    }
}
