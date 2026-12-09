import Foundation

/// Tissue meaning is curated independently from source names and collection membership.
public enum AnatomyTissueKind: String, Codable, CaseIterable, Sendable {
    case muscle, nerve, artery, vein, bone, skin, fascia, tendon, ligament, organ
    case other, unknown
}

public enum StructureLaterality: String, Codable, CaseIterable, Sendable {
    case left, right, midline, bilateral, unspecified
}

public enum AnatomyGeometryKind: String, Codable, CaseIterable, Sendable {
    case solid, sheet
    case tubeSurface = "tube_surface"
    case centerline, landmark, group, unknown
}

public enum StructureIntegrationState: String, Codable, CaseIterable, Sendable {
    case unreviewed, candidate
    case confirmedCorrespondence = "confirmed_correspondence"
    case primaryGeometry = "primary_geometry"
    case supplementalGeometry = "supplemental_geometry"
    case sourceOnly = "source_only"
    case conflict, excluded
}

public enum StructureNameStatus: String, Codable, CaseIterable, Sendable {
    case sourceVerbatim = "source_verbatim"
    case tentativeTranslation = "tentative_translation"
    case reviewedTranslation = "reviewed_translation"
}

public enum SourceRelationshipKind: String, Codable, CaseIterable, Sendable {
    case isA = "is_a"
    case partOf = "part_of"
}

/// Source taxonomy edges stay typed so an IS-A edge is never mistaken for a PART-OF edge.
public struct StructureSourceRelationship: Codable, Hashable, Sendable {
    public let sourceID: String
    public let kind: SourceRelationshipKind
    public let targetStructureID: String

    public init(sourceID: String, kind: SourceRelationshipKind, targetStructureID: String) {
        self.sourceID = sourceID
        self.kind = kind
        self.targetStructureID = targetStructureID
    }
}

public struct StructureName: Codable, Hashable, Sendable {
    /// BCP-47 language tag, for example `en` or `ja`.
    public let languageCode: String
    public let value: String
    public let status: StructureNameStatus
    public let sourceReferenceID: String?

    public init(languageCode: String, value: String, status: StructureNameStatus, sourceReferenceID: String? = nil) {
        self.languageCode = languageCode
        self.value = value
        self.status = status
        self.sourceReferenceID = sourceReferenceID
    }
}

/// A pointer back to an immutable source object or source concept.
public struct StructureSourceReference: Codable, Hashable, Sendable {
    public let sourceID: String
    public let sourceAssetID: String
    public let sourceObjectName: String?
    public let sourceDataName: String?
    public let collectionPaths: [String]
    /// Only populated when the source mapping explicitly provides an FMA identifier.
    public let fmaConceptID: String?
    public let sourceSHA256: String?
    public let geometryKind: AnatomyGeometryKind
    public let sourceRole: String?
    public let volumeEligible: Bool?
    public let sourceUnits: String?
    public let transformID: String?

    public init(
        sourceID: String,
        sourceAssetID: String,
        sourceObjectName: String? = nil,
        sourceDataName: String? = nil,
        collectionPaths: [String] = [],
        fmaConceptID: String? = nil,
        sourceSHA256: String? = nil,
        geometryKind: AnatomyGeometryKind,
        sourceRole: String? = nil,
        volumeEligible: Bool? = nil,
        sourceUnits: String? = nil,
        transformID: String? = nil
    ) {
        self.sourceID = sourceID
        self.sourceAssetID = sourceAssetID
        self.sourceObjectName = sourceObjectName
        self.sourceDataName = sourceDataName
        self.collectionPaths = collectionPaths
        self.fmaConceptID = fmaConceptID
        self.sourceSHA256 = sourceSHA256
        self.geometryKind = geometryKind
        self.sourceRole = sourceRole
        self.volumeEligible = volumeEligible
        self.sourceUnits = sourceUnits
        self.transformID = transformID
    }
}

/// Measured geometry facts. Nil means not measured; it must not be read as a pass.
public struct StructureQuality: Codable, Hashable, Sendable {
    public let isClosed: Bool?
    public let boundaryEdgeCount: Int?
    public let nonManifoldEdgeCount: Int?
    public let minimumFeatureMM: Double?
    public let registrationResidualP95MM: Double?
    public let wasRepaired: Bool
    public let hasInferredGeometry: Bool

    public init(
        isClosed: Bool? = nil,
        boundaryEdgeCount: Int? = nil,
        nonManifoldEdgeCount: Int? = nil,
        minimumFeatureMM: Double? = nil,
        registrationResidualP95MM: Double? = nil,
        wasRepaired: Bool = false,
        hasInferredGeometry: Bool = false
    ) {
        self.isClosed = isClosed
        self.boundaryEdgeCount = boundaryEdgeCount
        self.nonManifoldEdgeCount = nonManifoldEdgeCount
        self.minimumFeatureMM = minimumFeatureMM
        self.registrationResidualP95MM = registrationResidualP95MM
        self.wasRepaired = wasRepaired
        self.hasInferredGeometry = hasInferredGeometry
    }
}

/// Stable app identity and provenance for one anatomical concept, independent of either source's labels.
public struct StructureRecord: Codable, Identifiable, Sendable {
    public let id: String
    public let names: [StructureName]
    public let aliases: [String]
    public let tissueKind: AnatomyTissueKind
    public let laterality: StructureLaterality
    public let regionIDs: [String]
    public let parentIDs: [String]
    public let includedStructureIDs: [String]
    public let sourceRelationships: [StructureSourceRelationship]
    public let geometryKind: AnatomyGeometryKind
    public let sourceLineage: [StructureSourceReference]
    public let integrationState: StructureIntegrationState
    public let quality: StructureQuality

    public init(
        id: String,
        names: [StructureName],
        aliases: [String] = [],
        tissueKind: AnatomyTissueKind = .unknown,
        laterality: StructureLaterality = .unspecified,
        regionIDs: [String] = [],
        parentIDs: [String] = [],
        includedStructureIDs: [String] = [],
        sourceRelationships: [StructureSourceRelationship] = [],
        geometryKind: AnatomyGeometryKind,
        sourceLineage: [StructureSourceReference] = [],
        integrationState: StructureIntegrationState = .unreviewed,
        quality: StructureQuality = .init()
    ) {
        self.id = id
        self.names = names
        self.aliases = aliases
        self.tissueKind = tissueKind
        self.laterality = laterality
        self.regionIDs = regionIDs
        self.parentIDs = parentIDs
        self.includedStructureIDs = includedStructureIDs
        self.sourceRelationships = sourceRelationships
        self.geometryKind = geometryKind
        self.sourceLineage = sourceLineage
        self.integrationState = integrationState
        self.quality = quality
    }
}

public struct StructureDictionary: Codable, Sendable {
    public let schemaVersion: Int
    public let dictionaryID: String
    public let sourceCatalog: String
    public let sourceCatalogSHA256: String
    public let sourceLockVerified: Bool
    public let additionalSources: [StructureDictionarySource]
    public let recordCount: Int
    public let records: [StructureRecord]
    public let limitations: [String]

    public init(
        schemaVersion: Int = 1,
        dictionaryID: String,
        sourceCatalog: String,
        sourceCatalogSHA256: String,
        sourceLockVerified: Bool,
        additionalSources: [StructureDictionarySource] = [],
        recordCount: Int,
        records: [StructureRecord],
        limitations: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.dictionaryID = dictionaryID
        self.sourceCatalog = sourceCatalog
        self.sourceCatalogSHA256 = sourceCatalogSHA256
        self.sourceLockVerified = sourceLockVerified
        self.additionalSources = additionalSources
        self.recordCount = recordCount
        self.records = records
        self.limitations = limitations
    }

    public static func load(from url: URL) throws -> StructureDictionary {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

public struct StructureDictionarySource: Codable, Sendable {
    public let sourceID: String
    public let sourceVersion: String
    public let inventoryPath: String
    public let inventorySHA256: String
    public let sourceArchiveSHA256: String
    public let sourceAssetSHA256: String
    public let sourceLockVerified: Bool

    public init(sourceID: String, sourceVersion: String, inventoryPath: String, inventorySHA256: String, sourceArchiveSHA256: String, sourceAssetSHA256: String, sourceLockVerified: Bool) {
        self.sourceID = sourceID
        self.sourceVersion = sourceVersion
        self.inventoryPath = inventoryPath
        self.inventorySHA256 = inventorySHA256
        self.sourceArchiveSHA256 = sourceArchiveSHA256
        self.sourceAssetSHA256 = sourceAssetSHA256
        self.sourceLockVerified = sourceLockVerified
    }
}

public struct StructureDictionaryIssue: Equatable, Sendable, CustomStringConvertible {
    public let code: String
    public let structureID: String?
    public let message: String
    public var description: String { "\(code): \(message)" }

    public init(code: String, structureID: String? = nil, message: String) {
        self.code = code
        self.structureID = structureID
        self.message = message
    }
}

public enum StructureDictionaryValidator {
    public static func validate(_ dictionary: StructureDictionary) -> [StructureDictionaryIssue] {
        var issues = validate(dictionary.records)
        func issue(_ code: String, _ message: String) {
            issues.append(.init(code: code, message: message))
        }
        if dictionary.schemaVersion != 1 { issue("schema.version", "Unsupported structure dictionary schemaVersion \(dictionary.schemaVersion).") }
        if dictionary.dictionaryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issue("dictionary.id", "Dictionary ID must not be empty.") }
        if dictionary.sourceCatalog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issue("dictionary.source", "Source catalog path must not be empty.") }
        if !isSHA256(dictionary.sourceCatalogSHA256) { issue("dictionary.hash", "Source catalog SHA-256 must contain exactly 64 hexadecimal characters.") }
        if dictionary.recordCount != dictionary.records.count { issue("dictionary.count", "Declared record count does not match the records array.") }
        if !dictionary.sourceLockVerified { issue("dictionary.source_lock", "Source lock hashes were not verified before dictionary generation.") }
        for source in dictionary.additionalSources {
            if source.sourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || source.sourceVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issue("dictionary.additional_source_identity", "Additional source ID and version must not be empty.")
            }
            if !isSHA256(source.inventorySHA256) || !isSHA256(source.sourceArchiveSHA256) || !isSHA256(source.sourceAssetSHA256) {
                issue("dictionary.additional_source_hash", "Additional source inventory, archive, and asset hashes must be valid SHA-256 values.")
            }
            if !source.sourceLockVerified { issue("dictionary.additional_source_lock", "Additional source `\(source.sourceID)` has not been verified against its source lock.") }
        }
        return issues
    }

    public static func validate(_ records: [StructureRecord]) -> [StructureDictionaryIssue] {
        var issues: [StructureDictionaryIssue] = []
        func issue(_ code: String, _ id: String? = nil, _ message: String) {
            issues.append(.init(code: code, structureID: id, message: message))
        }

        let ids = records.map(\.id)
        let knownIDs = Set(ids)
        for (id, count) in Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +) where count > 1 {
            issue("id.duplicate", id, "StructureID must be unique.")
        }
        for record in records {
            if !Self.isStableID(record.id) { issue("id.invalid", record.id, "Use a stable lowercase identifier such as `fma-24477` or `za-tibialis-anterior-r`.") }
            if record.names.isEmpty { issue("name.missing", record.id, "At least one source or reviewed name is required.") }
            for name in record.names {
                if name.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.languageCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issue("name.empty", record.id, "Names and language codes must not be empty.")
                }
                if let ref = name.sourceReferenceID, !record.sourceLineage.contains(where: { $0.sourceID == ref || $0.sourceAssetID == ref }) {
                    issue("name.source_reference", record.id, "Name references missing source lineage `\(ref)`.")
                }
            }
            for (label, refs) in [("parent", record.parentIDs), ("included", record.includedStructureIDs)] {
                for ref in refs where !knownIDs.contains(ref) {
                    issue("reference.\(label)", record.id, "References missing StructureID `\(ref)`.")
                }
            }
            for relation in record.sourceRelationships where !knownIDs.contains(relation.targetStructureID) {
                issue("reference.source_relation", record.id, "Source taxonomy references missing StructureID `\(relation.targetStructureID)`.")
            }
            if record.parentIDs.contains(record.id) || record.includedStructureIDs.contains(record.id) {
                issue("reference.self", record.id, "A structure cannot directly contain or parent itself.")
            }
            if record.integrationState == .primaryGeometry || record.integrationState == .supplementalGeometry {
                if record.sourceLineage.isEmpty { issue("lineage.missing", record.id, "Integrated geometry requires source lineage.") }
            }
            for source in record.sourceLineage {
                if source.sourceID.isEmpty || source.sourceAssetID.isEmpty { issue("lineage.identity", record.id, "Source IDs and asset IDs must not be empty.") }
                if let hash = source.sourceSHA256, !Self.isSHA256(hash) { issue("lineage.hash", record.id, "Source SHA-256 must contain exactly 64 hexadecimal characters.") }
                if let fma = source.fmaConceptID, !Self.isFMAID(fma) { issue("lineage.fma", record.id, "FMA concept IDs must be explicit numeric identifiers, for example FMA24477.") }
            }
            for (label, value) in [("minimum feature", record.quality.minimumFeatureMM), ("registration residual", record.quality.registrationResidualP95MM)] {
                if let value, !value.isFinite || value < 0 { issue("quality.\(label.replacingOccurrences(of: " ", with: "_"))", record.id, "\(label) must be finite and nonnegative.") }
            }
            for (label, value) in [("boundary", record.quality.boundaryEdgeCount), ("non-manifold", record.quality.nonManifoldEdgeCount)] {
                if let value, value < 0 { issue("quality.\(label)", record.id, "\(label) edge count must be nonnegative.") }
            }
        }
        return issues
    }

    /// Curated lookup only. No tissue inference is performed from English substrings.
    public static func tissueKind(for structureID: String, in records: [StructureRecord]) -> AnatomyTissueKind {
        records.first(where: { $0.id == structureID })?.tissueKind ?? .unknown
    }

    private static func isStableID(_ value: String) -> Bool {
        guard let first = value.first, first.isLowercase || first.isNumber else { return false }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private static func isFMAID(_ value: String) -> Bool {
        value.hasPrefix("FMA") && value.dropFirst(3).allSatisfy(\.isNumber) && value.count > 3
    }

    fileprivate static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }
}

/// Gate for shapes selected into a release anatomy pack; source-only catalogs should fail this gate.
public enum StructureReleaseValidator {
    public static func validate(_ records: [StructureRecord]) -> [StructureDictionaryIssue] {
        var issues = StructureDictionaryValidator.validate(records)
        func issue(_ code: String, _ record: StructureRecord, _ message: String) {
            issues.append(.init(code: code, structureID: record.id, message: message))
        }

        for record in records {
            guard record.integrationState == .primaryGeometry || record.integrationState == .supplementalGeometry else {
                issue("release.integration_state", record, "Only reviewed primary or supplemental geometry may enter a release anatomy pack.")
                continue
            }
            if record.tissueKind == .unknown { issue("release.tissue_kind", record, "Release geometry needs an explicit tissue kind.") }
            if record.geometryKind == .unknown || record.geometryKind == .group { issue("release.geometry_kind", record, "Release geometry needs a measured renderable geometry kind.") }
            if record.regionIDs.isEmpty { issue("release.region", record, "Release geometry must belong to at least one reviewed body region.") }
            if record.sourceLineage.isEmpty { issue("release.lineage", record, "Release geometry needs source lineage.") }
            for source in record.sourceLineage {
                if source.volumeEligible == false { issue("release.non_volume_source", record, "Source `\(source.sourceID)` is explicitly classified as non-volume.") }
                if source.sourceSHA256 == nil || !StructureDictionaryValidator.isSHA256(source.sourceSHA256 ?? "") {
                    issue("release.source_hash", record, "Every release geometry source needs a verified SHA-256.")
                }
                if source.geometryKind == .unknown { issue("release.source_geometry", record, "Source geometry kind must be measured before inclusion.") }
            }
            if record.quality.boundaryEdgeCount == nil || record.quality.nonManifoldEdgeCount == nil || record.quality.isClosed == nil {
                issue("release.topology_unknown", record, "Release geometry needs measured closure, boundary-edge, and non-manifold-edge status.")
            }
            if let count = record.quality.nonManifoldEdgeCount, count > 0 {
                issue("release.non_manifold", record, "Release geometry contains non-manifold edges.")
            }
            if record.quality.minimumFeatureMM == nil || record.quality.minimumFeatureMM == 0 {
                issue("release.minimum_feature", record, "Minimum feature size in millimetres must be measured.")
            }
            if record.quality.registrationResidualP95MM == nil {
                issue("release.registration", record, "Region registration residual P95 must be measured.")
            }
        }
        return issues
    }
}
