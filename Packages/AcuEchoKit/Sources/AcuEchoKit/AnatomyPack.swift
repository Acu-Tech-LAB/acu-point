import CryptoKit
import Foundation

/// Manifest v2 written by Scripts/build_region_pack.py.
public struct AnatomyPackManifest: Codable, Sendable {
    public struct MeshRef: Codable, Sendable {
        public let vertexCount: Int
        public let triangleCount: Int
        public let vertexByteOffset: Int
        public let indexByteOffset: Int
    }

    public struct Bounds: Codable, Sendable {
        public let min: [Double]
        public let max: [Double]
    }

    public struct Structure: Codable, Sendable {
        public let structureID: String
        public let sourceID: String
        public let sourceAssetIDs: [String]
        public let nameEN: String
        public let nameJA: String?
        public let nameJAStatus: String
        public let tissueKind: String
        public let tissueJA: String
        public let geometryKind: String
        public let laterality: String
        public let positionStatus: String
        public let compute: MeshRef
        public let display: MeshRef
        public let boundsMM: Bounds
    }

    public struct Axes: Codable, Sendable {
        public let anterior: [Double]
        public let lateral: [Double]
        public let superior: [Double]
    }

    public struct Preset: Codable, Sendable, Identifiable, Hashable {
        public let id: String
        public let title: String
        public let landmarkStructureID: String
        public let landmarkMM: [Double]
        public let rayDirection: [Double]
        public let orientation: String
        /// Optional scan depth / aperture for this position (deep organs, convex-style wide window).
        public let depthMM: Double?
        public let apertureMM: Double?
    }

    public let schemaVersion: Int
    public let packID: String
    public let packVersion: String
    public let title: String
    public let group: String?
    public let side: String?
    /// "limb" (default): local axis from the nearest long bone. "body": the whole-body superior axis (trunk, head & neck).
    public let axisMode: String?
    public let status: String
    public let coordinateFrameID: String
    public let axes: Axes
    public let computeFile: String
    public let computeSHA256: String
    public let displayFile: String
    public let displaySHA256: String
    public let contactSurfaceStructureID: String
    /// The body part this pack covers, in mm. Optional so older packs still load.
    public let regionBoxMM: Bounds?
    public let presets: [Preset]
    public let knownGaps: [String]
    public let structures: [Structure]
}

public enum TissueKind: String, Sendable, CaseIterable {
    case skin, bone, muscle, tendon, fascia, cartilage, artery, vein, nerve, organ, air, fluid, unknown

    /// Overlap priority when two structures claim the same section pixel (development rule,
    /// shown in the app): conduits over envelopes.
    public var overlapPriority: Int {
        switch self {
        case .nerve: return 9
        case .artery: return 8
        case .vein: return 7
        case .tendon: return 6
        case .bone: return 5
        case .cartilage: return 4
        case .fascia: return 3
        case .fluid: return 6
        case .muscle, .organ, .air: return 2
        case .skin: return 1
        case .unknown: return 0
        }
    }
}

/// One structure as used at runtime.
public struct PackStructure: Sendable, Identifiable {
    public let index: Int
    public let id: String
    public let sourceID: String
    public let nameEN: String
    public let nameJA: String?
    public let tissue: TissueKind
    public let tissueJA: String
    public let geometryKind: String
    public let laterality: String
    public let positionIsReference: Bool
    /// Dominant direction of the structure (unit, mm frame); muscle fibre direction proxy.
    public let principalAxis: SIMD3<Double>
    public let boundsMin: SIMD3<Double>
    public let boundsMax: SIMD3<Double>

    public var displayName: String { nameJA ?? nameEN }
}

public enum AnatomyPackError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case hashMismatch(String)
    case outOfRange(String)
    case missingSkin
}

/// Loaded regional pack: contact surface, section meshes and display meshes in one mm frame.
public struct AnatomyPack: Sendable {
    public let manifest: AnatomyPackManifest
    public let structures: [PackStructure]
    public let skinIndex: Int
    public let contactSurface: ContactSurface
    public let sectionMeshes: [SectionMesh]
    /// Long-bone segments (endpoints along each bone's principal axis) used for the local limb axis.
    public let boneSegments: [(a: SIMD3<Double>, b: SIMD3<Double>)]
    private let display: Data

    public var id: String { manifest.packID }
    public var version: String { manifest.packVersion }
    public var anterior: SIMD3<Double> { vec(manifest.axes.anterior) }
    public var lateral: SIMD3<Double> { vec(manifest.axes.lateral) }
    public var superior: SIMD3<Double> { vec(manifest.axes.superior) }
    public var medial: SIMD3<Double> { -lateral }

    public func structure(id: String) -> PackStructure? { structures.first { $0.id == id } }

    /// Long axis of the nearest long bone, oriented toward the head (proximal). Falls back to `superior`.
    public var isBilateral: Bool { manifest.side == "both" }

    public func limbAxis(near point: SIMD3<Double>) -> SIMD3<Double> {
        if manifest.axisMode == "body" { return superior }
        var best: (distance: Double, axis: SIMD3<Double>)?
        for seg in boneSegments {
            let ab = seg.b - seg.a
            let t = max(0, min(1, simdDot(point - seg.a, ab) / simdDot(ab, ab)))
            let q = seg.a + ab * t
            let d = simdDot(point - q, point - q)
            if best == nil || d < best!.distance { best = (d, ab) }
        }
        guard var axis = best?.axis else { return superior }
        axis /= simdDot(axis, axis).squareRoot()
        return simdDot(axis, superior) >= 0 ? axis : -axis
    }

    /// Display mesh (decimated) in mm, for the 3D view.
    public func displayMesh(_ index: Int) -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        let ref = manifest.structures[index].display
        return display.withUnsafeBytes { raw in
            let v = (0..<ref.vertexCount).map { i -> SIMD3<Float> in
                let b = ref.vertexByteOffset + i * 12
                return SIMD3(raw.loadUnaligned(fromByteOffset: b, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: b + 4, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: b + 8, as: Float.self))
            }
            let t = (0..<(ref.triangleCount * 3)).map { i in raw.loadUnaligned(fromByteOffset: ref.indexByteOffset + i * 4, as: UInt32.self) }
            return (v, t)
        }
    }

    public static func load(directory: URL) throws -> AnatomyPack {
        let manifest = try JSONDecoder().decode(AnatomyPackManifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
        guard manifest.schemaVersion == 2 else { throw AnatomyPackError.unsupportedSchema(manifest.schemaVersion) }
        let compute = try Data(contentsOf: directory.appendingPathComponent(manifest.computeFile), options: .alwaysMapped)
        let display = try Data(contentsOf: directory.appendingPathComponent(manifest.displayFile), options: .alwaysMapped)
        guard hex(SHA256.hash(data: compute)) == manifest.computeSHA256 else { throw AnatomyPackError.hashMismatch(manifest.computeFile) }
        if manifest.displayFile != manifest.computeFile || manifest.displaySHA256 != manifest.computeSHA256 {
            guard hex(SHA256.hash(data: display)) == manifest.displaySHA256 else { throw AnatomyPackError.hashMismatch(manifest.displayFile) }
        }

        var structures: [PackStructure] = []
        var boneSegments: [(a: SIMD3<Double>, b: SIMD3<Double>)] = []
        var meshes: [SectionMesh] = []
        var contact: ContactSurface?
        var skinIndex: Int?
        for (index, s) in manifest.structures.enumerated() {
            let ref = s.compute
            guard ref.vertexByteOffset + ref.vertexCount * 12 <= compute.count,
                  ref.indexByteOffset + ref.triangleCount * 12 <= compute.count else { throw AnatomyPackError.outOfRange(s.structureID) }
            let (vertices, triangles): ([SIMD3<Double>], [SIMD3<Int>]) = compute.withUnsafeBytes { raw in
                let v = (0..<ref.vertexCount).map { i -> SIMD3<Double> in
                    let b = ref.vertexByteOffset + i * 12
                    return SIMD3(Double(raw.loadUnaligned(fromByteOffset: b, as: Float.self)),
                                 Double(raw.loadUnaligned(fromByteOffset: b + 4, as: Float.self)),
                                 Double(raw.loadUnaligned(fromByteOffset: b + 8, as: Float.self)))
                }
                let t = (0..<ref.triangleCount).map { i -> SIMD3<Int> in
                    let b = ref.indexByteOffset + i * 12
                    return SIMD3(Int(raw.loadUnaligned(fromByteOffset: b, as: UInt32.self)),
                                 Int(raw.loadUnaligned(fromByteOffset: b + 4, as: UInt32.self)),
                                 Int(raw.loadUnaligned(fromByteOffset: b + 8, as: UInt32.self)))
                }
                return (v, t)
            }
            let tissue = TissueKind(rawValue: s.tissueKind) ?? .unknown
            let axis = principalAxis(vertices)
            if tissue == .bone, let seg = longSegment(vertices, axis: axis) { boneSegments.append(seg) }
            structures.append(PackStructure(
                index: index, id: s.structureID, sourceID: s.sourceID, nameEN: s.nameEN, nameJA: s.nameJA,
                tissue: tissue, tissueJA: s.tissueJA, geometryKind: s.geometryKind, laterality: s.laterality,
                positionIsReference: s.positionStatus != "source",
                principalAxis: axis,
                boundsMin: vec(s.boundsMM.min), boundsMax: vec(s.boundsMM.max)))
            let valid = triangles.filter { $0.x != $0.y && $0.y != $0.z && $0.x != $0.z }
            meshes.append(try SectionMesh(structureID: s.structureID, componentID: s.structureID, verticesMM: vertices, triangles: valid))
            if s.structureID == manifest.contactSurfaceStructureID {
                contact = try ContactSurface(structureID: s.structureID, vertices: vertices, triangles: valid)
                skinIndex = index
            }
        }
        guard let contact, let skinIndex else { throw AnatomyPackError.missingSkin }
        return AnatomyPack(manifest: manifest, structures: structures, skinIndex: skinIndex, contactSurface: contact, sectionMeshes: meshes, boneSegments: boneSegments, display: display)
    }
}

func vec(_ a: [Double]) -> SIMD3<Double> { SIMD3(a[0], a[1], a[2]) }
@inline(__always) func simdDot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

/// Endpoints of a bone along its principal axis, kept only for elongated bones (length >= 60 mm, 2.5x its width).
private func longSegment(_ v: [SIMD3<Double>], axis: SIMD3<Double>) -> (a: SIMD3<Double>, b: SIMD3<Double>)? {
    guard v.count > 10 else { return nil }
    var lo = Double.infinity, hi = -Double.infinity
    var centre = SIMD3<Double>(repeating: 0)
    for p in v { let t = simdDot(p, axis); lo = min(lo, t); hi = max(hi, t); centre += p }
    centre /= Double(v.count)
    let length = hi - lo
    var width = 0.0
    let stride = max(1, v.count / 2000)
    for i in Swift.stride(from: 0, to: v.count, by: stride) {
        let p = v[i] - centre
        let r = p - axis * simdDot(p, axis)
        width = max(width, simdDot(r, r).squareRoot())
    }
    guard length >= 60, length >= 5 * width else { return nil } // width is the max radius
    let c = simdDot(centre, axis)
    return (centre + axis * (lo - c), centre + axis * (hi - c))
}

private func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

/// Largest-variance direction by power iteration on the covariance (no external deps).
private func principalAxis(_ points: [SIMD3<Double>]) -> SIMD3<Double> {
    guard points.count > 3 else { return SIMD3(0, 0, 1) }
    let stride = max(1, points.count / 4000)
    var mean = SIMD3<Double>(repeating: 0)
    var n = 0.0
    for i in Swift.stride(from: 0, to: points.count, by: stride) { mean += points[i]; n += 1 }
    mean /= n
    var c = [Double](repeating: 0, count: 9)
    for i in Swift.stride(from: 0, to: points.count, by: stride) {
        let d = points[i] - mean
        c[0] += d.x * d.x; c[1] += d.x * d.y; c[2] += d.x * d.z
        c[4] += d.y * d.y; c[5] += d.y * d.z; c[8] += d.z * d.z
    }
    c[3] = c[1]; c[6] = c[2]; c[7] = c[5]
    var v = SIMD3<Double>(0.3, 0.3, 0.9)
    for _ in 0..<30 {
        let w = SIMD3(c[0] * v.x + c[1] * v.y + c[2] * v.z, c[3] * v.x + c[4] * v.y + c[5] * v.z, c[6] * v.x + c[7] * v.y + c[8] * v.z)
        let len = (w.x * w.x + w.y * w.y + w.z * w.z).squareRoot()
        guard len > 1e-12 else { break }
        v = w / len
    }
    return v
}
