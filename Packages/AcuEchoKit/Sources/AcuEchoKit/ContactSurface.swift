import Foundation

public enum ContactSurfaceError: Error, Equatable, Sendable {
    case emptyStructureID
    case insufficientGeometry
    case nonFiniteVertex
    case invalidTriangleIndex
    case repeatedTriangleVertex
}

public struct ContactRay: Sendable {
    public let origin: SIMD3<Double>
    public let direction: SIMD3<Double>

    public init(origin: SIMD3<Double>, direction: SIMD3<Double>) {
        self.origin = origin
        self.direction = direction
    }
}

public struct ContactHit: Sendable {
    public let structureID: String
    public let triangleIndex: Int
    public let distance: Double
    public let position: SIMD3<Double>
    /// Face normal as authored by triangle winding. It is not assumed to point outward.
    public let sourceWindingNormal: SIMD3<Double>
    public let normalOrientationValidated: Bool

    public init(structureID: String, triangleIndex: Int, distance: Double, position: SIMD3<Double>, sourceWindingNormal: SIMD3<Double>, normalOrientationValidated: Bool = false) {
        self.structureID = structureID
        self.triangleIndex = triangleIndex
        self.distance = distance
        self.position = position
        self.sourceWindingNormal = sourceWindingNormal
        self.normalOrientationValidated = normalOrientationValidated
    }
}

/// Immutable triangle acceleration structure for a dedicated skin/contact mesh.
public struct ContactSurface: Sendable {
    public let structureID: String
    public let vertices: [SIMD3<Double>]
    public let triangles: [SIMD3<Int>]
    private let bvh: TriangleBVH

    public init(structureID: String, vertices: [SIMD3<Double>], triangles: [SIMD3<Int>]) throws {
        guard !structureID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ContactSurfaceError.emptyStructureID }
        guard vertices.count >= 3, !triangles.isEmpty else { throw ContactSurfaceError.insufficientGeometry }
        guard vertices.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw ContactSurfaceError.nonFiniteVertex }
        for triangle in triangles {
            guard (0..<vertices.count).contains(triangle.x), (0..<vertices.count).contains(triangle.y), (0..<vertices.count).contains(triangle.z) else {
                throw ContactSurfaceError.invalidTriangleIndex
            }
            guard triangle.x != triangle.y, triangle.y != triangle.z, triangle.z != triangle.x else {
                throw ContactSurfaceError.repeatedTriangleVertex
            }
        }
        self.structureID = structureID
        self.vertices = vertices
        self.triangles = triangles
        self.bvh = TriangleBVH(vertices: vertices, triangles: triangles)
    }

    /// Area-weighted face normal of triangles within `radiusMM` of `point`, oriented to agree with `hint`.
    /// Reduces probe jitter on a finely tessellated skin. Orientation still comes from the caller's hint.
    public func smoothedNormal(at point: SIMD3<Double>, hint: SIMD3<Double>, radiusMM: Double = 6) -> SIMD3<Double> {
        let r = SIMD3<Double>(repeating: radiusMM)
        var sum = SIMD3<Double>(repeating: 0)
        for index in bvh.candidateTriangleIndices(overlappingMinimum: point - r, maximum: point + r) {
            let t = triangles[index]
            let a = vertices[t.x], b = vertices[t.y], c = vertices[t.z]
            let centre = (a + b + c) / 3
            guard dot(centre - point, centre - point) <= radiusMM * radiusMM else { continue }
            var n = cross(b - a, c - a) // magnitude = 2 * area
            if dot(n, hint) < 0 { n = -n }
            sum += n
        }
        let length = sqrt(dot(sum, sum))
        guard length > 1e-12 else {
            let h = sqrt(dot(hint, hint))
            return h > 0 ? hint / h : SIMD3(0, 0, 1)
        }
        return sum / length
    }

    public func firstHit(ray: ContactRay, maximumDistance: Double = .infinity) -> ContactHit? {
        guard ray.origin.x.isFinite, ray.origin.y.isFinite, ray.origin.z.isFinite,
              ray.direction.x.isFinite, ray.direction.y.isFinite, ray.direction.z.isFinite,
              maximumDistance > 0, !maximumDistance.isNaN else { return nil }
        let magnitude = sqrt(dot(ray.direction, ray.direction))
        guard magnitude.isFinite, magnitude > 1e-15 else { return nil }
        let direction = ray.direction / magnitude
        guard let candidate = bvh.firstHit(origin: ray.origin, direction: direction, maximumDistance: maximumDistance) else { return nil }
        let triangle = triangles[candidate.triangleIndex]
        let a = vertices[triangle.x], b = vertices[triangle.y], c = vertices[triangle.z]
        let rawNormal = cross(b - a, c - a)
        let normalMagnitude = sqrt(dot(rawNormal, rawNormal))
        guard normalMagnitude.isFinite, normalMagnitude > 1e-15 else { return nil }
        return ContactHit(
            structureID: structureID,
            triangleIndex: candidate.triangleIndex,
            distance: candidate.distance,
            position: ray.origin + direction * candidate.distance,
            sourceWindingNormal: rawNormal / normalMagnitude
        )
    }
}

struct TriangleBVH: Sendable {
    struct Bounds: Sendable {
        let minimum: SIMD3<Double>
        let maximum: SIMD3<Double>

        func intersect(origin: SIMD3<Double>, direction: SIMD3<Double>, maximumDistance: Double) -> Double? {
            var near = 0.0
            var far = maximumDistance
            for axis in 0..<3 {
                if abs(direction[axis]) < 1e-15 {
                    if origin[axis] < minimum[axis] || origin[axis] > maximum[axis] { return nil }
                    continue
                }
                let inverse = 1 / direction[axis]
                var t0 = (minimum[axis] - origin[axis]) * inverse
                var t1 = (maximum[axis] - origin[axis]) * inverse
                if t0 > t1 { swap(&t0, &t1) }
                near = max(near, t0)
                far = min(far, t1)
                if far < near { return nil }
            }
            return near <= maximumDistance ? near : nil
        }

        func overlaps(minimum otherMinimum: SIMD3<Double>, maximum otherMaximum: SIMD3<Double>) -> Bool {
            minimum.x <= otherMaximum.x && maximum.x >= otherMinimum.x &&
            minimum.y <= otherMaximum.y && maximum.y >= otherMinimum.y &&
            minimum.z <= otherMaximum.z && maximum.z >= otherMinimum.z
        }
    }

    private struct Node: Sendable {
        let bounds: Bounds
        let left: Int?
        let right: Int?
        let triangleRange: Range<Int>
        var isLeaf: Bool { left == nil }
    }

    struct Hit: Sendable {
        let triangleIndex: Int
        let distance: Double
    }

    private let vertices: [SIMD3<Double>]
    private let triangles: [SIMD3<Int>]
    private var orderedTriangleIndices: [Int]
    private var nodes: [Node] = []

    init(vertices: [SIMD3<Double>], triangles: [SIMD3<Int>]) {
        self.vertices = vertices
        self.triangles = triangles
        self.orderedTriangleIndices = Array(triangles.indices)
        _ = buildNode(range: 0..<triangles.count, depth: 0)
    }

    func firstHit(origin: SIMD3<Double>, direction: SIMD3<Double>, maximumDistance: Double) -> Hit? {
        guard !nodes.isEmpty else { return nil }
        var stack = [0]
        var nearestDistance = maximumDistance
        var nearest: Hit?
        while let nodeIndex = stack.popLast() {
            let node = nodes[nodeIndex]
            guard node.bounds.intersect(origin: origin, direction: direction, maximumDistance: nearestDistance) != nil else { continue }
            if node.isLeaf {
                for orderedIndex in node.triangleRange {
                    let triangleIndex = orderedTriangleIndices[orderedIndex]
                    let triangle = triangles[triangleIndex]
                    guard let distance = rayTriangle(
                        origin: origin,
                        direction: direction,
                        a: vertices[triangle.x],
                        b: vertices[triangle.y],
                        c: vertices[triangle.z]
                    ), distance <= nearestDistance else { continue }
                    nearestDistance = distance
                    nearest = Hit(triangleIndex: triangleIndex, distance: distance)
                }
            } else {
                if let left = node.left { stack.append(left) }
                if let right = node.right { stack.append(right) }
            }
        }
        return nearest
    }

    func candidateTriangleIndices(overlappingMinimum minimum: SIMD3<Double>, maximum: SIMD3<Double>) -> [Int] {
        guard !nodes.isEmpty else { return [] }
        var stack = [0]
        var result: [Int] = []
        while let nodeIndex = stack.popLast() {
            let node = nodes[nodeIndex]
            guard node.bounds.overlaps(minimum: minimum, maximum: maximum) else { continue }
            if node.isLeaf {
                for orderedIndex in node.triangleRange {
                    let triangleIndex = orderedTriangleIndices[orderedIndex]
                    let triangleBounds = boundsForTriangle(triangles[triangleIndex])
                    if triangleBounds.overlaps(minimum: minimum, maximum: maximum) {
                        result.append(triangleIndex)
                    }
                }
            } else {
                if let left = node.left { stack.append(left) }
                if let right = node.right { stack.append(right) }
            }
        }
        return result.sorted()
    }

    private mutating func buildNode(range: Range<Int>, depth: Int) -> Int {
        let bounds = boundsForTriangles(in: range)
        let nodeIndex = nodes.count
        nodes.append(Node(bounds: bounds, left: nil, right: nil, triangleRange: range))
        guard range.count > 8, depth < 64 else { return nodeIndex }
        let extent = bounds.maximum - bounds.minimum
        let axis = extent.x >= extent.y && extent.x >= extent.z ? 0 : (extent.y >= extent.z ? 1 : 2)
        let sorted = orderedTriangleIndices[range].sorted {
            centroid(of: triangles[$0])[axis] < centroid(of: triangles[$1])[axis]
        }
        orderedTriangleIndices.replaceSubrange(range, with: sorted)
        let midpoint = range.lowerBound + range.count / 2
        guard midpoint > range.lowerBound, midpoint < range.upperBound else { return nodeIndex }
        let left = buildNode(range: range.lowerBound..<midpoint, depth: depth + 1)
        let right = buildNode(range: midpoint..<range.upperBound, depth: depth + 1)
        nodes[nodeIndex] = Node(bounds: bounds, left: left, right: right, triangleRange: range)
        return nodeIndex
    }

    private func boundsForTriangles(in range: Range<Int>) -> Bounds {
        var minimum = SIMD3<Double>(repeating: .infinity)
        var maximum = SIMD3<Double>(repeating: -.infinity)
        for orderedIndex in range {
            let triangle = triangles[orderedTriangleIndices[orderedIndex]]
            for point in [vertices[triangle.x], vertices[triangle.y], vertices[triangle.z]] {
                minimum = SIMD3(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
                maximum = SIMD3(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
            }
        }
        let epsilon = 1e-12
        return Bounds(minimum: minimum - SIMD3(repeating: epsilon), maximum: maximum + SIMD3(repeating: epsilon))
    }

    private func boundsForTriangle(_ triangle: SIMD3<Int>) -> Bounds {
        let points = [vertices[triangle.x], vertices[triangle.y], vertices[triangle.z]]
        var minimum = SIMD3<Double>(repeating: .infinity)
        var maximum = SIMD3<Double>(repeating: -.infinity)
        for point in points {
            minimum = SIMD3(min(minimum.x, point.x), min(minimum.y, point.y), min(minimum.z, point.z))
            maximum = SIMD3(max(maximum.x, point.x), max(maximum.y, point.y), max(maximum.z, point.z))
        }
        let epsilon = 1e-12
        return Bounds(minimum: minimum - SIMD3(repeating: epsilon), maximum: maximum + SIMD3(repeating: epsilon))
    }

    private func centroid(of triangle: SIMD3<Int>) -> SIMD3<Double> {
        (vertices[triangle.x] + vertices[triangle.y] + vertices[triangle.z]) / 3
    }

    private func rayTriangle(origin: SIMD3<Double>, direction: SIMD3<Double>, a: SIMD3<Double>, b: SIMD3<Double>, c: SIMD3<Double>) -> Double? {
        let edge1 = b - a
        let edge2 = c - a
        let p = cross(direction, edge2)
        let determinant = dot(edge1, p)
        guard abs(determinant) > 1e-14 else { return nil }
        let inverse = 1 / determinant
        let t = origin - a
        let u = dot(t, p) * inverse
        guard u >= -1e-12, u <= 1 + 1e-12 else { return nil }
        let q = cross(t, edge1)
        let v = dot(direction, q) * inverse
        guard v >= -1e-12, u + v <= 1 + 1e-12 else { return nil }
        let distance = dot(edge2, q) * inverse
        return distance >= 0 ? distance : nil
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
