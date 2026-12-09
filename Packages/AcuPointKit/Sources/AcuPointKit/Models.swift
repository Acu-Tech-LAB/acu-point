import Foundation

public struct Point3DMM: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var values: [Double] { [x, y, z] }
}

public enum ReviewStatus: String, Codable, CaseIterable, Sendable {
    case unreviewed
    case draft
    case reviewed
    case rejected
}

public enum Laterality: String, Codable, CaseIterable, Sendable {
    case right, left, midline, bilateral, unspecified
}

public struct DataProvenance: Codable, Equatable, Sendable {
    public var sourceURL: String
    public var author: String
    public var version: String
    public var file: String
    public var license: String
    public var retrievedAt: String

    public init(sourceURL: String, author: String, version: String, file: String, license: String, retrievedAt: String) {
        self.sourceURL = sourceURL; self.author = author; self.version = version
        self.file = file; self.license = license; self.retrievedAt = retrievedAt
    }
}

/// Stable catalog metadata. Position is intentionally separate so a name/code can exist
/// without pretending that its placement on this anatomy mesh has been verified.
public struct AcupointDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var internationalCode: String
    public var nameJA: String
    public var nameEN: String
    public var meridianID: String
    public var laterality: Laterality
    public var bodyRegion: String
    public var provenance: DataProvenance
    public var reviewStatus: ReviewStatus

    public init(id: String, internationalCode: String, nameJA: String, nameEN: String, meridianID: String,
                laterality: Laterality, bodyRegion: String, provenance: DataProvenance,
                reviewStatus: ReviewStatus = .unreviewed) {
        self.id = id; self.internationalCode = internationalCode; self.nameJA = nameJA; self.nameEN = nameEN
        self.meridianID = meridianID; self.laterality = laterality; self.bodyRegion = bodyRegion
        self.provenance = provenance; self.reviewStatus = reviewStatus
    }
}

public struct SurfaceAttachment: Codable, Equatable, Sendable {
    public var meshID: String
    /// Mesh pack version or SHA-256. The runtime must verify it before reusing triangleIndex.
    public var meshVersionOrHash: String
    public var triangleIndex: Int
    public var barycentric: [Double]
    public var normalOffsetMM: Double
    public var coordinateTransformID: String
    public var precisionMM: Double?
    public var calibrationStatus: ReviewStatus

    public init(meshID: String, meshVersionOrHash: String, triangleIndex: Int, barycentric: [Double],
                normalOffsetMM: Double = 0, coordinateTransformID: String,
                precisionMM: Double? = nil, calibrationStatus: ReviewStatus = .unreviewed) {
        self.meshID = meshID; self.meshVersionOrHash = meshVersionOrHash; self.triangleIndex = triangleIndex
        self.barycentric = barycentric; self.normalOffsetMM = normalOffsetMM
        self.coordinateTransformID = coordinateTransformID; self.precisionMM = precisionMM
        self.calibrationStatus = calibrationStatus
    }
}

public struct AcupointOverride: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var positionMM: Point3DMM?
    public var surfaceAttachment: SurfaceAttachment?
    public var reviewStatus: ReviewStatus
    public var updatedAt: String

    public init(id: String, positionMM: Point3DMM? = nil, surfaceAttachment: SurfaceAttachment? = nil,
                reviewStatus: ReviewStatus = .unreviewed, updatedAt: String) {
        self.id = id; self.positionMM = positionMM; self.surfaceAttachment = surfaceAttachment
        self.reviewStatus = reviewStatus; self.updatedAt = updatedAt
    }
}

public struct TreatmentPoint: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var category: String
    public var notes: String
    public var createdAt: String
    public var updatedAt: String
    public var positionMM: Point3DMM?
    public var surfaceAttachment: SurfaceAttachment?
    public var customAttributes: [String: String]
    public var reviewStatus: ReviewStatus
    public var provenance: DataProvenance

    public init(id: UUID = UUID(), name: String, category: String = "独自ポイント", notes: String = "",
                createdAt: String, updatedAt: String, positionMM: Point3DMM? = nil,
                surfaceAttachment: SurfaceAttachment? = nil, customAttributes: [String: String] = [:],
                reviewStatus: ReviewStatus = .unreviewed, provenance: DataProvenance) {
        self.id = id; self.name = name; self.category = category; self.notes = notes
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.positionMM = positionMM
        self.surfaceAttachment = surfaceAttachment; self.customAttributes = customAttributes
        self.reviewStatus = reviewStatus; self.provenance = provenance
    }
}

public struct MeridianDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var nameJA: String
    public var nameEN: String
    public var orderedAcupointIDs: [String]
    public var surfacePath: [SurfaceAttachment]
    public var provenance: DataProvenance
    public var reviewStatus: ReviewStatus

    public init(id: String, nameJA: String, nameEN: String, orderedAcupointIDs: [String],
                surfacePath: [SurfaceAttachment] = [], provenance: DataProvenance,
                reviewStatus: ReviewStatus = .unreviewed) {
        self.id = id; self.nameJA = nameJA; self.nameEN = nameEN
        self.orderedAcupointIDs = orderedAcupointIDs; self.surfacePath = surfacePath
        self.provenance = provenance; self.reviewStatus = reviewStatus
    }
}

public struct AcuPointArchiveMetadata: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var datasetId: String
    public var coordinateSystemId: String
    public var anatomyPackId: String
    public var anatomyMeshHash: String
    public var registrationId: String
    public var source: String
    public var license: String
    public var revision: Int
    public var updatedAt: String
    public var reviewStatus: ReviewStatus

    public init(schemaVersion: Int = 1, datasetId: String = "acupoints-local-v1",
                coordinateSystemId: String = "bodyparts3d_obj_mm", anatomyPackId: String = "unbound",
                anatomyMeshHash: String = "unbound", registrationId: String = "unbound",
                source: String = "user-created", license: String = "user-authored",
                revision: Int = 0, updatedAt: String, reviewStatus: ReviewStatus = .unreviewed) {
        self.schemaVersion = schemaVersion; self.datasetId = datasetId; self.coordinateSystemId = coordinateSystemId
        self.anatomyPackId = anatomyPackId; self.anatomyMeshHash = anatomyMeshHash
        self.registrationId = registrationId; self.source = source; self.license = license
        self.revision = revision; self.updatedAt = updatedAt; self.reviewStatus = reviewStatus
    }
}

/// JSON interchange envelope. Standard catalog records are included for round-trip context,
/// but AcupointRepository never persists imported catalog rows as master data.
public struct AcuPointArchive: Codable, Equatable, Sendable {
    public var metadata: AcuPointArchiveMetadata
    public var standardCatalog: [AcupointDefinition]
    public var overrides: [AcupointOverride]
    public var treatmentPoints: [TreatmentPoint]
    public var meridians: [MeridianDefinition]

    public init(metadata: AcuPointArchiveMetadata, standardCatalog: [AcupointDefinition] = [],
                overrides: [AcupointOverride] = [], treatmentPoints: [TreatmentPoint] = [],
                meridians: [MeridianDefinition] = []) {
        self.metadata = metadata; self.standardCatalog = standardCatalog; self.overrides = overrides
        self.treatmentPoints = treatmentPoints; self.meridians = meridians
    }
}
