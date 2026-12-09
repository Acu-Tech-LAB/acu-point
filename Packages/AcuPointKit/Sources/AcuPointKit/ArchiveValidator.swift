import Foundation

public struct ArchiveIssue: Equatable, Sendable {
    public let code: String
    public let path: String
    public let message: String
    public init(code: String, path: String, message: String) { self.code = code; self.path = path; self.message = message }
}

public enum AcuPointArchiveValidator {
    public static func validate(_ archive: AcuPointArchive) -> [ArchiveIssue] {
        var issues: [ArchiveIssue] = []
        let m = archive.metadata
        if m.schemaVersion != 1 { issues.append(.init(code: "schema.unsupported", path: "metadata.schemaVersion", message: "schemaVersion 1 のみ読み込めます。")) }
        for (key, value) in [("datasetId", m.datasetId), ("coordinateSystemId", m.coordinateSystemId),
                             ("anatomyPackId", m.anatomyPackId), ("anatomyMeshHash", m.anatomyMeshHash),
                             ("registrationId", m.registrationId), ("source", m.source), ("license", m.license),
                             ("updatedAt", m.updatedAt)] where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.init(code: "metadata.required", path: "metadata.\(key)", message: "値が必要です。未確定の場合は unbound を明示してください。"))
        }
        if m.coordinateSystemId != "bodyparts3d_obj_mm" {
            issues.append(.init(code: "coordinate.unsupported", path: "metadata.coordinateSystemId", message: "このプロジェクトは bodyparts3d_obj_mm のみ扱います。"))
        }
        if m.revision < 0 { issues.append(.init(code: "revision.invalid", path: "metadata.revision", message: "revision は0以上で指定してください。")) }

        unique(archive.standardCatalog.map(\.id), path: "standardCatalog.id", issues: &issues)
        unique(archive.standardCatalog.map(\.internationalCode), path: "standardCatalog.internationalCode", issues: &issues)
        unique(archive.overrides.map(\.id), path: "overrides.id", issues: &issues)
        unique(archive.treatmentPoints.map { $0.id.uuidString }, path: "treatmentPoints.id", issues: &issues)
        unique(archive.meridians.map(\.id), path: "meridians.id", issues: &issues)

        for (i, point) in archive.standardCatalog.enumerated() {
            let p = "standardCatalog[\(i)]"
            required(point.id, "\(p).id", &issues); required(point.internationalCode, "\(p).internationalCode", &issues)
            required(point.nameJA, "\(p).nameJA", &issues); required(point.meridianID, "\(p).meridianID", &issues)
            validate(point.provenance, path: "\(p).provenance", issues: &issues)
        }
        for (i, override) in archive.overrides.enumerated() {
            let p = "overrides[\(i)]"
            required(override.id, "\(p).id", &issues)
            if let position = override.positionMM, !position.isFinite { issues.append(.init(code: "coordinate.nonfinite", path: "\(p).positionMM", message: "座標は有限値で指定してください。")) }
            if let attachment = override.surfaceAttachment { validate(attachment, path: "\(p).surfaceAttachment", issues: &issues) }
        }
        for (i, point) in archive.treatmentPoints.enumerated() {
            let p = "treatmentPoints[\(i)]"
            required(point.name, "\(p).name", &issues); required(point.category, "\(p).category", &issues)
            if let position = point.positionMM, !position.isFinite { issues.append(.init(code: "coordinate.nonfinite", path: "\(p).positionMM", message: "座標は有限値で指定してください。")) }
            if let attachment = point.surfaceAttachment { validate(attachment, path: "\(p).surfaceAttachment", issues: &issues) }
            validate(point.provenance, path: "\(p).provenance", issues: &issues)
        }
        for (i, meridian) in archive.meridians.enumerated() {
            let p = "meridians[\(i)]"
            required(meridian.id, "\(p).id", &issues); required(meridian.nameJA, "\(p).nameJA", &issues)
            validate(meridian.provenance, path: "\(p).provenance", issues: &issues)
            for (j, attachment) in meridian.surfacePath.enumerated() { validate(attachment, path: "\(p).surfacePath[\(j)]", issues: &issues) }
        }
        return issues
    }

    private static func unique(_ values: [String], path: String, issues: inout [ArchiveIssue]) {
        var seen = Set<String>()
        for value in values where !seen.insert(value).inserted {
            issues.append(.init(code: "identity.duplicate", path: path, message: "重複IDまたはコード: \(value)"))
        }
    }
    private static func required(_ value: String, _ path: String, _ issues: inout [ArchiveIssue]) {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.init(code: "field.required", path: path, message: "値が必要です。")) }
    }
    private static func validate(_ p: DataProvenance, path: String, issues: inout [ArchiveIssue]) {
        for (name, value) in [("sourceURL", p.sourceURL), ("author", p.author), ("version", p.version),
                              ("file", p.file), ("license", p.license), ("retrievedAt", p.retrievedAt)] {
            required(value, "\(path).\(name)", &issues)
        }
    }
    private static func validate(_ a: SurfaceAttachment, path: String, issues: inout [ArchiveIssue]) {
        required(a.meshID, "\(path).meshID", &issues); required(a.meshVersionOrHash, "\(path).meshVersionOrHash", &issues)
        required(a.coordinateTransformID, "\(path).coordinateTransformID", &issues)
        if a.triangleIndex < 0 { issues.append(.init(code: "attachment.triangle", path: "\(path).triangleIndex", message: "triangleIndex は0以上で指定してください。")) }
        let sum = a.barycentric.reduce(0, +)
        if a.barycentric.count != 3 || !a.barycentric.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) || abs(sum - 1) > 1e-6 {
            issues.append(.init(code: "attachment.barycentric", path: "\(path).barycentric", message: "3要素の非負値で、合計を1にしてください。"))
        }
        if !a.normalOffsetMM.isFinite { issues.append(.init(code: "attachment.offset", path: "\(path).normalOffsetMM", message: "オフセットは有限値で指定してください。")) }
        if let precision = a.precisionMM, !precision.isFinite || precision < 0 { issues.append(.init(code: "attachment.precision", path: "\(path).precisionMM", message: "精度は0以上の有限値で指定してください。")) }
    }
}
