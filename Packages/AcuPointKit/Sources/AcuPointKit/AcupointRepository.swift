import Foundation

public enum AcupointRepositoryError: Error, Equatable {
    case invalidArchive([ArchiveIssue])
    case incompatibleAnatomy(expectedPack: String, actualPack: String, expectedHash: String, actualHash: String,
                             expectedRegistration: String, actualRegistration: String)
    case duplicateDefinition(String)
    case unknownDefinition(String)
    case unknownTreatmentPoint(UUID)
}

/// Actor-isolated offline storage. The bundled standard catalog is injected at initialization
/// and is never written back; user edits live in overrides and custom treatment points.
public actor AcupointRepository {
    public let standardCatalog: [AcupointDefinition]
    private let fileURL: URL
    private var archive: AcuPointArchive

    public init(fileURL: URL, standardCatalog: [AcupointDefinition] = [], metadata: AcuPointArchiveMetadata) throws {
        self.fileURL = fileURL
        self.standardCatalog = standardCatalog
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let loaded = try JSONDecoder().decode(AcuPointArchive.self, from: Data(contentsOf: fileURL))
            let issues = AcuPointArchiveValidator.validate(loaded)
            guard issues.isEmpty else { throw AcupointRepositoryError.invalidArchive(issues) }
            self.archive = AcuPointArchive(metadata: loaded.metadata, standardCatalog: standardCatalog,
                                           overrides: loaded.overrides, treatmentPoints: loaded.treatmentPoints,
                                           meridians: loaded.meridians)
        } else {
            self.archive = AcuPointArchive(metadata: metadata, standardCatalog: standardCatalog)
            try Self.write(self.archive, to: fileURL)
        }
    }

    public func currentArchive() -> AcuPointArchive { archive }

    public func upsertOverride(_ value: AcupointOverride) throws {
        guard standardCatalog.contains(where: { $0.id == value.id }) else { throw AcupointRepositoryError.unknownDefinition(value.id) }
        if let i = archive.overrides.firstIndex(where: { $0.id == value.id }) { archive.overrides[i] = value }
        else { archive.overrides.append(value) }
        try commit()
    }

    public func upsertTreatmentPoint(_ value: TreatmentPoint) throws {
        if let i = archive.treatmentPoints.firstIndex(where: { $0.id == value.id }) { archive.treatmentPoints[i] = value }
        else { archive.treatmentPoints.append(value) }
        try commit()
    }

    public func deleteTreatmentPoint(id: UUID) throws {
        guard archive.treatmentPoints.contains(where: { $0.id == id }) else { throw AcupointRepositoryError.unknownTreatmentPoint(id) }
        archive.treatmentPoints.removeAll { $0.id == id }
        try commit()
    }

    public func upsertMeridian(_ value: MeridianDefinition) throws {
        if let i = archive.meridians.firstIndex(where: { $0.id == value.id }) { archive.meridians[i] = value }
        else { archive.meridians.append(value) }
        try commit()
    }

    public func exportJSON(prettyPrinted: Bool = true) throws -> Data {
        try JSONEncoder.acuPointEncoder(prettyPrinted: prettyPrinted).encode(archive)
    }

    /// Import replaces only user-authored edits. Catalog rows remain the injected read-only master.
    public func importJSON(_ data: Data) throws {
        let incoming = try JSONDecoder().decode(AcuPointArchive.self, from: data)
        let issues = AcuPointArchiveValidator.validate(incoming)
        guard issues.isEmpty else { throw AcupointRepositoryError.invalidArchive(issues) }
        let expectedPack = archive.metadata.anatomyPackId, actualPack = incoming.metadata.anatomyPackId
        let expectedHash = archive.metadata.anatomyMeshHash, actualHash = incoming.metadata.anatomyMeshHash
        let expectedRegistration = archive.metadata.registrationId, actualRegistration = incoming.metadata.registrationId
        guard expectedPack == actualPack, expectedHash == actualHash, expectedRegistration == actualRegistration else {
            throw AcupointRepositoryError.incompatibleAnatomy(expectedPack: expectedPack, actualPack: actualPack,
                expectedHash: expectedHash, actualHash: actualHash,
                expectedRegistration: expectedRegistration, actualRegistration: actualRegistration)
        }
        let incomingIDs = Set(incoming.standardCatalog.map(\.id))
        let localIDs = Set(standardCatalog.map(\.id))
        guard incomingIDs == localIDs else {
            throw AcupointRepositoryError.invalidArchive([.init(code: "catalog.mismatch", path: "standardCatalog", message: "標準カタログのIDが現在の読み取り専用データと一致しません。")])
        }
        archive.overrides = incoming.overrides
        archive.treatmentPoints = incoming.treatmentPoints
        archive.meridians = incoming.meridians
        archive.metadata.revision = max(archive.metadata.revision, incoming.metadata.revision) + 1
        archive.metadata.updatedAt = ISO8601DateFormatter().string(from: Date())
        try commit()
    }

    private func commit() throws {
        archive.metadata.revision += 1
        archive.metadata.updatedAt = ISO8601DateFormatter().string(from: Date())
        let issues = AcuPointArchiveValidator.validate(archive)
        guard issues.isEmpty else { throw AcupointRepositoryError.invalidArchive(issues) }
        try Self.write(archive, to: fileURL)
    }

    private static func write(_ archive: AcuPointArchive, to url: URL) throws {
        let issues = AcuPointArchiveValidator.validate(archive)
        guard issues.isEmpty else { throw AcupointRepositoryError.invalidArchive(issues) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.acuPointEncoder(prettyPrinted: true).encode(archive).write(to: url, options: .atomic)
    }
}

private extension JSONEncoder {
    static func acuPointEncoder(prettyPrinted: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
