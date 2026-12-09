import Foundation

/// Display-only culling. Original compute triangles, BVH and attachment indices never change.
public struct DisplayRegion: Hashable, Sendable {
    public let minimum: SIMD3<Float>
    public let maximum: SIMD3<Float>
    public init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        self.minimum = minimum; self.maximum = maximum
    }
    public func intersects(minimum lo: SIMD3<Float>, maximum hi: SIMD3<Float>) -> Bool {
        (0..<3).allSatisfy { hi[$0] >= minimum[$0] && lo[$0] <= maximum[$0] }
    }
    public func crop(vertices: [SIMD3<Float>], indices: [UInt32]) -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        var result: [UInt32] = [], points: [SIMD3<Float>] = []
        var remap: [UInt32: UInt32] = [:]
        for i in stride(from: 0, to: indices.count, by: 3) {
            let ids = Array(indices[i..<i+3])
            let p = ids.map { vertices[Int($0)] }
            let lo = SIMD3((p.map(\.x).min()!), (p.map(\.y).min()!), (p.map(\.z).min()!))
            let hi = SIMD3((p.map(\.x).max()!), (p.map(\.y).max()!), (p.map(\.z).max()!))
            // Keep crossing triangles as well, so narrow structures aren't lost at the boundary.
            guard intersects(minimum: lo, maximum: hi) else { continue }
            for id in ids {
                if remap[id] == nil { remap[id] = UInt32(points.count); points.append(vertices[Int(id)]) }
                result.append(remap[id]!)
            }
        }
        return (points, result)
    }

    /// Crop, then cut triangles at the top and bottom of the range so skin ends in a clean line.
    /// Display only: new vertices lie on the original surface, and compute meshes are untouched.
    public func cropClippingHeight(vertices: [SIMD3<Float>], indices: [UInt32]) -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        let cropped = crop(vertices: vertices, indices: indices)
        var points = cropped.vertices, result: [UInt32] = []
        result.reserveCapacity(cropped.indices.count)
        func clip(_ polygon: [SIMD3<Float>], keep: (Float) -> Bool, plane: Float) -> [SIMD3<Float>] {
            var output: [SIMD3<Float>] = []
            for (i, a) in polygon.enumerated() {
                let b = polygon[(i + 1) % polygon.count]
                if keep(a.z) { output.append(a) }
                if keep(a.z) != keep(b.z) { output.append(a + (b - a) * ((plane - a.z) / (b.z - a.z))) }
            }
            return output
        }
        for i in stride(from: 0, to: cropped.indices.count, by: 3) {
            let ids = cropped.indices[i..<i+3]
            let triangle = ids.map { cropped.vertices[Int($0)] }
            if triangle.allSatisfy({ $0.z >= minimum.z && $0.z <= maximum.z }) {
                result.append(contentsOf: ids)
                continue
            }
            let clipped = clip(clip(triangle, keep: { $0 >= minimum.z }, plane: minimum.z), keep: { $0 <= maximum.z }, plane: maximum.z)
            guard clipped.count >= 3 else { continue }
            let base = UInt32(points.count)
            points.append(contentsOf: clipped)
            for corner in 1..<(clipped.count - 1) {
                result.append(contentsOf: [base, base + UInt32(corner), base + UInt32(corner + 1)])
            }
        }
        return (points, result)
    }
}
