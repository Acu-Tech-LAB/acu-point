import AcuPointKit
import Foundation

struct StandardAcupointCatalogFile: Decodable, Sendable {
    struct Metadata: Decodable, Sendable {
        let schemaVersion: Int
        let datasetID: String
        let repository: String
        let commit: String
        let license: String
        let sourceFiles: [String]
        let sourceSkinBoundsM: [[Double]]
        let coordinateFrame: String
        let reviewStatus: String
        let note: String
    }

    struct Point: Decodable, Hashable, Sendable, Identifiable {
        struct Location: Decodable, Hashable, Sendable, Identifiable {
            let id: String
            let side: String
            let positionSource: [Double]
            let normalSource: [Double]
        }

        let id: String
        let code: String
        let name: String
        let reading: String
        let nameMatchStatus: String
        let pinyin: String
        let meridianID: String
        let meridianName: String
        let meridianReading: String
        let pointOrder: Int?
        let sourceRegion: String
        let midline: Bool
        let side: String
        let positionSource: [Double]
        let normalSource: [Double]
        let locations: [Location]
        let locationDescription: String
        let locatingDescription: String
        let reviewed: Bool
        let surfaceUnavailable: Bool
        let source: String
        let positionProvenance: String

        var displayName: String { name.isEmpty ? code : name }
        var meridianDisplayName: String { meridianName.isEmpty ? meridianID : meridianName }
        func matches(query: String) -> Bool {
            [code, name, reading, pinyin, meridianID, meridianName, meridianReading].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    let metadata: Metadata
    let points: [Point]

    /// 流注の順。督脈と任脈は最後に置く。
    var meridianIDs: [String] {
        let order = ["LU", "LI", "ST", "SP", "HT", "SI", "BL", "KI", "PC", "TE", "GB", "LR", "GV", "CV"]
        let present = Set(points.map(\.meridianID))
        return order.filter(present.contains) + present.subtracting(order).sorted()
    }
    /// Most points agree on the spelling, so the name is taken by majority rather than the first record.
    func meridianTitle(_ id: String) -> String {
        let names = points.filter { $0.meridianID == id }.map(\.meridianDisplayName)
        return Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +).max { $0.value < $1.value }?.key ?? id
    }

    static func load() -> Self? {
        let url = Bundle.main.url(forResource: "jicio-acupoints", withExtension: "json", subdirectory: "Resources/Acupoints")
            ?? Bundle.main.url(forResource: "jicio-acupoints", withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// The Lite entitlement is intentionally limited to a reviewed set of 21 forearm points.
/// `sourceRegion == "arm"` is broader and includes upper-arm and hand points, so it must
/// never be used as the Lite access rule.
enum AcuPointsLiteAccess {
    /// All 21 free points lie in this study range on both sides.
    static let freeRegionID = "wrist_elbow"
    static let freePointCodes: Set<String> = [
        "LU6", "LU7", "LU8",
        "LI6", "LI7", "LI8", "LI9", "LI10",
        "PC4", "PC5", "PC6",
        "HT4", "HT5", "HT6",
        "SI6", "SI7",
        "TE5", "TE6", "TE7", "TE8", "TE9"
    ]

    static func includes(_ point: StandardAcupointCatalogFile.Point) -> Bool {
        freePointCodes.contains(point.code)
    }
}

struct ProjectedStandardAcupoint: Identifiable, Sendable {
    let source: StandardAcupointCatalogFile.Point
    let locationID: String
    let positionMM: SIMD3<Double>
    let outwardNormal: SIMD3<Double>
    let attachment: SurfaceAttachment
    let anatomyPackID: String
    var id: String { "\(source.code):\(locationID)" }
}

enum StandardAcupointProjector {
    static func project(_ catalog: StandardAcupointCatalogFile, onto pack: AnatomyPack) -> [ProjectedStandardAcupoint] {
        let vertices = pack.contactSurface.vertices
        guard !vertices.isEmpty,
              catalog.metadata.sourceSkinBoundsM.count == 2,
              catalog.metadata.sourceSkinBoundsM[0].count == 3,
              catalog.metadata.sourceSkinBoundsM[1].count == 3 else { return [] }
        var targetMin = SIMD3<Double>(repeating: .infinity)
        var targetMax = SIMD3<Double>(repeating: -.infinity)
        for p in vertices {
            targetMin = SIMD3(min(targetMin.x, p.x), min(targetMin.y, p.y), min(targetMin.z, p.z))
            targetMax = SIMD3(max(targetMax.x, p.x), max(targetMax.y, p.y), max(targetMax.z, p.z))
        }
        let sourceMin = SIMD3(catalog.metadata.sourceSkinBoundsM[0][0], catalog.metadata.sourceSkinBoundsM[0][1], catalog.metadata.sourceSkinBoundsM[0][2])
        let sourceMax = SIMD3(catalog.metadata.sourceSkinBoundsM[1][0], catalog.metadata.sourceSkinBoundsM[1][1], catalog.metadata.sourceSkinBoundsM[1][2])
        let scaleX = (targetMax.x - targetMin.x) / (sourceMax.x - sourceMin.x)
        let scaleY = (targetMax.z - targetMin.z) / (sourceMax.y - sourceMin.y)
        let scaleZ = (targetMax.y - targetMin.y) / (sourceMax.z - sourceMin.z)

        return catalog.points.flatMap { source -> [ProjectedStandardAcupoint] in
            guard !source.surfaceUnavailable else { return [] }
            return source.locations.compactMap { location -> ProjectedStandardAcupoint? in
            guard location.positionSource.count == 3, location.normalSource.count == 3,
                  packID(for: source, location: location) == pack.id else { return nil }
            let x = location.positionSource[0], y = location.positionSource[1], z = location.positionSource[2]
            // JIC stage is meters, Y-up, anterior +Z; BodyParts3D is millimeters, Z-up, anterior -Y.
            let originalMapped = SIMD3(
                targetMin.x + (x - sourceMin.x) * scaleX,
                targetMax.y - (z - sourceMin.z) * scaleZ,
                targetMin.z + (y - sourceMin.y) * scaleY
            )
            let nx = location.normalSource[0] / max(scaleX, 1e-8)
            let ny = location.normalSource[1] / max(scaleY, 1e-8)
            let nz = location.normalSource[2] / max(scaleZ, 1e-8)
            let rawNormal = SIMD3(nx, -nz, ny)
            var normal = simdNormalize(rawNormal)
            var mapped = originalMapped
            let display = AtlasMeridianFile.bundledAnchors[location.id]
            if let display, display.position.count == 3, display.normal.count == 3,
               display.position.allSatisfy(\.isFinite), display.normal.allSatisfy(\.isFinite) {
                mapped = JICStageFrame.pointMM(SIMD3(display.position[0], display.position[1], display.position[2]))
                normal = simdNormalize(JICStageFrame.normal(SIMD3(display.normal[0], display.normal[1], display.normal[2])))
            }

            var hit = pack.contactSurface.firstHit(
                ray: ContactRay(origin: mapped + normal * 45, direction: -normal), maximumDistance: 90
            )
            if hit == nil, let contact = ProbeKinematics.contactFromInside(pack: pack, landmark: mapped, outward: normal) {
                hit = pack.contactSurface.firstHit(
                    ray: ContactRay(origin: contact.contactMM + contact.outwardNormal * 15, direction: -contact.outwardNormal), maximumDistance: 50
                )
            }
            guard let hit,
                  let attachment = attachment(for: hit, surface: pack.contactSurface, pack: pack, precision: vectorLength(hit.position - originalMapped)) else { return nil }
            let outward = pack.contactSurface.smoothedNormal(at: hit.position, hint: normal)
            return ProjectedStandardAcupoint(source: source, locationID: location.id, positionMM: hit.position, outwardNormal: outward,
                                               attachment: attachment, anatomyPackID: pack.id)
            }
        }
    }

    static func packID(for point: StandardAcupointCatalogFile.Point) -> String? {
        guard let location = point.locations.first(where: { $0.side == "right" }) ?? point.locations.first else { return nil }
        return packID(for: point, location: location)
    }

    static func packID(for point: StandardAcupointCatalogFile.Point, locationID: String) -> String? {
        guard let location = point.locations.first(where: { $0.id == locationID }) else { return nil }
        return packID(for: point, location: location)
    }

    private static func packID(for point: StandardAcupointCatalogFile.Point, location: StandardAcupointCatalogFile.Point.Location) -> String? {
        if point.sourceRegion == "arm" {
            return location.side == "right" ? "right_upper_limb" : "left_upper_limb"
        }
        if point.sourceRegion == "leg" {
            return location.side == "right" ? "right_lower_leg" : "left_lower_leg"
        }
        guard location.positionSource.count == 3 else { return nil }
        let x = abs(location.positionSource[0]), height = location.positionSource[1]
        if height > 1.52 { return "head_neck" }
        if x > 0.17 && height < 1.46 { return location.side == "right" ? "right_upper_limb" : "left_upper_limb" }
        if height > 1.25 { return "thorax_back" }
        if height > 0.82 { return "abdomen_pelvis" }
        return location.side == "right" ? "right_lower_leg" : "left_lower_leg"
    }

    private static func attachment(for hit: ContactHit, surface: ContactSurface, pack: AnatomyPack, precision: Double) -> SurfaceAttachment? {
        guard surface.triangles.indices.contains(hit.triangleIndex) else { return nil }
        let t = surface.triangles[hit.triangleIndex]
        let a = surface.vertices[t.x], b = surface.vertices[t.y], c = surface.vertices[t.z]
        let v0 = b - a, v1 = c - a, v2 = hit.position - a
        let d00 = dot(v0, v0), d01 = dot(v0, v1), d11 = dot(v1, v1), d20 = dot(v2, v0), d21 = dot(v2, v1)
        let denominator = d00 * d11 - d01 * d01
        guard abs(denominator) > 1e-12 else { return nil }
        let v = (d11 * d20 - d01 * d21) / denominator
        let w = (d00 * d21 - d01 * d20) / denominator
        let u = 1 - v - w
        return SurfaceAttachment(meshID: hit.structureID, meshVersionOrHash: pack.manifest.computeSHA256,
            triangleIndex: hit.triangleIndex, barycentric: [u, v, w], coordinateTransformID: pack.manifest.coordinateFrameID,
            precisionMM: precision, calibrationStatus: .unreviewed)
    }
}

private func simdNormalize(_ v: SIMD3<Double>) -> SIMD3<Double> {
    let length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    return length > 1e-12 ? v / length : SIMD3(0, -1, 0)
}

private func vectorLength(_ v: SIMD3<Double>) -> Double { sqrt(v.x * v.x + v.y * v.y + v.z * v.z) }

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
