import Foundation

/// One non-skin structure whose actual triangle mesh enters the point-centred cylinder.
public struct PointCylinderEntry: Identifiable, Sendable {
    public let structureIndex: Int
    /// Shallowest axial depth where the mesh enters the cylinder.
    public let minimumDepthMM: Double
    public var id: Int { structureIndex }
}

/// Geometry-backed anatomy below and around one projected acupoint.
public struct PointCenteredCylinder: Sendable {
    public let pointKey: String
    public let surfacePointMM: SIMD3<Double>
    public let inwardAxis: SIMD3<Double>
    public let radiusMM: Double
    public let maximumDepthMM: Double
    public let entries: [PointCylinderEntry]
}

public enum PointCenteredCylinderAnalyzer {
    /// Includes a structure if any triangle in its compute mesh intersects the cylinder.
    /// The contact skin is omitted because entries describe structures below the surface.
    /// Results are ordered by the shallowest axial depth where their mesh enters the cylinder.
    public static func analyze(
        pointKey: String,
        surfacePointMM: SIMD3<Double>,
        inwardAxis: SIMD3<Double>,
        radiusMM: Double,
        maximumDepthMM: Double,
        structures: [PackStructure],
        meshes: [SectionMesh],
        skinStructureID: String? = nil
    ) -> PointCenteredCylinder {
        guard radiusMM.isFinite, radiusMM >= 0,
              maximumDepthMM.isFinite, maximumDepthMM >= 0,
              surfacePointMM.x.isFinite, surfacePointMM.y.isFinite, surfacePointMM.z.isFinite else {
            return .init(pointKey: pointKey, surfacePointMM: surfacePointMM, inwardAxis: .zero, radiusMM: 0, maximumDepthMM: 0, entries: [])
        }
        let indexByID = Dictionary(uniqueKeysWithValues: structures.map { ($0.id, $0.index) })
        let skinIndex = structures.first(where: { structure in
            if let skinStructureID { return structure.id == skinStructureID }
            return structure.tissue == .skin
        })?.index
        var entries: [PointCylinderEntry] = []
        entries.reserveCapacity(32)
        for mesh in meshes {
            guard let index = indexByID[mesh.structureID], index != skinIndex,
                  let depth = mesh.minimumAxialDepthMM(
                    from: surfacePointMM, inwardAxis: inwardAxis, radiusMM: radiusMM, maximumDepthMM: maximumDepthMM
                  ) else { continue }
            entries.append(.init(structureIndex: index, minimumDepthMM: depth))
        }
        entries.sort {
            if abs($0.minimumDepthMM - $1.minimumDepthMM) > 1e-9 {
                return $0.minimumDepthMM < $1.minimumDepthMM
            }
            return $0.structureIndex < $1.structureIndex
        }
        let axisLength = sqrt(inwardAxis.x * inwardAxis.x + inwardAxis.y * inwardAxis.y + inwardAxis.z * inwardAxis.z)
        let normalizedAxis = axisLength > 1e-12 ? inwardAxis / axisLength : .zero
        return .init(
            pointKey: pointKey, surfacePointMM: surfacePointMM, inwardAxis: normalizedAxis,
            radiusMM: radiusMM, maximumDepthMM: maximumDepthMM, entries: entries
        )
    }
}
