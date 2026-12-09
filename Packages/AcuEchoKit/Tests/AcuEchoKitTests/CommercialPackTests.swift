import Foundation
import Testing
@testable import AcuEchoKit

/// The packs carry Acu361 v1.0.1 geometry only (CC BY-SA 4.0), without the Z-Anatomy models whose
/// licenses do not allow it. Adding a source means clearing its license first.
@Suite struct CommercialPackTests {
    private static let allowedSources: Set<String> = ["acu361"]
    /// Z-Anatomy models under CC BY-NC / BY-NC-SA (kidney, inner ear), with unanswered provenance (lung lobes),
    /// or with no stated license (the brain: Brainder and "White matter" models).
    private static let excludedNames: Set<String> = [
        "Kidney.l", "Kidney.r", "Renal pelvis.l", "Renal pelvis.r",
        "Intrarenal arteries of left kidney", "Intrarenal arteries of right kidney",
        "Intrarenal veins of left kidney", "Intrarenal veins of right kidney",
        "Cochlea.l", "Cochlea.r", "Vestibule.l", "Vestibule.r",
        "Superior lobe of right lung", "Middle lobe of right lung", "Inferior lobe of right lung",
        "Superior lobe of left lung", "Inferior lobe of left lung",
        // External male genitalia, left out at the owner's request.
        "Glans penis", "Corpus cavernosum of penis", "Corpus spongiosum of penis", "Testis.l", "Testis.r",
        "Epididymis.l", "Epididymis.r", "Dorsal artery of penis.l", "Dorsal artery of penis.r", "Deep dorsal vein of penis"]
    private static let excludedGroups: Set<String> = ["Brainstem", "Cerebellum", "Diencephalon", "Frontal lobe", "Insula", "Limbic lobe", "Corpus striatum"]
    private static let packs: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Content/AnatomyPacks")
    }()
    private static let packIDs = ["abdomen_pelvis", "head_neck", "left_lower_leg", "left_upper_limb", "right_lower_leg", "right_upper_limb", "thorax_back"]

    @Test func everyStructureComesFromAnAllowedSourceAndEveryPackLoads() throws {
        var total = 0
        for id in Self.packIDs {
            let pack = try AnatomyPack.load(directory: Self.packs.appendingPathComponent(id))
            #expect(pack.structures.allSatisfy { Self.allowedSources.contains($0.sourceID) }, "\(id)")
            #expect(pack.structures.contains { $0.id == pack.manifest.contactSurfaceStructureID }, "\(id)")
            total += pack.structures.count
        }
        #expect(total == 4196)
    }

    @Test func noExcludedModelIsShipped() throws {
        for id in Self.packIDs {
            let data = try Data(contentsOf: Self.packs.appendingPathComponent(id).appendingPathComponent("manifest.json"))
            let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            for structure in try #require(manifest["structures"] as? [[String: Any]]) {
                let name = structure["nameEN"] as? String ?? ""
                #expect(!Self.excludedNames.contains(name), "\(id): \(name)")
                #expect(!Self.excludedGroups.contains(structure["zAnatomyGroup"] as? String ?? ""), "\(id): \(name)")
            }
        }
    }

    /// CC BY-SA asks for the chain of credit: Acu361, Z-Anatomy and BodyParts3D, with the license.
    @Test func noticeCreditsEverySource() throws {
        let text = try String(contentsOf: Self.packs.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        for credit in ["Acu361 v1.0.1", "10.5281/zenodo.24448101", "Z-Anatomy", "BodyParts3D", "University of Dundee", "CC BY-SA 4.0", "https://github.com/Acu-Tech-LAB/acu-point"] {
            #expect(text.contains(credit), "\(credit)")
        }
    }

    @Test func presetsLandOnStructuresThatExist() throws {
        for id in Self.packIDs {
            let pack = try AnatomyPack.load(directory: Self.packs.appendingPathComponent(id))
            let ids = Set(pack.structures.map(\.id))
            #expect(pack.manifest.presets.allSatisfy { ids.contains($0.landmarkStructureID) }, "\(id)")
        }
    }
}
