@testable import AcuEchoKit
import XCTest

final class CoreGeometryTests: XCTestCase {
    func testStructureDictionaryKeepsStableIdentityAndCuratedTissueKind() {
        let source = StructureSourceReference(
            sourceID: "bodyparts3d",
            sourceAssetID: "FJ3387",
            sourceObjectName: "Right tibia",
            fmaConceptID: "FMA24477",
            geometryKind: .solid
        )
        let tibia = StructureRecord(
            id: "fma-24477",
            names: [
                .init(languageCode: "en", value: "Right tibia", status: .sourceVerbatim, sourceReferenceID: "bodyparts3d"),
                .init(languageCode: "ja", value: "右脛骨", status: .tentativeTranslation)
            ],
            tissueKind: .bone,
            laterality: .right,
            regionIDs: ["lower-leg-right"],
            geometryKind: .solid,
            sourceLineage: [source],
            integrationState: .primaryGeometry
        )

        XCTAssertTrue(StructureDictionaryValidator.validate([tibia]).isEmpty)
        XCTAssertEqual(StructureDictionaryValidator.tissueKind(for: tibia.id, in: [tibia]), .bone)
        XCTAssertEqual(StructureDictionaryValidator.tissueKind(for: "unmapped-structure", in: [tibia]), .unknown)
        XCTAssertEqual(try JSONDecoder().decode(StructureRecord.self, from: JSONEncoder().encode(tibia)).id, "fma-24477")
    }

    func testStructureDictionaryRejectsUntraceableOrMalformedMetadata() {
        let record = StructureRecord(
            id: "Tibia.r",
            names: [],
            parentIDs: ["missing-parent"],
            geometryKind: .solid,
            sourceLineage: [
                .init(sourceID: "za", sourceAssetID: "object-1", fmaConceptID: "FMA-guess", sourceSHA256: "short", geometryKind: .solid)
            ],
            integrationState: .primaryGeometry,
            quality: .init(minimumFeatureMM: -.infinity)
        )

        let codes = Set(StructureDictionaryValidator.validate([record]).map(\.code))
        XCTAssertTrue(codes.contains("id.invalid"))
        XCTAssertTrue(codes.contains("name.missing"))
        XCTAssertTrue(codes.contains("reference.parent"))
        XCTAssertTrue(codes.contains("lineage.fma"))
        XCTAssertTrue(codes.contains("lineage.hash"))
        XCTAssertTrue(codes.contains("quality.minimum_feature"))
    }

    func testGeneratedTwoSourceCandidateDictionaryDecodesAndPassesStructuralValidation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../..")
        let url = root.appendingPathComponent("Content/Anatomy/structure-records.candidate.v1.json")
        let dictionary = try StructureDictionary.load(from: url)

        XCTAssertEqual(dictionary.recordCount, 10_616)
        XCTAssertTrue(dictionary.sourceLockVerified)
        XCTAssertTrue(StructureDictionaryValidator.validate(dictionary).isEmpty)
        let bodyParts = dictionary.records.filter { $0.id.hasPrefix("fma-") }
        let zAnatomy = dictionary.records.filter { $0.id.hasPrefix("za-") }
        XCTAssertEqual(bodyParts.count, 3_432)
        XCTAssertEqual(zAnatomy.count, 7_184)
        XCTAssertTrue(dictionary.additionalSources.allSatisfy(\.sourceLockVerified))
        XCTAssertTrue(bodyParts.allSatisfy { $0.tissueKind == .unknown })
        XCTAssertTrue(zAnatomy.allSatisfy { $0.sourceLineage.allSatisfy { $0.fmaConceptID == nil } })
        XCTAssertEqual(zAnatomy.filter { $0.geometryKind == .tubeSurface }.count, 945)
        XCTAssertEqual(zAnatomy.filter { $0.geometryKind == .centerline }.count, 6)
        XCTAssertTrue(zAnatomy.allSatisfy { $0.tissueKind == .unknown })
        XCTAssertTrue(StructureReleaseValidator.validate(dictionary.records).contains { $0.code == "release.integration_state" })
    }

    func testBodywideRegistrationCandidateIsValidButCannotApply() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../..")
        let url = root.appendingPathComponent("Content/Anatomy/registration.bodywide.candidate.v1.json")
        let record = try JSONDecoder().decode(RegistrationRecord.self, from: Data(contentsOf: url))

        XCTAssertEqual(record.status, .candidate)
        XCTAssertEqual(record.anchorStructureIDs.count, 6)
        XCTAssertEqual(record.structureMetrics.filter { $0.role == .heldOut }.count, 3)
        XCTAssertTrue(RegistrationRecordValidator.validate([record]).isEmpty)
        XCTAssertFalse(record.canApplyToRuntime)
    }

    func testContactSurfaceReturnsNearestTriangleAndUnverifiedWindingNormal() throws {
        var vertices: [SIMD3<Double>] = []
        var triangles: [SIMD3<Int>] = []
        for index in 0..<12 {
            let x = Double(index * 2)
            let z = Double(index)
            let base = vertices.count
            vertices.append(contentsOf: [
                SIMD3(x, 0, z), SIMD3(x + 1, 0, z), SIMD3(x, 1, z)
            ])
            triangles.append(SIMD3(base, base + 1, base + 2))
        }
        let surface = try ContactSurface(structureID: "skin-contact", vertices: vertices, triangles: triangles)

        let hit = try XCTUnwrap(surface.firstHit(ray: ContactRay(origin: SIMD3(22.2, 0.2, 20), direction: SIMD3(0, 0, -4)), maximumDistance: 20))
        XCTAssertEqual(hit.triangleIndex, 11)
        XCTAssertEqual(hit.distance, 9, accuracy: 1e-10)
        XCTAssertEqual(hit.position.z, 11, accuracy: 1e-10)
        XCTAssertEqual(hit.sourceWindingNormal.z, 1, accuracy: 1e-10)
        XCTAssertFalse(hit.normalOrientationValidated)
        XCTAssertNil(surface.firstHit(ray: ContactRay(origin: SIMD3(22.2, 0.2, 20), direction: SIMD3(0, 0, -1)), maximumDistance: 8.99))
        XCTAssertNil(surface.firstHit(ray: ContactRay(origin: SIMD3(22.2, 3, 20), direction: SIMD3(0, 0, -1))))
    }

    func testContactSurfaceRejectsInvalidTriangleIndices() {
        XCTAssertThrowsError(try ContactSurface(
            structureID: "skin-contact",
            vertices: [SIMD3(0.0, 0.0, 0.0), SIMD3(1.0, 0.0, 0.0), SIMD3(0.0, 1.0, 0.0)],
            triangles: [SIMD3(0, 1, 3)]
        )) { error in
            XCTAssertEqual(error as? ContactSurfaceError, .invalidTriangleIndex)
        }
    }

    func testProbeContactPoseEnforcesPhysicalFrameAndSharedRevision() throws {
        let pose = ProbeContactPose(
            datasetID: "whole-body-candidate",
            datasetVersion: "candidate-1",
            coordinateFrameID: "RAS-mm",
            contactSurfaceStructureID: "fma-7163",
            contactState: .contacted,
            contactPointMM: [1, 2, 3],
            widthAxis: [1, 0, 0],
            lateralAxis: [0, 1, 0],
            depthAxis: [0, 0, 1],
            apertureWidthMM: 40,
            scanDepthMM: 60,
            poseRevision: 7,
            scanFrameID: "scan-frame-7"
        )
        XCTAssertTrue(ProbeContactPoseValidator.validate(pose).isEmpty)
        let decoded = try JSONDecoder().decode(ProbeContactPose.self, from: JSONEncoder().encode(pose))
        XCTAssertEqual(decoded.poseRevision, 7)
        XCTAssertEqual(decoded.scanFrameID, "scan-frame-7")
        let plane = try XCTUnwrap(ScanSectionPlane(pose: pose))
        XCTAssertEqual(plane.widthMM, 40)
        XCTAssertEqual(plane.depthMM, 60)
        XCTAssertEqual(plane.originMM.x, 1)

        let invalid = ProbeContactPose(
            datasetID: "whole-body-candidate", datasetVersion: "candidate-1", coordinateFrameID: "RAS-mm",
            contactSurfaceStructureID: "fma-7163", contactState: .contacted, contactPointMM: [0, 0, 0],
            widthAxis: [2, 0, 0], lateralAxis: [0, 1, 0], depthAxis: [0, 0, -1],
            apertureWidthMM: 0, scanDepthMM: .infinity, poseRevision: -1, scanFrameID: "scan-frame-bad"
        )
        let codes = Set(ProbeContactPoseValidator.validate(invalid).map(\.code))
        XCTAssertTrue(codes.contains("pose.axes_unit"))
        XCTAssertTrue(codes.contains("pose.axes_handedness"))
        XCTAssertTrue(codes.contains("pose.aperture_width"))
        XCTAssertTrue(codes.contains("pose.scan_depth"))
        XCTAssertTrue(codes.contains("pose.revision"))
    }

    func testSectionEngineIntersectsAndClipsToOnePhysicalPlane() throws {
        let mesh = try SectionMesh(
            structureID: "muscle-1", componentID: "muscle-1-part-0",
            verticesMM: [SIMD3(-20.0, -1.0, 10.0), SIMD3(20.0, 1.0, 10.0), SIMD3(0.0, 1.0, 50.0)],
            triangles: [SIMD3(0, 1, 2)]
        )
        let plane = ScanSectionPlane(originMM: .zero, widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 10, depthMM: 100)
        let result = SectionEngine.intersect(meshes: [mesh], plane: plane)

        XCTAssertEqual(result.segments.count, 1)
        XCTAssertEqual(result.segments[0].structureID, "muscle-1")
        XCTAssertEqual(result.segments[0].start.uMM, 0, accuracy: 1e-8)
        XCTAssertEqual(result.segments[0].start.depthMM, 10, accuracy: 1e-8)
        XCTAssertEqual(result.segments[0].end.uMM, -5, accuracy: 1e-8)
        XCTAssertEqual(result.segments[0].end.depthMM, 20, accuracy: 1e-8)
        XCTAssertTrue(result.validationIssues.isEmpty)
        let scanPoint = plane.project(SIMD3(-2.0, 0.0, 15.0))
        XCTAssertEqual(scanPoint.uMM, -2, accuracy: 1e-8)
        XCTAssertEqual(scanPoint.depthMM, 15, accuracy: 1e-8)
        let worldPoint = plane.point(at: scanPoint)
        XCTAssertEqual(worldPoint.x, -2, accuracy: 1e-8)
        XCTAssertEqual(worldPoint.z, 15, accuracy: 1e-8)
        XCTAssertTrue(plane.contains(scanPoint))
        XCTAssertFalse(plane.contains(SectionPoint2D(uMM: 5.01, depthMM: 15)))

        let invalidPlane = ScanSectionPlane(originMM: .zero, widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 0, depthMM: 100)
        XCTAssertTrue(SectionEngine.intersect(meshes: [mesh], plane: invalidPlane).validationIssues.contains { $0.code == "section.width" })
    }

    func testSectionEngineDeduplicatesSharedPlaneEdgeWithinComponent() throws {
        let mesh = try SectionMesh(
            structureID: "bone-1", componentID: "bone-1-part-0",
            verticesMM: [
                SIMD3(-1.0, 0.0, 10.0), SIMD3(1.0, 0.0, 10.0), SIMD3(1.0, 1.0, 20.0), SIMD3(-1.0, -1.0, 20.0)
            ],
            triangles: [SIMD3(0, 1, 2), SIMD3(1, 0, 3)]
        )
        let plane = ScanSectionPlane(originMM: .zero, widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 10, depthMM: 100)
        XCTAssertEqual(SectionEngine.intersect(meshes: [mesh], plane: plane).segments.count, 1)
    }

    func testSectionEngineReportsCoplanarTangentAndDegenerateCasesWithoutFilling() throws {
        let mesh = try SectionMesh(
            structureID: "fascia-1", componentID: "fascia-1-part-0",
            verticesMM: [
                SIMD3(0.0, 0.0, 10.0), SIMD3(1.0, 0.0, 10.0), SIMD3(0.0, 0.0, 11.0),
                SIMD3(2.0, 1.0, 10.0), SIMD3(3.0, 1.0, 10.0), SIMD3(2.0, 0.0, 10.0),
                SIMD3(4.0, -1.0, 20.0), SIMD3(5.0, 0.0, 20.0), SIMD3(6.0, 1.0, 20.0)
            ],
            triangles: [SIMD3(0, 1, 2), SIMD3(3, 4, 5), SIMD3(6, 7, 8)]
        )
        let plane = ScanSectionPlane(originMM: .zero, widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 10, depthMM: 100)
        let result = SectionEngine.intersect(meshes: [mesh], plane: plane)

        XCTAssertTrue(result.segments.isEmpty)
        XCTAssertEqual(result.coplanarTriangleCount, 1)
        XCTAssertEqual(result.tangentPointCount, 1)
        XCTAssertEqual(result.degenerateTriangleCount, 1)
    }

    func testSectionEngineBVHCullsTrianglesOutsideScanWindow() throws {
        var vertices: [SIMD3<Double>] = []
        var triangles: [SIMD3<Int>] = []
        for index in 0..<32 {
            let x = index == 0 ? 0.0 : Double(index * 20)
            let base = vertices.count
            vertices.append(contentsOf: [SIMD3(x - 1, -1, 10), SIMD3(x + 1, 1, 10), SIMD3(x, 1, 20)])
            triangles.append(SIMD3(base, base + 1, base + 2))
        }
        let mesh = try SectionMesh(structureID: "muscle", componentID: "muscle-part", verticesMM: vertices, triangles: triangles)
        let plane = ScanSectionPlane(originMM: .zero, widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 10, depthMM: 30)
        let result = SectionEngine.intersect(meshes: [mesh], plane: plane)

        XCTAssertEqual(result.candidateTriangleCount, 1)
        XCTAssertEqual(result.testedTriangleCount, 1)
        XCTAssertEqual(result.segments.count, 1)
    }

    func testOpenEndedTubeProducesClosedLocalSectionAwayFromItsEnds() throws {
        let sideCount = 16
        var vertices: [SIMD3<Double>] = []
        for y in [-10.0, 10.0] {
            for side in 0..<sideCount {
                let angle = 2 * Double.pi * Double(side) / Double(sideCount)
                vertices.append(SIMD3(4 * cos(angle), y, 10 + 4 * sin(angle)))
            }
        }
        var triangles: [SIMD3<Int>] = []
        for side in 0..<sideCount {
            let next = (side + 1) % sideCount
            triangles.append(SIMD3(side, next, sideCount + next))
            triangles.append(SIMD3(side, sideCount + next, sideCount + side))
        }
        let openEndedTube = try SectionMesh(structureID: "nerve", componentID: "nerve-tube", verticesMM: vertices, triangles: triangles)
        let plane = ScanSectionPlane(originMM: SIMD3(0, 0, -5), widthAxis: SIMD3(1, 0, 0), depthAxis: SIMD3(0, 0, 1), widthMM: 12, depthMM: 30)
        let intersection = SectionEngine.intersect(meshes: [openEndedTube], plane: plane)
        let contours = SectionContourStitcher.stitch(intersection.segments)

        XCTAssertFalse(intersection.segments.isEmpty)
        XCTAssertEqual(contours.count, 1)
        XCTAssertEqual(contours[0].state, .closed)
        XCTAssertGreaterThanOrEqual(contours[0].points.count, sideCount)
    }

    func testSectionRasterizerKeepsStructureDepthUnknownAndConflictInOneFrame() throws {
        let squarePoints = [
            SectionPoint2D(uMM: -4, depthMM: 2), SectionPoint2D(uMM: 4, depthMM: 2),
            SectionPoint2D(uMM: 4, depthMM: 8), SectionPoint2D(uMM: -4, depthMM: 8)
        ]
        func square(_ id: String) -> SectionContour {
            SectionContour(structureID: id, componentID: "\(id)-part-0", state: .closed, points: squarePoints)
        }
        let contours = [square("muscle"), square("nerve")]
        let fills = SectionRegionBuilder.build(contours, geometryKindByComponentID: ["muscle-part-0": .solid, "nerve-part-0": .solid])
        let geometry = SectionGeometry(contours: contours, fillResult: fills)
        let pose = ProbeContactPose(
            datasetID: "whole-body", datasetVersion: "candidate-1", coordinateFrameID: "RAS-mm",
            contactSurfaceStructureID: "skin", contactState: .contacted, contactPointMM: [0, 0, 0],
            widthAxis: [1, 0, 0], lateralAxis: [0, 1, 0], depthAxis: [0, 0, 1],
            apertureWidthMM: 10, scanDepthMM: 10, poseRevision: 9, scanFrameID: "frame-9"
        )

        let frame = try SectionRasterizer.rasterize(geometry: geometry, pose: pose, widthPixels: 10, depthPixels: 10)
        XCTAssertEqual(frame.scanFrameID, "frame-9")
        XCTAssertEqual(frame.poseRevision, 9)
        XCTAssertEqual(frame.structureIDByPixel.count, 100)
        XCTAssertTrue(frame.conflictMask.contains(true))
        XCTAssertTrue(frame.unknownMask.contains(true))
        XCTAssertTrue(frame.conflictMask.indices.contains { frame.conflictMask[$0] && frame.structureIDByPixel[$0] == nil })
        XCTAssertEqual(frame.depthMMByPixel[0], 0.5, accuracy: 1e-8)
        XCTAssertEqual(frame.scanPoint(x: 0, y: 0)?.uMM ?? 0, -4.5, accuracy: 1e-8)
        XCTAssertThrowsError(try SectionRasterizer.rasterize(geometry: geometry, pose: pose, widthPixels: 0, depthPixels: 10))
    }

    func testScanCoordinatorClearsOldFrameAndRejectsStaleAsyncResult() async throws {
        func pose(_ revision: Int) -> ProbeContactPose {
            ProbeContactPose(
                datasetID: "whole-body", datasetVersion: "candidate-1", coordinateFrameID: "RAS-mm",
                contactSurfaceStructureID: "skin", contactState: .contacted, contactPointMM: [0, 0, 0],
                widthAxis: [1, 0, 0], lateralAxis: [0, 1, 0], depthAxis: [0, 0, 1],
                apertureWidthMM: 10, scanDepthMM: 10, poseRevision: revision, scanFrameID: "frame-\(revision)"
            )
        }
        let contour = SectionContour(
            structureID: "muscle", componentID: "muscle-part", state: .closed,
            points: [SectionPoint2D(uMM: -4, depthMM: 2), SectionPoint2D(uMM: 4, depthMM: 2), SectionPoint2D(uMM: 4, depthMM: 8), SectionPoint2D(uMM: -4, depthMM: 8)]
        )
        let fill = SectionRegionBuilder.build([contour], geometryKindByComponentID: ["muscle-part": .solid])
        let geometry = SectionGeometry(contours: [contour], fillResult: fill)
        let coordinator = try ScanCoordinator(initialPose: pose(1))
        let committed = try await coordinator.computeFrame { requestedPose in
            try SectionRasterizer.rasterize(geometry: geometry, pose: requestedPose, widthPixels: 10, depthPixels: 10)
        }
        XCTAssertTrue(committed)
        let selected = await coordinator.selectStructure("muscle")
        XCTAssertTrue(selected)

        let gate = AsyncTestGate()
        let pending = Task {
            try await coordinator.computeFrame { requestedPose in
                await gate.pause()
                return try SectionRasterizer.rasterize(geometry: geometry, pose: requestedPose, widthPixels: 10, depthPixels: 10)
            }
        }
        await gate.waitUntilStarted()
        try await coordinator.updatePose(pose(2))
        let cleared = await coordinator.snapshot()
        XCTAssertNil(cleared.frame)
        XCTAssertNil(cleared.selectedStructureID)
        await gate.release()
        let staleResultAccepted = try await pending.value
        XCTAssertFalse(staleResultAccepted)
        let finalSnapshot = await coordinator.snapshot()
        XCTAssertEqual(finalSnapshot.pose.poseRevision, 2)
    }

    func testSectionContourStitcherKeepsClosedLoopsOpenChainsAndBranchesDistinct() {
        func point(_ u: Double, _ d: Double) -> SectionPoint2D { SectionPoint2D(uMM: u, depthMM: d) }
        func segment(_ a: SectionPoint2D, _ b: SectionPoint2D, component: String = "part-0") -> SectionSegment {
            SectionSegment(structureID: "structure-1", componentID: component, triangleIndex: 0, start: a, end: b)
        }
        let square = [
            segment(point(1, 0), point(1, 1)), segment(point(0, 1), point(0, 0)),
            segment(point(1, 1), point(0, 1)), segment(point(0, 0), point(1, 0))
        ]
        let closed = SectionContourStitcher.stitch(square)
        XCTAssertEqual(closed.count, 1)
        XCTAssertEqual(closed[0].state, .closed)
        XCTAssertEqual(closed[0].points.count, 4)

        let chain = [segment(point(0, 0), point(1, 0)), segment(point(1, 0), point(2, 0))]
        XCTAssertEqual(SectionContourStitcher.stitch(chain).first?.state, .open)
        XCTAssertEqual(SectionContourStitcher.stitch(chain).first?.points.count, 3)

        let branch = [
            segment(point(0, 0), point(1, 0)), segment(point(0, 0), point(-1, 0)), segment(point(0, 0), point(0, 1))
        ]
        let branched = SectionContourStitcher.stitch(branch)
        XCTAssertEqual(branched.count, 3)
        XCTAssertTrue(branched.allSatisfy { $0.state == .branchAmbiguous })
    }

    func testSectionRegionBuilderFillsSimpleSolidAndPreservesUnsupportedOutlines() {
        func point(_ u: Double, _ d: Double) -> SectionPoint2D { SectionPoint2D(uMM: u, depthMM: d) }
        let square = SectionContour(structureID: "muscle", componentID: "muscle-part", state: .closed, points: [point(0, 0), point(2, 0), point(2, 2), point(0, 2)])
        let open = SectionContour(structureID: "muscle", componentID: "muscle-part", state: .open, points: [point(0, 0), point(1, 1)])
        let filled = SectionRegionBuilder.build([square, open], geometryKindByComponentID: ["muscle-part": .solid])
        XCTAssertEqual(filled.regions.count, 1)
        XCTAssertEqual(filled.regions[0].triangleIndices.count, 6)
        XCTAssertEqual(filled.nonFilledContours.count, 1)
        XCTAssertTrue(filled.issues.contains { $0.code == .openContour })

        let sheet = SectionRegionBuilder.build([square], geometryKindByComponentID: ["muscle-part": .sheet])
        XCTAssertTrue(sheet.regions.isEmpty)
        XCTAssertEqual(sheet.nonFilledContours.count, 1)
        XCTAssertTrue(sheet.issues.contains { $0.code == .sheetOrCenterline })

        let inner = SectionContour(structureID: "muscle", componentID: "muscle-part", state: .closed, points: [point(0.5, 0.5), point(1.5, 0.5), point(1.5, 1.5), point(0.5, 1.5)])
        let nested = SectionRegionBuilder.build([square, inner], geometryKindByComponentID: ["muscle-part": .solid])
        XCTAssertTrue(nested.regions.isEmpty)
        XCTAssertEqual(nested.nonFilledContours.count, 2)
        XCTAssertTrue(nested.issues.contains { $0.code == .nestedLoopsNotTriangulated })
    }
}

private actor AsyncTestGate {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pause() async {
        started = true
        startWaiter?.resume()
        startWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startWaiter = $0 }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}
