import Foundation
import XCTest
@testable import AcuPointKit

final class RepositoryTests: XCTestCase {
    private func metadata(pack: String = "unbound", hash: String = "unbound") -> AcuPointArchiveMetadata {
        .init(anatomyPackId: pack, anatomyMeshHash: hash, updatedAt: "2026-10-08T00:00:00Z")
    }

    private func provenance() -> DataProvenance {
        .init(sourceURL: "user://created", author: "local user", version: "1", file: "manual entry",
              license: "user-authored", retrievedAt: "2026-10-08")
    }

    func testUserPointPersistsAndRoundTripsAsVersionedJSON() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("points.json")
        let repository = try AcupointRepository(fileURL: url, metadata: metadata())
        let point = TreatmentPoint(name: "教材用ポイント", createdAt: "2026-10-08", updatedAt: "2026-10-08",
                                  positionMM: .init(x: -12, y: -28, z: 240), provenance: provenance())
        try await repository.upsertTreatmentPoint(point)
        let encoded = try await repository.exportJSON()
        let decoded = try JSONDecoder().decode(AcuPointArchive.self, from: encoded)
        XCTAssertEqual(decoded.metadata.schemaVersion, 1)
        XCTAssertEqual(decoded.treatmentPoints, [point])

        let reopened = try AcupointRepository(fileURL: url, metadata: metadata())
        let reopenedArchive = await reopened.currentArchive()
        XCTAssertEqual(reopenedArchive.treatmentPoints, [point])
    }

    func testStandardCatalogIsReadOnlyAndOverridesRequireKnownID() async throws {
        let definition = AcupointDefinition(id: "example-point", internationalCode: "EX-1", nameJA: "例示穴",
                                            nameEN: "Example point", meridianID: "example-meridian", laterality: .midline,
                                            bodyRegion: "example", provenance: provenance())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("points.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = try AcupointRepository(fileURL: url, standardCatalog: [definition], metadata: metadata())
        try await repository.upsertOverride(.init(id: definition.id, positionMM: .init(x: 1, y: 2, z: 3), updatedAt: "2026-10-08"))
        do {
            try await repository.upsertOverride(.init(id: "unknown", updatedAt: "2026-10-08"))
            XCTFail("Unknown standard IDs must not be added as overrides")
        } catch let error as AcupointRepositoryError { XCTAssertEqual(error, .unknownDefinition("unknown")) }
        let savedArchive = await repository.currentArchive()
        XCTAssertEqual(savedArchive.standardCatalog, [definition])
        XCTAssertEqual(savedArchive.overrides.map(\.id), [definition.id])
    }

    func testValidatorRejectsBadCoordinatesAttachmentsAndUnsupportedSchema() {
        var archive = AcuPointArchive(metadata: metadata())
        archive.metadata.schemaVersion = 99
        archive.treatmentPoints = [TreatmentPoint(name: "bad", createdAt: "x", updatedAt: "x",
                                                   positionMM: .init(x: .nan, y: 0, z: 0),
                                                   surfaceAttachment: .init(meshID: "skin", meshVersionOrHash: "v1", triangleIndex: -1,
                                                                            barycentric: [0.5, 0.5, 0.5], coordinateTransformID: "bad"),
                                                   provenance: provenance())]
        let codes = Set(AcuPointArchiveValidator.validate(archive).map(\.code))
        XCTAssertTrue(codes.contains("schema.unsupported"))
        XCTAssertTrue(codes.contains("coordinate.nonfinite"))
        XCTAssertTrue(codes.contains("attachment.triangle"))
        XCTAssertTrue(codes.contains("attachment.barycentric"))
    }

    func testImportRejectsDifferentMeshAndPreservesLocalCatalog() async throws {
        let definition = AcupointDefinition(id: "point-1", internationalCode: "EX-1", nameJA: "参考",
                                            nameEN: "Reference", meridianID: "meridian-1", laterality: .right,
                                            bodyRegion: "arm", provenance: provenance())
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("local.json")
        defer { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }
        let repository = try AcupointRepository(fileURL: localURL, standardCatalog: [definition], metadata: metadata(pack: "arm", hash: String(repeating: "a", count: 64)))
        let foreign = AcuPointArchive(metadata: metadata(pack: "leg", hash: String(repeating: "b", count: 64)), standardCatalog: [definition])
        let data = try JSONEncoder().encode(foreign)
        do {
            try await repository.importJSON(data)
            XCTFail("Mesh mismatch should reject the archive")
        } catch let error as AcupointRepositoryError {
            guard case .incompatibleAnatomy = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let savedArchive = await repository.currentArchive()
        XCTAssertEqual(savedArchive.standardCatalog, [definition])
    }
}
