import CryptoKit
import Foundation

// MARK: - Manifest (matches Scripts/build_unified_dataset_dev.py output)

public struct UnifiedDatasetManifest: Codable, Sendable {
    public struct Bounds: Codable, Sendable {
        public let min: [Double]
        public let max: [Double]
    }

    public struct Structure: Codable, Sendable {
        public let structureID: String
        public let componentID: String
        public let sourceID: String
        public let sourceAssetID: String
        public let label: String
        public let tissueKind: String
        public let geometryKind: String
        public let laterality: String
        public let regionID: String
        public let vertexCount: Int
        public let triangleCount: Int
        public let vertexByteOffset: Int
        public let indexByteOffset: Int
        public let boundsMM: Bounds
        public let appliedTransform: String?
    }

    public struct Registration: Codable, Sendable {
        public let recordID: String
        public let status: String
        public let appliedTo: String
    }

    public struct InitialPreset: Codable, Sendable {
        public let id: String
        public let landmarkStructureID: String
        public let landmarkMM: [Double]
        public let anteriorDirection: [Double]
    }

    public let schemaVersion: Int
    public let datasetID: String
    public let datasetVersion: String
    public let status: String
    public let coordinateFrameID: String
    public let requiredSourceIDs: [String]
    public let registration: Registration
    public let geometryFile: String
    public let geometryFileSHA256: String
    public let contactSurfaceStructureID: String
    public let initialPreset: InitialPreset
    public let limitations: [String]
    public let structures: [Structure]
}

public enum UnifiedDatasetError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case geometryHashMismatch
    case geometryOutOfRange(String)
    case missingContactSurface
    case missingRequiredSource(String)
    case unknownGeometryKind(String)
    case noInitialContact
}

public struct UnifiedStructureInfo: Sendable {
    public let structureID: String
    public let componentID: String
    public let sourceID: String
    public let label: String
    public let tissueKind: String
    public let geometryKind: AnatomyGeometryKind
    public let laterality: String
}

/// Runtime form of a loaded dataset: one contact surface and indexed section meshes in a single frame.
public struct UnifiedAnatomyDataset: Sendable {
    public let manifest: UnifiedDatasetManifest
    public let contactSurface: ContactSurface
    public let sectionMeshes: [SectionMesh]
    public let info: [String: UnifiedStructureInfo]
    public let geometryKindByComponentID: [String: AnatomyGeometryKind]

    /// DEVELOPMENT overlap rule (not anatomical truth): thin conduits drawn over envelopes when meshes
    /// from different sources/registrations overlap. nerve > artery > vein > bone > fascia > muscle.
    public static let overlapPolicyDescription = "重なり: 神経 > 動脈 > 静脈 > 骨 > 膜 > 筋 (開発用規則)"
    public var overlapPriority: [String: Int] {
        let rank = ["muscle": 1, "fascia": 2, "bone": 3, "vein": 4, "artery": 5, "nerve": 6]
        return info.compactMapValues { rank[$0.tissueKind] }
    }

    public var datasetID: String { manifest.datasetID }
    public var datasetVersion: String { manifest.datasetVersion }
    public var contributingSourceIDs: Set<String> {
        Set(manifest.structures.filter { $0.structureID != manifest.contactSurfaceStructureID }.map(\.sourceID))
    }
}

public enum UnifiedDatasetLoader {
    /// Loads manifest.json + geometry file from `directory`, verifying the geometry hash and the
    /// presence of both required sources. It never promotes candidate registration to accepted.
    public static func load(directory: URL) throws -> UnifiedAnatomyDataset {
        let manifestData = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(UnifiedDatasetManifest.self, from: manifestData)
        guard manifest.schemaVersion == 1 else { throw UnifiedDatasetError.unsupportedSchema(manifest.schemaVersion) }
        let geometry = try Data(contentsOf: directory.appendingPathComponent(manifest.geometryFile), options: .alwaysMapped)
        let digest = SHA256.hash(data: geometry).map { String(format: "%02x", $0) }.joined()
        guard digest == manifest.geometryFileSHA256 else { throw UnifiedDatasetError.geometryHashMismatch }

        let present = Set(manifest.structures.filter { $0.structureID != manifest.contactSurfaceStructureID }.map(\.sourceID))
        for required in manifest.requiredSourceIDs where !present.contains(required) {
            throw UnifiedDatasetError.missingRequiredSource(required)
        }

        var contact: ContactSurface?
        var meshes: [SectionMesh] = []
        var info: [String: UnifiedStructureInfo] = [:]
        var kinds: [String: AnatomyGeometryKind] = [:]

        for s in manifest.structures {
            let vertexEnd = s.vertexByteOffset + s.vertexCount * 12
            let indexEnd = s.indexByteOffset + s.triangleCount * 12
            guard s.vertexByteOffset >= 0, s.indexByteOffset >= 0, vertexEnd <= geometry.count, indexEnd <= geometry.count else {
                throw UnifiedDatasetError.geometryOutOfRange(s.structureID)
            }
            let vertices: [SIMD3<Double>] = geometry.withUnsafeBytes { raw in
                (0..<s.vertexCount).map { i in
                    let base = s.vertexByteOffset + i * 12
                    return SIMD3(Double(raw.loadUnaligned(fromByteOffset: base, as: Float.self)),
                                 Double(raw.loadUnaligned(fromByteOffset: base + 4, as: Float.self)),
                                 Double(raw.loadUnaligned(fromByteOffset: base + 8, as: Float.self)))
                }
            }
            let triangles: [SIMD3<Int>] = geometry.withUnsafeBytes { raw in
                (0..<s.triangleCount).map { i in
                    let base = s.indexByteOffset + i * 12
                    return SIMD3(Int(raw.loadUnaligned(fromByteOffset: base, as: UInt32.self)),
                                 Int(raw.loadUnaligned(fromByteOffset: base + 4, as: UInt32.self)),
                                 Int(raw.loadUnaligned(fromByteOffset: base + 8, as: UInt32.self)))
                }
            }
            // Dictionary spelling uses snake_case for tube surfaces; the pack uses camelCase.
            let kind: AnatomyGeometryKind
            switch s.geometryKind {
            case "solid": kind = .solid
            case "sheet": kind = .sheet
            case "tubeSurface": kind = .tubeSurface
            case "centerline": kind = .centerline
            case "contactSurface": kind = .unknown
            default: throw UnifiedDatasetError.unknownGeometryKind(s.geometryKind)
            }
            if s.structureID == manifest.contactSurfaceStructureID {
                contact = try ContactSurface(structureID: s.structureID, vertices: vertices, triangles: triangles)
                info[s.structureID] = UnifiedStructureInfo(structureID: s.structureID, componentID: s.componentID, sourceID: s.sourceID, label: s.label, tissueKind: s.tissueKind, geometryKind: kind, laterality: s.laterality)
                continue
            }
            // Component IDs must be unique across structures (known key-collision hazard).
            let componentKey = "\(s.structureID)/\(s.componentID)"
            let usable = triangles.filter { $0.x != $0.y && $0.y != $0.z && $0.z != $0.x }
            meshes.append(try SectionMesh(structureID: s.structureID, componentID: componentKey, verticesMM: vertices, triangles: usable))
            kinds[componentKey] = kind
            info[s.structureID] = UnifiedStructureInfo(structureID: s.structureID, componentID: componentKey, sourceID: s.sourceID, label: s.label, tissueKind: s.tissueKind, geometryKind: kind, laterality: s.laterality)
        }
        guard let contact else { throw UnifiedDatasetError.missingContactSurface }
        return UnifiedAnatomyDataset(manifest: manifest, contactSurface: contact, sectionMeshes: meshes, info: info, geometryKindByComponentID: kinds)
    }
}

// MARK: - Poses and frames

public enum ScanPoseFactory {
    /// Builds a contacted pose at `hit` with the depth axis into the body. `outwardHint` is a direction
    /// known to point out of the body at the hit (used to orient the winding normal; winding alone is not trusted).
    /// The width axis follows `preferredWidth` projected onto the tangent plane, or any tangent if degenerate.
    public static func pose(
        dataset: UnifiedAnatomyDataset,
        hit: ContactHit,
        outwardHint: SIMD3<Double>,
        preferredWidth: SIMD3<Double>,
        apertureWidthMM: Double = 40,
        scanDepthMM: Double = 80,
        poseRevision: Int
    ) throws -> ProbeContactPose {
        var normal = hit.sourceWindingNormal
        if dot(normal, outwardHint) < 0 { normal = -normal }
        normal = normal / sqrt(dot(normal, normal))
        let depth = -normal
        var width = preferredWidth - dot(preferredWidth, depth) * depth
        if dot(width, width) < 1e-9 {
            let helper = abs(depth.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 1, 0)
            width = helper - dot(helper, depth) * depth
        }
        width = width / sqrt(dot(width, width))
        let lateral = cross(depth, width) // width x lateral = depth (right-handed)
        return ProbeContactPose(
            datasetID: dataset.datasetID,
            datasetVersion: dataset.datasetVersion,
            coordinateFrameID: dataset.manifest.coordinateFrameID,
            contactSurfaceStructureID: dataset.contactSurface.structureID,
            contactState: .contacted,
            contactPointMM: [hit.position.x, hit.position.y, hit.position.z],
            widthAxis: [width.x, width.y, width.z],
            lateralAxis: [lateral.x, lateral.y, lateral.z],
            depthAxis: [depth.x, depth.y, depth.z],
            apertureWidthMM: apertureWidthMM,
            scanDepthMM: scanDepthMM,
            poseRevision: poseRevision,
            scanFrameID: "\(dataset.datasetID)-\(dataset.datasetVersion)-r\(poseRevision)"
        )
    }

    /// First through-case: ray from the tibia landmark along the derived anterior direction to the real Skin.
    public static func initialPose(dataset: UnifiedAnatomyDataset) throws -> ProbeContactPose {
        let preset = dataset.manifest.initialPreset
        let origin = SIMD3(preset.landmarkMM[0], preset.landmarkMM[1], preset.landmarkMM[2])
        let direction = SIMD3(preset.anteriorDirection[0], preset.anteriorDirection[1], preset.anteriorDirection[2])
        guard let hit = dataset.contactSurface.firstHit(ray: ContactRay(origin: origin, direction: direction), maximumDistance: 200) else {
            throw UnifiedDatasetError.noInitialContact
        }
        // Short-axis view: width runs medial-lateral (BP X), plane is transverse.
        return try pose(dataset: dataset, hit: hit, outwardHint: direction, preferredWidth: SIMD3(1, 0, 0), poseRevision: 1)
    }
}

extension ScanPoseFactory {
    /// Moves the contact along the body surface: the target point is `pose` contact + `deltaMM` projected
    /// onto the current tangent plane, re-resolved to the real Skin by a ray cast from outside.
    /// `rollDegrees` rotates the width axis about the new depth axis. Returns nil when no skin is found.
    public static func moved(
        dataset: UnifiedAnatomyDataset,
        from pose: ProbeContactPose,
        deltaMM: SIMD3<Double>,
        rollDegrees: Double = 0,
        revision: Int
    ) -> ProbeContactPose? {
        let depth = SIMD3(pose.depthAxis[0], pose.depthAxis[1], pose.depthAxis[2])
        let point = SIMD3(pose.contactPointMM[0], pose.contactPointMM[1], pose.contactPointMM[2])
        let tangentDelta = deltaMM - dot(deltaMM, depth) * depth
        let target = point + tangentDelta
        let standOff = 100.0
        let origin = target - depth * standOff
        guard let hit = dataset.contactSurface.firstHit(ray: ContactRay(origin: origin, direction: depth), maximumDistance: standOff * 3) else { return nil }
        var width = SIMD3(pose.widthAxis[0], pose.widthAxis[1], pose.widthAxis[2])
        if rollDegrees != 0 {
            let radians = rollDegrees * .pi / 180
            width = width * cos(radians) + cross(depth, width) * sin(radians)
        }
        return try? Self.pose(dataset: dataset, hit: hit, outwardHint: -depth, preferredWidth: width, apertureWidthMM: pose.apertureWidthMM, scanDepthMM: pose.scanDepthMM, poseRevision: revision)
    }

    /// Re-orients the width axis to `axis` (world) at the current contact, e.g. short axis (X) vs long axis (Z).
    public static func reorient(dataset: UnifiedAnatomyDataset, from pose: ProbeContactPose, widthAxis axis: SIMD3<Double>, revision: Int) -> ProbeContactPose? {
        let depth = SIMD3(pose.depthAxis[0], pose.depthAxis[1], pose.depthAxis[2])
        let point = SIMD3(pose.contactPointMM[0], pose.contactPointMM[1], pose.contactPointMM[2])
        guard let hit = dataset.contactSurface.firstHit(ray: ContactRay(origin: point - depth * 20, direction: depth), maximumDistance: 60) else { return nil }
        return try? Self.pose(dataset: dataset, hit: hit, outwardHint: -depth, preferredWidth: axis, apertureWidthMM: pose.apertureWidthMM, scanDepthMM: pose.scanDepthMM, poseRevision: revision)
    }
}

public struct ScanComputation: Sendable {
    public let frame: ScanFrame
    public let geometry: SectionGeometry
    public let segmentCount: Int
    public let contributingSourceIDs: Set<String>
}

public enum ScanPipeline {
    public static func compute(dataset: UnifiedAnatomyDataset, pose: ProbeContactPose, widthPixels: Int = 400, depthPixels: Int = 800, windowMarginMM: Double = 600) throws -> ScanComputation {
        guard let plane = ScanSectionPlane(pose: pose) else { throw SectionRasterError.invalidPose }
        let intersection = SectionEngine.intersect(meshes: dataset.sectionMeshes, plane: plane, toleranceMM: 1e-4, windowMarginMM: windowMarginMM)
        let contours = SectionContourStitcher.stitch(intersection.segments, toleranceMM: 1e-3)
        let fill = SectionRegionBuilder.build(contours, geometryKindByComponentID: dataset.geometryKindByComponentID)
        let geometry = SectionGeometry(contours: contours, fillResult: fill)
        let frame = try SectionRasterizer.rasterize(geometry: geometry, pose: pose, widthPixels: widthPixels, depthPixels: depthPixels, overlapPriority: dataset.overlapPriority)
        let sources = Set(frame.structureIDByPixel.compactMap { $0 }.compactMap { dataset.info[$0]?.sourceID })
        return ScanComputation(frame: frame, geometry: geometry, segmentCount: intersection.segments.count, contributingSourceIDs: sources)
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
