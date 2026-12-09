import Foundation

public struct SectionPoint2D: Codable, Hashable, Sendable {
    public let uMM: Double
    public let depthMM: Double
    public init(uMM: Double, depthMM: Double) { self.uMM = uMM; self.depthMM = depthMM }
}

/// One physical scan plane. depthAxis points from the probe surface into the body.
public struct ScanSectionPlane: Sendable {
    public let originMM: SIMD3<Double>
    public let widthAxis: SIMD3<Double>
    public let depthAxis: SIMD3<Double>
    public let widthMM: Double
    public let depthMM: Double

    public init(originMM: SIMD3<Double>, widthAxis: SIMD3<Double>, depthAxis: SIMD3<Double>, widthMM: Double, depthMM: Double) {
        self.originMM = originMM
        self.widthAxis = widthAxis
        self.depthAxis = depthAxis
        self.widthMM = widthMM
        self.depthMM = depthMM
    }

    public init?(pose: ProbeContactPose) {
        guard pose.contactState == .contacted, ProbeContactPoseValidator.validate(pose).isEmpty else { return nil }
        self.init(
            originMM: SIMD3(pose.contactPointMM[0], pose.contactPointMM[1], pose.contactPointMM[2]),
            widthAxis: SIMD3(pose.widthAxis[0], pose.widthAxis[1], pose.widthAxis[2]),
            depthAxis: SIMD3(pose.depthAxis[0], pose.depthAxis[1], pose.depthAxis[2]),
            widthMM: pose.apertureWidthMM,
            depthMM: pose.scanDepthMM
        )
    }

    public func validate() -> [StructureDictionaryIssue] {
        var issues: [StructureDictionaryIssue] = []
        func issue(_ code: String, _ message: String) { issues.append(.init(code: code, message: message)) }
        if ![originMM.x, originMM.y, originMM.z].allSatisfy(\.isFinite) { issue("section.origin", "Section plane origin must be finite.") }
        let axes = [widthAxis, depthAxis]
        if axes.contains(where: { ![$0.x, $0.y, $0.z].allSatisfy(\.isFinite) }) { issue("section.axes", "Section plane axes must be finite.") }
        if abs(sqrt(dot(widthAxis, widthAxis)) - 1) > 0.001 || abs(sqrt(dot(depthAxis, depthAxis)) - 1) > 0.001 {
            issue("section.axes_unit", "Section plane axes must be normalized.")
        }
        if abs(dot(widthAxis, depthAxis)) > 0.001 { issue("section.axes_orthogonal", "Section plane width and depth axes must be orthogonal.") }
        if !widthMM.isFinite || widthMM <= 0 { issue("section.width", "Section width must be positive and finite in millimetres.") }
        if !depthMM.isFinite || depthMM <= 0 { issue("section.depth", "Section depth must be positive and finite in millimetres.") }
        return issues
    }

    /// Projects a world-space point into the shared physical scan coordinates.
    public func project(_ pointMM: SIMD3<Double>) -> SectionPoint2D {
        let relative = pointMM - originMM
        return SectionPoint2D(uMM: dot(relative, widthAxis), depthMM: dot(relative, depthAxis))
    }

    /// Maps a scan coordinate back onto this physical plane.
    public func point(at point: SectionPoint2D) -> SIMD3<Double> {
        originMM + widthAxis * point.uMM + depthAxis * point.depthMM
    }

    public func contains(_ point: SectionPoint2D, toleranceMM: Double = 0) -> Bool {
        guard toleranceMM.isFinite, toleranceMM >= 0 else { return false }
        return point.uMM >= -widthMM * 0.5 - toleranceMM &&
            point.uMM <= widthMM * 0.5 + toleranceMM &&
            point.depthMM >= -toleranceMM && point.depthMM <= depthMM + toleranceMM
    }
}

public struct SectionMesh: Sendable {
    public let structureID: String
    public let componentID: String
    public let verticesMM: [SIMD3<Double>]
    public let triangles: [SIMD3<Int>]
    private let triangleIndex: TriangleBVH

    public init(structureID: String, componentID: String, verticesMM: [SIMD3<Double>], triangles: [SIMD3<Int>]) throws {
        guard !structureID.isEmpty, !componentID.isEmpty else { throw ContactSurfaceError.emptyStructureID }
        guard verticesMM.count >= 3, !triangles.isEmpty else { throw ContactSurfaceError.insufficientGeometry }
        guard verticesMM.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw ContactSurfaceError.nonFiniteVertex }
        for triangle in triangles {
            guard (0..<verticesMM.count).contains(triangle.x), (0..<verticesMM.count).contains(triangle.y), (0..<verticesMM.count).contains(triangle.z) else { throw ContactSurfaceError.invalidTriangleIndex }
        }
        self.structureID = structureID
        self.componentID = componentID
        self.verticesMM = verticesMM
        self.triangles = triangles
        self.triangleIndex = TriangleBVH(vertices: verticesMM, triangles: triangles)
    }

    fileprivate func candidateTriangleIndices(for plane: ScanSectionPlane, toleranceMM: Double) -> [Int] {
        let normalRaw = cross(plane.widthAxis, plane.depthAxis)
        let normal = normalRaw / sqrt(dot(normalRaw, normalRaw))
        let halfWidth = plane.widthMM * 0.5
        let corners = [-halfWidth, halfWidth].flatMap { u in
            [0.0, plane.depthMM].flatMap { depth in
                [-toleranceMM, toleranceMM].map { thickness in
                    plane.originMM + plane.widthAxis * u + plane.depthAxis * depth + normal * thickness
                }
            }
        }
        var minimum = SIMD3<Double>(repeating: .infinity)
        var maximum = SIMD3<Double>(repeating: -.infinity)
        for point in corners {
            minimum = SIMD3(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
            maximum = SIMD3(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
        }
        return triangleIndex.candidateTriangleIndices(overlappingMinimum: minimum, maximum: maximum)
    }

    /// Returns the nearest distance from a point to this mesh, but only if the mesh intersects
    /// the point-centred sphere. The BVH first rejects triangle bounds outside the sphere's AABB;
    /// the final triangle-distance check is spherical and therefore does not admit box-only hits.
    public func minimumDistanceMM(from pointMM: SIMD3<Double>, within radiusMM: Double) -> Double? {
        guard radiusMM.isFinite, radiusMM >= 0,
              pointMM.x.isFinite, pointMM.y.isFinite, pointMM.z.isFinite else { return nil }
        let radiusSquared = radiusMM * radiusMM
        let extent = SIMD3<Double>(repeating: radiusMM)
        let candidates = triangleIndex.candidateTriangleIndices(
            overlappingMinimum: pointMM - extent,
            maximum: pointMM + extent
        )
        var minimumSquared = radiusSquared
        var intersects = false
        for index in candidates {
            let triangle = triangles[index]
            let a = verticesMM[triangle.x]
            let b = verticesMM[triangle.y]
            let c = verticesMM[triangle.z]
            let nearest = closestPointOnTriangle(pointMM, a, b, c)
            let delta = pointMM - nearest
            let distanceSquared = dot(delta, delta)
            if distanceSquared <= minimumSquared {
                minimumSquared = distanceSquared
                intersects = true
            }
        }
        return intersects ? sqrt(minimumSquared) : nil
    }

    /// Returns the shallowest depth at which this mesh enters a finite cylinder extending
    /// inward from a surface point. Membership is checked against the circular cylinder itself.
    public func minimumAxialDepthMM(
        from surfacePointMM: SIMD3<Double>,
        inwardAxis rawAxis: SIMD3<Double>,
        radiusMM: Double,
        maximumDepthMM: Double
    ) -> Double? {
        guard radiusMM.isFinite, radiusMM >= 0,
              maximumDepthMM.isFinite, maximumDepthMM >= 0,
              surfacePointMM.x.isFinite, surfacePointMM.y.isFinite, surfacePointMM.z.isFinite else { return nil }
        let axisLength = sqrt(dot(rawAxis, rawAxis))
        guard axisLength.isFinite, axisLength > 1e-12 else { return nil }
        let axis = rawAxis / axisLength
        let reference = abs(axis.x) < 0.8 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 1, 0)
        let localX = cross(axis, reference)
        let xAxis = localX / sqrt(dot(localX, localX))
        let yAxis = cross(axis, xAxis)

        // Broadphase with the axis-aligned bounds of the oriented cylinder.
        let midpoint = surfacePointMM + axis * (maximumDepthMM * 0.5)
        let halfLength = maximumDepthMM * 0.5
        let extent = SIMD3<Double>(
            halfLength * abs(axis.x) + radiusMM * sqrt(max(0, 1 - axis.x * axis.x)),
            halfLength * abs(axis.y) + radiusMM * sqrt(max(0, 1 - axis.y * axis.y)),
            halfLength * abs(axis.z) + radiusMM * sqrt(max(0, 1 - axis.z * axis.z))
        )
        let candidates = triangleIndex.candidateTriangleIndices(
            overlappingMinimum: midpoint - extent,
            maximum: midpoint + extent
        )

        var shallowest: Double?
        for index in candidates {
            let triangle = triangles[index]
            let localTriangle = [triangle.x, triangle.y, triangle.z].map { vertexIndex -> CylinderLocalPoint in
                let offset = verticesMM[vertexIndex] - surfacePointMM
                return CylinderLocalPoint(x: dot(offset, xAxis), y: dot(offset, yAxis), z: dot(offset, axis))
            }
            var clipped = clipCylinderPolygon(localTriangle, boundary: 0, keepGreater: true)
            clipped = clipCylinderPolygon(clipped, boundary: maximumDepthMM, keepGreater: false)
            guard clipped.count >= 3 else { continue }
            for fanIndex in 1..<(clipped.count - 1) {
                if let depth = minimumDepthInsideCircle(
                    [clipped[0], clipped[fanIndex], clipped[fanIndex + 1]], radius: radiusMM
                ), shallowest == nil || depth < shallowest! {
                    shallowest = depth
                }
            }
        }
        return shallowest
    }
}

private struct CylinderLocalPoint {
    var x: Double
    var y: Double
    var z: Double
    func interpolated(to other: Self, at t: Double) -> Self {
        Self(x: x + (other.x - x) * t, y: y + (other.y - y) * t, z: z + (other.z - z) * t)
    }
}

/// Clips a convex triangle polygon by one axial half-space of the finite cylinder.
private func clipCylinderPolygon(_ polygon: [CylinderLocalPoint], boundary: Double, keepGreater: Bool) -> [CylinderLocalPoint] {
    guard !polygon.isEmpty else { return [] }
    var result: [CylinderLocalPoint] = []
    var previous = polygon[polygon.count - 1]
    var previousInside = keepGreater ? previous.z >= boundary : previous.z <= boundary
    for current in polygon {
        let currentInside = keepGreater ? current.z >= boundary : current.z <= boundary
        if currentInside != previousInside {
            let denominator = current.z - previous.z
            if abs(denominator) > 1e-15 {
                result.append(previous.interpolated(to: current, at: (boundary - previous.z) / denominator))
            }
        }
        if currentInside { result.append(current) }
        previous = current
        previousInside = currentInside
    }
    return result
}

/// Minimizes axial depth on a projected triangle clipped by a radius disk. This checks
/// vertices, edge-circle intersections, and the interior linear minimum on the circle.
private func minimumDepthInsideCircle(_ triangle: [CylinderLocalPoint], radius: Double) -> Double? {
    guard triangle.count == 3 else { return nil }
    let a = triangle[0]
    let b = triangle[1]
    let c = triangle[2]
    let radiusSquared = radius * radius
    let epsilon = 1e-10
    var minimum: Double?
    func consider(_ point: CylinderLocalPoint) {
        guard point.x * point.x + point.y * point.y <= radiusSquared + epsilon else { return }
        if minimum == nil || point.z < minimum! { minimum = point.z }
    }
    for point in triangle { consider(point) }

    let edges = [(a, b), (b, c), (c, a)]
    for (start, end) in edges {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let qa = dx * dx + dy * dy
        guard qa > 1e-24 else { continue }
        let qb = 2 * (start.x * dx + start.y * dy)
        let qc = start.x * start.x + start.y * start.y - radiusSquared
        let discriminant = qb * qb - 4 * qa * qc
        if discriminant >= -epsilon {
            let root = sqrt(max(0, discriminant))
            for t in [(-qb - root) / (2 * qa), (-qb + root) / (2 * qa)] where t >= 0 && t <= 1 {
                consider(start.interpolated(to: end, at: t))
            }
        }
    }

    let determinant = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
    if abs(determinant) > 1e-18 {
        let dz1 = b.z - a.z
        let dz2 = c.z - a.z
        let gradientX = (dz1 * (c.y - a.y) - dz2 * (b.y - a.y)) / determinant
        let gradientY = ((b.x - a.x) * dz2 - (c.x - a.x) * dz1) / determinant
        let gradientLength = sqrt(gradientX * gradientX + gradientY * gradientY)
        let optimum: (Double, Double)
        if gradientLength > 1e-15 {
            optimum = (-radius * gradientX / gradientLength, -radius * gradientY / gradientLength)
        } else {
            optimum = (0, 0)
        }
        let x = optimum.0
        let y = optimum.1
        let weightB = ((x - a.x) * (c.y - a.y) - (c.x - a.x) * (y - a.y)) / determinant
        let weightC = ((b.x - a.x) * (y - a.y) - (x - a.x) * (b.y - a.y)) / determinant
        let weightA = 1 - weightB - weightC
        if weightA >= -epsilon, weightB >= -epsilon, weightC >= -epsilon {
            consider(CylinderLocalPoint(x: x, y: y, z: weightA * a.z + weightB * b.z + weightC * c.z))
        }
    }
    return minimum
}

/// Closest-point regions for a non-degenerate triangle, with a segment fallback for flat input.
private func closestPointOnTriangle(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> SIMD3<Double> {
    let ab = b - a
    let ac = c - a
    let areaVector = cross(ab, ac)
    if dot(areaVector, areaVector) <= 1e-24 {
        func closestOnSegment(_ start: SIMD3<Double>, _ end: SIMD3<Double>) -> SIMD3<Double> {
            let edge = end - start
            let lengthSquared = dot(edge, edge)
            guard lengthSquared > 1e-24 else { return start }
            let t = max(0, min(1, dot(p - start, edge) / lengthSquared))
            return start + edge * t
        }
        let candidates = [closestOnSegment(a, b), closestOnSegment(b, c), closestOnSegment(c, a)]
        return candidates.min {
            let da = p - $0; let db = p - $1
            return dot(da, da) < dot(db, db)
        } ?? a
    }

    let ap = p - a
    let d1 = dot(ab, ap)
    let d2 = dot(ac, ap)
    if d1 <= 0 && d2 <= 0 { return a }

    let bp = p - b
    let d3 = dot(ab, bp)
    let d4 = dot(ac, bp)
    if d3 >= 0 && d4 <= d3 { return b }

    let vc = d1 * d4 - d3 * d2
    if vc <= 0 && d1 >= 0 && d3 <= 0 {
        let v = d1 / (d1 - d3)
        return a + ab * v
    }

    let cp = p - c
    let d5 = dot(ab, cp)
    let d6 = dot(ac, cp)
    if d6 >= 0 && d5 <= d6 { return c }

    let vb = d5 * d2 - d1 * d6
    if vb <= 0 && d2 >= 0 && d6 <= 0 {
        let w = d2 / (d2 - d6)
        return a + ac * w
    }

    let va = d3 * d6 - d5 * d4
    if va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0 {
        let w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
        return b + (c - b) * w
    }

    let denominator = 1 / (va + vb + vc)
    let v = vb * denominator
    let w = vc * denominator
    return a + ab * v + ac * w
}

public struct SectionSegment: Codable, Hashable, Sendable {
    public let structureID: String
    public let componentID: String
    public let triangleIndex: Int
    public let start: SectionPoint2D
    public let end: SectionPoint2D

    public init(structureID: String, componentID: String, triangleIndex: Int, start: SectionPoint2D, end: SectionPoint2D) {
        self.structureID = structureID
        self.componentID = componentID
        self.triangleIndex = triangleIndex
        self.start = start
        self.end = end
    }
}

public struct SectionIntersectionResult: Sendable {
    public let segments: [SectionSegment]
    public let coplanarTriangleCount: Int
    public let tangentPointCount: Int
    public let degenerateTriangleCount: Int
    public let candidateTriangleCount: Int
    public let testedTriangleCount: Int
    public let validationIssues: [StructureDictionaryIssue]
}

public enum SectionEngine {
    /// `windowMarginMM` extends culling and clipping beyond the visible window on every side so that
    /// closed outlines of structures crossing the window edge are recovered before the raster/view clips them.
    public static func intersect(meshes: [SectionMesh], plane: ScanSectionPlane, toleranceMM: Double = 1e-7, windowMarginMM: Double = 0) -> SectionIntersectionResult {
        var validationIssues = plane.validate()
        if !toleranceMM.isFinite || toleranceMM <= 0 {
            validationIssues.append(.init(code: "section.tolerance", message: "Intersection tolerance must be positive and finite."))
        }
        guard validationIssues.isEmpty else {
            return SectionIntersectionResult(segments: [], coplanarTriangleCount: 0, tangentPointCount: 0, degenerateTriangleCount: 0, candidateTriangleCount: 0, testedTriangleCount: 0, validationIssues: validationIssues)
        }
        let margin = max(0, windowMarginMM.isFinite ? windowMarginMM : 0)
        let cullPlane = ScanSectionPlane(
            originMM: plane.originMM - plane.depthAxis * margin,
            widthAxis: plane.widthAxis,
            depthAxis: plane.depthAxis,
            widthMM: plane.widthMM + 2 * margin,
            depthMM: plane.depthMM + 2 * margin
        )
        let normalRaw = cross(plane.widthAxis, plane.depthAxis)
        let normal = normalRaw / sqrt(dot(normalRaw, normalRaw))
        var segments: [SectionSegment] = []
        var segmentKeys = Set<SegmentKey>()
        var coplanarCount = 0
        var tangentCount = 0
        var degenerateCount = 0
        var candidateCount = 0
        var testedCount = 0

        for mesh in meshes.sorted(by: { ($0.structureID, $0.componentID) < ($1.structureID, $1.componentID) }) {
            let candidateIndices = mesh.candidateTriangleIndices(for: cullPlane, toleranceMM: toleranceMM)
            candidateCount += candidateIndices.count
            for triangleIndex in candidateIndices {
                testedCount += 1
                let triangle = mesh.triangles[triangleIndex]
                let points = [mesh.verticesMM[triangle.x], mesh.verticesMM[triangle.y], mesh.verticesMM[triangle.z]]
                let areaVector = cross(points[1] - points[0], points[2] - points[0])
                if dot(areaVector, areaVector) <= toleranceMM * toleranceMM * toleranceMM * toleranceMM {
                    degenerateCount += 1
                    continue
                }
                let distances = points.map { dot($0 - plane.originMM, normal) }
                if distances.allSatisfy({ abs($0) <= toleranceMM }) {
                    coplanarCount += 1
                    continue
                }
                var intersections: [SIMD3<Double>] = []
                for edge in 0..<3 {
                    let next = (edge + 1) % 3
                    let p0 = points[edge], p1 = points[next]
                    let d0 = distances[edge], d1 = distances[next]
                    if abs(d0) <= toleranceMM && abs(d1) <= toleranceMM {
                        intersections.append(p0); intersections.append(p1)
                    } else if abs(d0) <= toleranceMM {
                        intersections.append(p0)
                    } else if abs(d1) <= toleranceMM {
                        intersections.append(p1)
                    } else if (d0 < 0) != (d1 < 0) {
                        let t = d0 / (d0 - d1)
                        intersections.append(p0 + (p1 - p0) * t)
                    }
                }
                let unique = uniquePoints(intersections, tolerance: toleranceMM)
                guard unique.count >= 2 else {
                    if unique.count == 1 { tangentCount += 1 }
                    continue
                }
                let pair = farthestPair(unique)
                let shift = SectionPoint2D(uMM: 0, depthMM: margin)
                func shifted(_ p: SectionPoint2D, by sign: Double) -> SectionPoint2D {
                    SectionPoint2D(uMM: p.uMM, depthMM: p.depthMM + sign * shift.depthMM)
                }
                guard let clippedShifted = clip(
                    shifted(project(pair.0, plane: plane), by: 1),
                    shifted(project(pair.1, plane: plane), by: 1),
                    halfWidth: plane.widthMM * 0.5 + margin,
                    depth: plane.depthMM + 2 * margin
                ) else { continue }
                let clipped = (shifted(clippedShifted.0, by: -1), shifted(clippedShifted.1, by: -1))
                let key = SegmentKey(
                    structureID: mesh.structureID,
                    componentID: mesh.componentID,
                    start: quantize(clipped.0, tolerance: toleranceMM),
                    end: quantize(clipped.1, tolerance: toleranceMM)
                )
                if segmentKeys.insert(key).inserted {
                    segments.append(SectionSegment(
                        structureID: mesh.structureID,
                        componentID: mesh.componentID,
                        triangleIndex: triangleIndex,
                        start: clipped.0,
                        end: clipped.1
                    ))
                }
            }
        }
        return SectionIntersectionResult(segments: segments, coplanarTriangleCount: coplanarCount, tangentPointCount: tangentCount, degenerateTriangleCount: degenerateCount, candidateTriangleCount: candidateCount, testedTriangleCount: testedCount, validationIssues: [])
    }

    private struct QuantizedPoint: Hashable { let u: Int64; let d: Int64 }
    private struct SegmentKey: Hashable {
        let structureID: String
        let componentID: String
        let start: QuantizedPoint
        let end: QuantizedPoint
        init(structureID: String, componentID: String, start: QuantizedPoint, end: QuantizedPoint) {
            self.structureID = structureID
            self.componentID = componentID
            if (start.u, start.d) <= (end.u, end.d) { self.start = start; self.end = end }
            else { self.start = end; self.end = start }
        }
    }

    private static func quantize(_ point: SectionPoint2D, tolerance: Double) -> QuantizedPoint {
        QuantizedPoint(u: Int64((point.uMM / tolerance).rounded()), d: Int64((point.depthMM / tolerance).rounded()))
    }

    private static func project(_ point: SIMD3<Double>, plane: ScanSectionPlane) -> SectionPoint2D {
        plane.project(point)
    }

    private static func uniquePoints(_ points: [SIMD3<Double>], tolerance: Double) -> [SIMD3<Double>] {
        var result: [SIMD3<Double>] = []
        for point in points where !result.contains(where: { sqrt(dot($0 - point, $0 - point)) <= tolerance }) { result.append(point) }
        return result
    }

    private static func farthestPair(_ points: [SIMD3<Double>]) -> (SIMD3<Double>, SIMD3<Double>) {
        var best = (points[0], points[1])
        var distance = dot(best.0 - best.1, best.0 - best.1)
        for i in points.indices {
            for j in points.indices where j > i {
                let candidate = dot(points[i] - points[j], points[i] - points[j])
                if candidate > distance { best = (points[i], points[j]); distance = candidate }
            }
        }
        return best
    }

    /// Liang-Barsky clipping against [-width/2,width/2] × [0,depth].
    private static func clip(_ start: SectionPoint2D, _ end: SectionPoint2D, halfWidth: Double, depth: Double) -> (SectionPoint2D, SectionPoint2D)? {
        let du = end.uMM - start.uMM, dd = end.depthMM - start.depthMM
        let p = [-du, du, -dd, dd]
        let q = [start.uMM + halfWidth, halfWidth - start.uMM, start.depthMM, depth - start.depthMM]
        var t0 = 0.0, t1 = 1.0
        for i in 0..<4 {
            if abs(p[i]) < 1e-15 {
                if q[i] < 0 { return nil }
            } else {
                let r = q[i] / p[i]
                if p[i] < 0 { t0 = max(t0, r) }
                else { t1 = min(t1, r) }
                if t0 > t1 { return nil }
            }
        }
        return (
            SectionPoint2D(uMM: start.uMM + t0 * du, depthMM: start.depthMM + t0 * dd),
            SectionPoint2D(uMM: start.uMM + t1 * du, depthMM: start.depthMM + t1 * dd)
        )
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
