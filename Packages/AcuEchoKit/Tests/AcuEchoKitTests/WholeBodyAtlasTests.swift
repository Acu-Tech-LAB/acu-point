import CryptoKit
import Foundation
import Testing
@testable import AcuEchoKit

@Suite(.serialized) struct WholeBodyAtlasTests {
    private static let project: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()
    private static let packs = project.appendingPathComponent("Content/AnatomyPacks")
    private static let atlasResult = Result { try WholeBodyAtlas.load(directory: packs) }

    @Test func stageTransformPreservesMillimetersAxesAndLaterality() {
        let p = SIMD3<Double>(120, -90, 1500)
        let stage = JICStageFrame.stagePoint(p)
        #expect(abs(stage.x - 0.12) < 1e-12)
        #expect(abs(stage.y - 1.5781112) < 1e-12)
        #expect(abs(stage.z + 0.01) < 1e-12)
        let roundTrip = JICStageFrame.pointMM(stage)
        #expect(abs(roundTrip.x - p.x) < 1e-9)
        #expect(abs(roundTrip.y - p.y) < 1e-9)
        #expect(abs(roundTrip.z - p.z) < 1e-9)
        #expect(JICStageFrame.normal(SIMD3(0, 0, 1)) == SIMD3(0, -1, 0))
    }

    @Test func existingPacksShareOneSkinAndKeepAllRegionalCandidates() throws {
        let atlas = try Self.atlasResult.get()
        #expect(atlas.packComputeHashes.count == 7)
        #expect(Set(atlas.structures.map(\.id)).count == atlas.structures.count)
        #expect(atlas.structures.filter { $0.id == atlas.skinID }.count == 1)
        let audit = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.project.appendingPathComponent("Docs/ANATOMY_PACK_AUDIT_CURRENT.json"))) as! [String: Any]
        let summary = audit["summary"] as! [String: Any]
        #expect(atlas.structures.count == summary["uniqueLegacyStructureIDCount"] as? Int)
        #expect(atlas.structures.reduce(0) { $0 + $1.variants.count } == summary["packStructureRecordCount"] as? Int)
        let records = audit["packs"] as! [[String: Any]]
        for record in records {
            #expect(atlas.packComputeHashes[record["packID"] as! String] == record["computeSHA256"] as? String)
            let skin = record["skin"] as! [String: Any]
            #expect(atlas.surfaceHash == skin["runtimeFilteredGeometrySHA256"] as? String)
        }
    }

    @Test func displayGeometryIsInRangeForEveryRepresentative() throws {
        let atlas = try Self.atlasResult.get()
        for structure in atlas.structures {
            let mesh = try atlas.displayMesh(for: structure)
            #expect(mesh.indices.count.isMultiple(of: 3))
            #expect(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
        }
    }

    @Test func footWindowReducesSkinGeometryWithoutChangingContactSurface() throws {
        let atlas = try Self.atlasResult.get()
        let structure = try #require(atlas.structures.first { $0.id == atlas.skinID })
        let mesh = try atlas.displayMesh(for: structure)
        // Pack mm (acu361_mm, soles at Z = 0); bounding window covering the left foot and ankle.
        let region = DisplayRegion(minimum: SIMD3(20,-260,-95), maximum: SIMD3(200,0,70))
        let local = region.crop(vertices: mesh.vertices, indices: mesh.indices)
        #expect(!local.indices.isEmpty)
        #expect(local.indices.count < mesh.indices.count / 4)
        #expect(local.indices.allSatisfy { Int($0) < local.vertices.count })
        let original = Set(mesh.vertices)
        #expect(local.vertices.allSatisfy { original.contains($0) })
        let after = try atlas.displayMesh(for: structure)
        #expect(after.indices == mesh.indices)
        #expect(after.vertices == mesh.vertices)
        print("DISPLAY_BENCHMARK skin triangles \(mesh.indices.count / 3) -> foot \(local.indices.count / 3); compute skin \(atlas.contactSurface.triangles.count) unchanged")
    }

    @Test func bothFootPacksLoadForLessonObservation() throws {
        for id in ["left_lower_leg", "right_lower_leg"] {
            let pack = try AnatomyPack.load(directory: Self.packs.appendingPathComponent(id))
            #expect(!pack.sectionMeshes.isEmpty)
            #expect(!pack.contactSurface.triangles.isEmpty)
        }
    }

    @Test func differentSkinUnderTheSameIDIsRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture(root: root, id: "a", x: 0)
        try fixture(root: root, id: "b", x: 1)
        #expect(throws: WholeBodyAtlasError.mismatchedSkin("b")) { try WholeBodyAtlas.load(directory: root) }
    }

    @Test func modifiedDisplayBufferIsRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture(root: root, id: "a", x: 0)
        try Data([0]).write(to: root.appendingPathComponent("a/display.bin"))
        #expect(throws: AnatomyPackError.hashMismatch("display.bin")) { try WholeBodyAtlas.load(directory: root) }
    }

    @Test func skinOnlyViewVerifiesOnlyTheSmallestPack() throws {
        let atlas = try WholeBodyAtlas.load(directory: Self.packs)
        #expect(atlas.packComputeHashes.count == 7)
        #expect(atlas.verifiedDisplayPackIDs == ["left_lower_leg"])
        let skin = try #require(atlas.structures.first { $0.id == atlas.skinID })
        _ = try atlas.displayMesh(for: skin)
        #expect(atlas.verifiedDisplayPackIDs == ["left_lower_leg"])
    }

    @Test func otherPackIsVerifiedWhenFirstDrawn() throws {
        let atlas = try WholeBodyAtlas.load(directory: Self.packs)
        let structure = try #require(atlas.structures.first { $0.primary.packID == "right_upper_limb" && $0.id != atlas.skinID })
        _ = try atlas.displayMesh(for: structure)
        #expect(atlas.verifiedDisplayPackIDs == ["left_lower_leg", "right_upper_limb"])
    }

    @Test func modifiedBufferInAnotherPackIsRejectedWhenDrawn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture(root: root, id: "a", x: 0)
        try fixture(root: root, id: "b", x: 0, extraStructureID: "extra")
        let file = root.appendingPathComponent("b/display.bin")
        var data = try Data(contentsOf: file)
        data[0] ^= 0xFF
        try data.write(to: file)
        let atlas = try WholeBodyAtlas.load(directory: root)
        let extra = try #require(atlas.structures.first { $0.id == "extra" })
        #expect(throws: AnatomyPackError.hashMismatch("display.bin")) { try atlas.displayMesh(for: extra) }
    }

    @Test func suppliedManifestsGiveTheSameAtlas() throws {
        var manifests: [String: AnatomyPackManifest] = [:]
        for id in try FileManager.default.contentsOfDirectory(atPath: Self.packs.path) where !id.hasPrefix(".") && !id.hasSuffix(".md") {
            manifests[id] = try JSONDecoder().decode(AnatomyPackManifest.self, from: Data(contentsOf: Self.packs.appendingPathComponent(id).appendingPathComponent("manifest.json")))
        }
        let atlas = try WholeBodyAtlas.load(directory: Self.packs, manifests: manifests)
        let reference = try Self.atlasResult.get()
        #expect(atlas.surfaceHash == reference.surfaceHash)
        #expect(atlas.structures.map(\.id) == reference.structures.map(\.id))
    }

    private func fixture(root: URL, id: String, x: Float, extraStructureID: String? = nil) throws {
        let original = Self.packs.appendingPathComponent("right_lower_leg/manifest.json")
        var m = try JSONSerialization.jsonObject(with: Data(contentsOf: original)) as! [String: Any]
        var skin = (m["structures"] as! [[String: Any]]).first { $0["structureID"] as? String == m["contactSurfaceStructureID"] as? String }!
        var data = Data()
        let vertices: [Float] = [x,0,0, 10,0,0, 0,10,0]
        for value in vertices {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        let indices: [UInt32] = [0,1,2]
        for value in indices {
            var index = value.littleEndian
            withUnsafeBytes(of: &index) { data.append(contentsOf: $0) }
        }
        let ref = ["vertexCount":3, "triangleCount":1, "vertexByteOffset":0, "indexByteOffset":36]
        skin["compute"] = ref; skin["display"] = ref
        var structures = [skin]
        if let extraStructureID {
            var extra = skin
            extra["structureID"] = extraStructureID; extra["tissueKind"] = "muscle"
            structures.append(extra)
        }
        m["structures"] = structures; m["packID"] = id
        m["computeFile"] = "compute.bin"; m["displayFile"] = "display.bin"
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        m["computeSHA256"] = hash; m["displaySHA256"] = hash
        let directory = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("compute.bin"))
        try data.write(to: directory.appendingPathComponent("display.bin"))
        try JSONSerialization.data(withJSONObject: m).write(to: directory.appendingPathComponent("manifest.json"))
    }
}
