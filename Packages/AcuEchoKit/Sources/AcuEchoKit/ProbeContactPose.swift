import Foundation

public enum ProbeContactState: String, Codable, CaseIterable, Sendable {
    case contacted, nonContact, outsideSurface, missingSurface
}

/// Physical scan pose; all views and section calculations should use the same revision.
public struct ProbeContactPose: Codable, Equatable, Sendable {
    public let datasetID: String
    public let datasetVersion: String
    public let coordinateFrameID: String
    public let contactSurfaceStructureID: String?
    public let contactState: ProbeContactState
    public let contactPointMM: [Double]
    public let widthAxis: [Double]
    public let lateralAxis: [Double]
    public let depthAxis: [Double]
    public let apertureWidthMM: Double
    public let scanDepthMM: Double
    public let poseRevision: Int
    public let scanFrameID: String

    public init(
        datasetID: String,
        datasetVersion: String,
        coordinateFrameID: String,
        contactSurfaceStructureID: String?,
        contactState: ProbeContactState,
        contactPointMM: [Double],
        widthAxis: [Double],
        lateralAxis: [Double],
        depthAxis: [Double],
        apertureWidthMM: Double,
        scanDepthMM: Double,
        poseRevision: Int,
        scanFrameID: String
    ) {
        self.datasetID = datasetID
        self.datasetVersion = datasetVersion
        self.coordinateFrameID = coordinateFrameID
        self.contactSurfaceStructureID = contactSurfaceStructureID
        self.contactState = contactState
        self.contactPointMM = contactPointMM
        self.widthAxis = widthAxis
        self.lateralAxis = lateralAxis
        self.depthAxis = depthAxis
        self.apertureWidthMM = apertureWidthMM
        self.scanDepthMM = scanDepthMM
        self.poseRevision = poseRevision
        self.scanFrameID = scanFrameID
    }
}

public enum ProbeContactPoseValidator {
    public static func validate(_ pose: ProbeContactPose) -> [StructureDictionaryIssue] {
        var issues: [StructureDictionaryIssue] = []
        func issue(_ code: String, _ message: String) { issues.append(.init(code: code, message: message)) }
        if pose.datasetID.isEmpty || pose.datasetVersion.isEmpty || pose.coordinateFrameID.isEmpty || pose.scanFrameID.isEmpty {
            issue("pose.identity", "Dataset, version, coordinate frame, and scan frame IDs are required.")
        }
        if pose.poseRevision < 0 { issue("pose.revision", "Pose revision must be nonnegative.") }
        if pose.contactState == .contacted && (pose.contactSurfaceStructureID?.isEmpty != false) {
            issue("pose.surface", "A contacted pose must identify the contact surface structure.")
        }
        if pose.contactPointMM.count != 3 || !pose.contactPointMM.allSatisfy(\.isFinite) {
            issue("pose.contact_point", "Contact point must contain three finite millimetre values.")
        }
        let axes = [pose.widthAxis, pose.lateralAxis, pose.depthAxis]
        if axes.contains(where: { $0.count != 3 || !$0.allSatisfy(\.isFinite) }) {
            issue("pose.axes", "Width, lateral, and depth axes must contain three finite components each.")
        } else {
            let u = SIMD3(axes[0][0], axes[0][1], axes[0][2])
            let v = SIMD3(axes[1][0], axes[1][1], axes[1][2])
            let d = SIMD3(axes[2][0], axes[2][1], axes[2][2])
            if [u, v, d].contains(where: { abs(sqrt(dot($0, $0)) - 1) > 0.001 }) {
                issue("pose.axes_unit", "Pose axes must be normalized unit vectors.")
            }
            if abs(dot(u, v)) > 0.001 || abs(dot(u, d)) > 0.001 || abs(dot(v, d)) > 0.001 {
                issue("pose.axes_orthogonal", "Pose axes must be mutually orthogonal.")
            }
            let rightHanded = dot(cross(u, v), d)
            if abs(rightHanded - 1) > 0.001 { issue("pose.axes_handedness", "width × lateral must agree with the depth axis (right-handed frame).") }
        }
        if !pose.apertureWidthMM.isFinite || pose.apertureWidthMM <= 0 { issue("pose.aperture_width", "Aperture width must be positive and finite in millimetres.") }
        if !pose.scanDepthMM.isFinite || pose.scanDepthMM <= 0 { issue("pose.scan_depth", "Scan depth must be positive and finite in millimetres.") }
        return issues
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
