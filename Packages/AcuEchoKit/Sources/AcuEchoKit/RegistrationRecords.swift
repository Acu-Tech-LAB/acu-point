import Foundation

public enum RegistrationStatus: String, Codable, CaseIterable, Sendable {
    case candidate, accepted, rejected
}

public enum RegistrationMetricRole: String, Codable, CaseIterable, Sendable {
    case fitAnchor = "fit_anchor"
    case heldOut
}

public struct RegistrationCoordinateFrame: Codable, Hashable, Sendable {
    public let sourceID: String
    public let sourceVersion: String
    public let units: String
    public let description: String

    public init(sourceID: String, sourceVersion: String, units: String, description: String) {
        self.sourceID = sourceID
        self.sourceVersion = sourceVersion
        self.units = units
        self.description = description
    }
}

public struct RegistrationStructureMetric: Codable, Hashable, Sendable {
    public let structureID: String
    public let role: RegistrationMetricRole
    public let medianSourceToTargetMM: Double
    public let p95SourceToTargetMM: Double
    public let medianTargetToSourceMM: Double
    public let p95TargetToSourceMM: Double

    public init(
        structureID: String,
        role: RegistrationMetricRole,
        medianSourceToTargetMM: Double,
        p95SourceToTargetMM: Double,
        medianTargetToSourceMM: Double,
        p95TargetToSourceMM: Double
    ) {
        self.structureID = structureID
        self.role = role
        self.medianSourceToTargetMM = medianSourceToTargetMM
        self.p95SourceToTargetMM = p95SourceToTargetMM
        self.medianTargetToSourceMM = medianTargetToSourceMM
        self.p95TargetToSourceMM = p95TargetToSourceMM
    }
}

/// A registration proposal with explicit review state. Candidate matrices are never runtime transforms.
public struct RegistrationRecord: Codable, Identifiable, Sendable {
    public let id: String
    public let status: RegistrationStatus
    public let sourceFrame: RegistrationCoordinateFrame
    public let targetFrame: RegistrationCoordinateFrame
    /// Row-major 3×3 rotation; applied to row-vector coordinates: p' = p * R + t.
    public let sourceToTargetRotationRowMajor: [Double]
    public let sourceToTargetTranslationMM: [Double]
    public let anchorStructureIDs: [String]
    public let structureMetrics: [RegistrationStructureMetric]
    public let acceptedRegionIDs: [String]
    public let evidencePath: String
    public let evidenceSHA256: String
    public let method: String
    public let statusNotes: [String]
    public let limitations: [String]
    public let reviewRecordIDs: [String]

    public init(
        id: String,
        status: RegistrationStatus,
        sourceFrame: RegistrationCoordinateFrame,
        targetFrame: RegistrationCoordinateFrame,
        sourceToTargetRotationRowMajor: [Double],
        sourceToTargetTranslationMM: [Double],
        anchorStructureIDs: [String],
        structureMetrics: [RegistrationStructureMetric],
        acceptedRegionIDs: [String] = [],
        evidencePath: String,
        evidenceSHA256: String,
        method: String,
        statusNotes: [String],
        limitations: [String],
        reviewRecordIDs: [String] = []
    ) {
        self.id = id
        self.status = status
        self.sourceFrame = sourceFrame
        self.targetFrame = targetFrame
        self.sourceToTargetRotationRowMajor = sourceToTargetRotationRowMajor
        self.sourceToTargetTranslationMM = sourceToTargetTranslationMM
        self.anchorStructureIDs = anchorStructureIDs
        self.structureMetrics = structureMetrics
        self.acceptedRegionIDs = acceptedRegionIDs
        self.evidencePath = evidencePath
        self.evidenceSHA256 = evidenceSHA256
        self.method = method
        self.statusNotes = statusNotes
        self.limitations = limitations
        self.reviewRecordIDs = reviewRecordIDs
    }

    public var canApplyToRuntime: Bool {
        status == .accepted && !acceptedRegionIDs.isEmpty && !reviewRecordIDs.isEmpty && RegistrationRecordValidator.validate([self]).isEmpty
    }
}

public enum RegistrationRecordValidator {
    public static func validate(_ records: [RegistrationRecord]) -> [StructureDictionaryIssue] {
        var issues: [StructureDictionaryIssue] = []
        func issue(_ code: String, _ record: RegistrationRecord, _ message: String) {
            issues.append(.init(code: code, structureID: record.id, message: message))
        }
        let ids = records.map(\.id)
        if Set(ids).count != ids.count { issues.append(.init(code: "registration.id.duplicate", message: "Registration record IDs must be unique.")) }

        for record in records {
            let rotation = record.sourceToTargetRotationRowMajor
            let translation = record.sourceToTargetTranslationMM
            if rotation.count != 9 || !rotation.allSatisfy(\.isFinite) { issue("registration.rotation", record, "Rotation must contain nine finite row-major values."); continue }
            if translation.count != 3 || !translation.allSatisfy(\.isFinite) { issue("registration.translation", record, "Translation must contain three finite millimetre values.") }
            if record.sourceFrame.units != "mm" || record.targetFrame.units != "mm" {
                issue("registration.units", record, "Registration transforms are stored in millimetres; both frames must declare mm.")
            }
            let r = [Array(rotation[0..<3]), Array(rotation[3..<6]), Array(rotation[6..<9])]
            for i in 0..<3 {
                for j in 0..<3 {
                    let dot = zip(r[i], r[j]).reduce(0.0) { $0 + $1.0 * $1.1 }
                    let expected = i == j ? 1.0 : 0.0
                    if abs(dot - expected) > 0.001 { issue("registration.rotation_orthogonality", record, "Rotation rows must be orthonormal within 0.001."); break }
                }
            }
            let determinant = r[0][0] * (r[1][1] * r[2][2] - r[1][2] * r[2][1])
                - r[0][1] * (r[1][0] * r[2][2] - r[1][2] * r[2][0])
                + r[0][2] * (r[1][0] * r[2][1] - r[1][1] * r[2][0])
            if abs(determinant - 1) > 0.001 { issue("registration.rotation_determinant", record, "Rotation must preserve handedness and have determinant +1.") }
            if record.evidencePath.isEmpty || record.evidenceSHA256.count != 64 || !record.evidenceSHA256.allSatisfy(\.isHexDigit) {
                issue("registration.evidence", record, "Evidence path and valid SHA-256 are required.")
            }
            for metric in record.structureMetrics {
                let values = [metric.medianSourceToTargetMM, metric.p95SourceToTargetMM, metric.medianTargetToSourceMM, metric.p95TargetToSourceMM]
                if !values.allSatisfy({ $0.isFinite && $0 >= 0 }) { issue("registration.metric", record, "Registration distances must be finite and nonnegative.") }
                if metric.p95SourceToTargetMM < metric.medianSourceToTargetMM || metric.p95TargetToSourceMM < metric.medianTargetToSourceMM {
                    issue("registration.metric_percentile", record, "P95 distance must be greater than or equal to its median.")
                }
            }
            if record.status == .accepted && (record.acceptedRegionIDs.isEmpty || record.reviewRecordIDs.isEmpty) {
                issue("registration.acceptance_scope", record, "Accepted transforms need explicit regions and scoped review records.")
            }
        }
        return issues
    }
}
