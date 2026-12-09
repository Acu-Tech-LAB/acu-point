import CryptoKit
import Foundation

/// Existing regional packs are read-only inputs. One structure is rendered once; all regional
/// variants remain discoverable. This display choice never accepts a candidate registration.
public struct WholeBodyStructure: Identifiable, Sendable {
    public struct Variant: Sendable {
        public let packID: String
        public let packTitle: String
        public let structure: AnatomyPackManifest.Structure
    }

    public let id: String
    public let primary: Variant
    public let variants: [Variant]
    public var name: String { primary.structure.nameJA ?? primary.structure.nameEN }
    public var tissue: TissueKind { TissueKind(rawValue: primary.structure.tissueKind) ?? .unknown }
    public var regions: [String] { variants.map(\.packID).sorted() }
    public var centerMM: SIMD3<Double> {
        (vec(primary.structure.boundsMM.min) + vec(primary.structure.boundsMM.max)) / 2
    }
}

public enum WholeBodyAtlasError: Error, Equatable {
    case noPacks
    case unsupportedFrame(String)
    case mismatchedSkin(String)
    case invalidGeometry(String)
}

public struct WholeBodyAtlas: Sendable {
    public static let bodyID = "acu-human-adult-male-bp3d4"
    public static let frameID = "bodyparts3d_obj_mm"
    public static let selectionPolicy = "最多の原本部品を含む候補、同数なら最多の計算用三角形、同数なら部位ID順。別候補と未審査状態は保持。"
    public let structures: [WholeBodyStructure]
    public let skinID: String
    public let contactSurface: ContactSurface
    /// SHA-256 of little-endian float32 vertices + uint32 runtime-filtered triangles in order.
    public let surfaceHash: String
    public let packComputeHashes: [String: String]
    public let packDisplayHashes: [String: String]
    public let packTitles: [String: String]
    private let displays: DisplayBuffers
    var verifiedDisplayPackIDs: Set<String> { displays.verifiedPackIDs }

    /// A pack's buffer is hashed the first time one of its structures is drawn, so opening one
    /// body region does not read the other packs. Skin-only views never leave the source pack.
    public func displayMesh(for structure: WholeBodyStructure) throws -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        let ref = structure.primary.structure.display
        let data = try displays.verifiedData(packID: structure.primary.packID, id: structure.id)
        try Self.check(ref, in: data, id: structure.id)
        return try data.withUnsafeBytes { raw in
            let vertices = (0..<ref.vertexCount).map { i in
                let b = ref.vertexByteOffset + i * 12
                return SIMD3(raw.loadUnaligned(fromByteOffset: b, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: b + 4, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: b + 8, as: Float.self))
            }
            let indices = (0..<ref.triangleCount * 3).map {
                raw.loadUnaligned(fromByteOffset: ref.indexByteOffset + $0 * 4, as: UInt32.self)
            }
            guard vertices.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
                  indices.allSatisfy({ Int($0) < vertices.count }) else { throw WholeBodyAtlasError.invalidGeometry(structure.id) }
            return (vertices, indices)
        }
    }

    /// Reads every manifest for search and hashes only the smallest pack in full. That pack supplies
    /// the shared skin; each other pack's skin bytes must match it. Pass `manifests` (keyed by
    /// directory name) when the caller has already decoded them.
    public static func load(directory: URL, manifests: [String: AnatomyPackManifest] = [:]) throws -> WholeBodyAtlas {
        let dirs = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { !$0.lastPathComponent.hasPrefix(".") && FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let packs = try LoadMetrics.measure("atlas manifests") {
            try dirs.map { dir -> (dir: URL, manifest: AnatomyPackManifest) in
                if let known = manifests[dir.lastPathComponent] { return (dir, known) }
                return (dir, try JSONDecoder().decode(AnatomyPackManifest.self, from: Data(contentsOf: dir.appendingPathComponent("manifest.json"))))
            }
        }
        func size(_ pack: (dir: URL, manifest: AnatomyPackManifest)) -> Int {
            (try? pack.dir.appendingPathComponent(pack.manifest.computeFile).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        }
        let sourcePack = packs.min { size($0) < size($1) }?.manifest.packID
        var variants: [String: [WholeBodyStructure.Variant]] = [:]
        var sources: [String: DisplayBuffers.Source] = [:], hashes: [String: String] = [:], titles: [String: String] = [:], displayHashes: [String: String] = [:]
        var surface: ContactSurface?, skinHash: String?, skinID: String?, sourceSkinHash: String?
        for (dir, m) in packs.sorted(by: { ($0.manifest.packID == sourcePack ? 0 : 1) < ($1.manifest.packID == sourcePack ? 0 : 1) }) {
            guard m.schemaVersion == 2 else { throw AnatomyPackError.unsupportedSchema(m.schemaVersion) }
            guard m.coordinateFrameID == frameID else { throw WholeBodyAtlasError.unsupportedFrame(m.packID) }
            let compute = try Data(contentsOf: dir.appendingPathComponent(m.computeFile), options: .alwaysMapped)
            let display = try Data(contentsOf: dir.appendingPathComponent(m.displayFile), options: .alwaysMapped)
            if m.packID == sourcePack {
                try LoadMetrics.measure("atlas source pack hash") {
                    guard digest(compute) == m.computeSHA256 else { throw AnatomyPackError.hashMismatch(m.computeFile) }
                    guard m.displayFile == m.computeFile, m.displaySHA256 == m.computeSHA256 else {
                        guard digest(display) == m.displaySHA256 else { throw AnatomyPackError.hashMismatch(m.displayFile) }
                        return
                    }
                }
            }
            guard let skin = m.structures.first(where: { $0.structureID == m.contactSurfaceStructureID }) else { throw AnatomyPackError.missingSkin }
            try check(skin.compute, in: compute, id: skin.structureID)
            let ref = skin.compute
            let vertexBytes = compute.subdata(in: ref.vertexByteOffset..<ref.vertexByteOffset + ref.vertexCount * 12)
            let indexBytes = compute.subdata(in: ref.indexByteOffset..<ref.indexByteOffset + ref.triangleCount * 12)
            let rawHash = digest(vertexBytes + indexBytes)
            if let existing = sourceSkinHash {
                // Identical source arrays imply identical runtime filtering. Do not rebuild or
                // re-parse the same 200k-triangle skin for each regional pack.
                guard existing == rawHash, skinID == skin.structureID else { throw WholeBodyAtlasError.mismatchedSkin(m.packID) }
            } else {
                var triangles: [SIMD3<Int>] = []
                var filteredIndices: [UInt32] = []
                triangles.reserveCapacity(ref.triangleCount)
                filteredIndices.reserveCapacity(ref.triangleCount * 3)
                try indexBytes.withUnsafeBytes { raw in
                    for i in 0..<ref.triangleCount {
                        let a = raw.loadUnaligned(fromByteOffset: i * 12, as: UInt32.self)
                        let b = raw.loadUnaligned(fromByteOffset: i * 12 + 4, as: UInt32.self)
                        let c = raw.loadUnaligned(fromByteOffset: i * 12 + 8, as: UInt32.self)
                        guard Int(max(a, b, c)) < ref.vertexCount else { throw WholeBodyAtlasError.invalidGeometry(skin.structureID) }
                        if a != b && b != c && a != c {
                            triangles.append(SIMD3(Int(a), Int(b), Int(c)))
                            filteredIndices.append(contentsOf: [a.littleEndian, b.littleEndian, c.littleEndian])
                        }
                    }
                }
                let triangleBytes = filteredIndices.withUnsafeBytes { Data($0) }
                let vertices = vertexBytes.withUnsafeBytes { raw in
                    (0..<ref.vertexCount).map { i in
                        SIMD3(Double(raw.loadUnaligned(fromByteOffset: i * 12, as: Float.self)),
                              Double(raw.loadUnaligned(fromByteOffset: i * 12 + 4, as: Float.self)),
                              Double(raw.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self)))
                    }
                }
                surface = try LoadMetrics.measure("atlas skin surface") {
                    try ContactSurface(structureID: skin.structureID, vertices: vertices, triangles: triangles)
                }
                skinHash = digest(vertexBytes + triangleBytes); skinID = skin.structureID; sourceSkinHash = rawHash
            }
            displayHashes[m.packID] = m.displaySHA256
            sources[m.packID] = .init(data: display, file: m.displayFile, sha256: m.displaySHA256); hashes[m.packID] = m.computeSHA256; titles[m.packID] = m.title
            for s in m.structures {
                guard s.boundsMM.min.count == 3, s.boundsMM.max.count == 3 else { throw WholeBodyAtlasError.invalidGeometry(s.structureID) }
                try check(s.display, in: display, id: s.structureID)
                variants[s.structureID, default: []].append(.init(packID: m.packID, packTitle: m.title, structure: s))
            }
        }
        guard let surface, let skinHash, let skinID else { throw WholeBodyAtlasError.noPacks }
        let structures = variants.map { id, candidates in
            let ordered = candidates.sorted {
                let a = $0.structure, b = $1.structure
                if a.sourceAssetIDs.count != b.sourceAssetIDs.count { return a.sourceAssetIDs.count > b.sourceAssetIDs.count }
                if a.compute.triangleCount != b.compute.triangleCount { return a.compute.triangleCount > b.compute.triangleCount }
                // Identical skin in every pack: draw it from the pack already verified.
                if id == skinID, ($0.packID == sourcePack) != ($1.packID == sourcePack) { return $0.packID == sourcePack }
                return $0.packID < $1.packID
            }
            return WholeBodyStructure(id: id, primary: ordered[0], variants: ordered)
        }.sorted { $0.id < $1.id }
        return WholeBodyAtlas(structures: structures, skinID: skinID, contactSurface: surface,
                              surfaceHash: skinHash, packComputeHashes: hashes, packDisplayHashes: displayHashes, packTitles: titles,
                              displays: DisplayBuffers(sources: sources, verified: sourcePack.map { [$0] } ?? []))
    }

    private static func check(_ ref: AnatomyPackManifest.MeshRef, in data: Data, id: String) throws {
        guard ref.vertexCount >= 0, ref.triangleCount >= 0, ref.vertexByteOffset >= 0, ref.indexByteOffset >= 0,
              ref.vertexByteOffset <= data.count, ref.indexByteOffset <= data.count,
              ref.vertexCount <= (data.count - ref.vertexByteOffset) / 12,
              ref.triangleCount <= (data.count - ref.indexByteOffset) / 12 else { throw WholeBodyAtlasError.invalidGeometry(id) }
    }

    private static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private final class DisplayBuffers: @unchecked Sendable {
        struct Source { let data: Data; let file: String; let sha256: String }
        private let sources: [String: Source]
        private let lock = NSLock()
        private var verified: Set<String>
        init(sources: [String: Source], verified: Set<String>) { self.sources = sources; self.verified = verified }
        var verifiedPackIDs: Set<String> { lock.withLock { verified } }
        func verifiedData(packID: String, id: String) throws -> Data {
            guard let source = sources[packID] else { throw WholeBodyAtlasError.invalidGeometry(id) }
            try lock.withLock {
                guard !verified.contains(packID) else { return }
                try LoadMetrics.measure("atlas pack hash on first use") {
                    guard WholeBodyAtlas.digest(source.data) == source.sha256 else { throw AnatomyPackError.hashMismatch(source.file) }
                }
                verified.insert(packID)
            }
            return source.data
        }
    }
}

public enum JICStageFrame {
    /// Inverse of the pinned upstream convert-anatomy.py; no bounds fitting or inferred scaling.
    public static func pointMM(_ p: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(p.x * 1000, -(p.z + 0.1) * 1000, (p.y - 0.0781112) * 1000)
    }
    public static func stagePoint(_ p: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(p.x * 0.001, p.z * 0.001 + 0.0781112, -p.y * 0.001 - 0.1)
    }
    public static func normal(_ n: SIMD3<Double>) -> SIMD3<Double> { SIMD3(n.x, -n.z, n.y) }
}
