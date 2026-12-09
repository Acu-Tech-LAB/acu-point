import Foundation
import Testing
@testable import AcuEchoKit

/// Version 2 is sold with BodyParts3D geometry only. Adding a source means clearing its license first.
@Suite struct CommercialPackTests {
    private static let allowedSources: Set<String> = ["bodyparts3d"]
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
        #expect(total == 2188)
    }

    @Test func noPackOrNoticeMentionsARemovedSource() throws {
        for id in Self.packIDs + ["."] {
            let name = id == "." ? "THIRD_PARTY_NOTICES.md" : "manifest.json"
            let text = try String(contentsOf: Self.packs.appendingPathComponent(id).appendingPathComponent(name), encoding: .utf8).lowercased()
            for trace in ["z-anatomy", "z_anatomy", "zanatomy", "\"za-"] { #expect(!text.contains(trace), "\(id): \(trace)") }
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
