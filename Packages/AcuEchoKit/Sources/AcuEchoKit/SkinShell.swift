import Foundation
import simd

/// The source skin is a closed sheet about 2 mm thick: an outer surface and an inner one. Drawn translucent without
/// depth, the near outer wall and the far inner wall blend in triangle order, which shows as shards. For drawing only,
/// the inner surface is left out. No vertex moves, and the contact surface used to place points is a separate mesh.
public enum SkinShell {
    /// Without two large parts, one inside the other, the mesh is returned as it is.
    public static func outer(vertices: [SIMD3<Float>], indices: [UInt32]) -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        var parent = Array(0..<vertices.count)
        func root(_ start: Int) -> Int {
            var node = start
            while parent[node] != node { parent[node] = parent[parent[node]]; node = parent[node] }
            return node
        }
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = root(Int(indices[i])), b = root(Int(indices[i + 1])), c = root(Int(indices[i + 2]))
            parent[b] = a
            parent[root(c)] = a
        }
        var counts: [Int: Int] = [:]
        var lower: [Int: SIMD3<Float>] = [:], upper: [Int: SIMD3<Float>] = [:]
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let part = root(Int(indices[i]))
            counts[part, default: 0] += 1
            for corner in indices[i..<(i + 3)] {
                let p = vertices[Int(corner)]
                lower[part] = lower[part].map { pointwiseMin($0, p) } ?? p
                upper[part] = upper[part].map { pointwiseMax($0, p) } ?? p
            }
        }
        let largest = counts.sorted { $0.value > $1.value }.prefix(2).map(\.key)
        let triangles = indices.count / 3
        guard largest.count == 2, largest.allSatisfy({ counts[$0, default: 0] * 4 >= triangles }) else { return (vertices, indices) }
        func holds(_ a: Int, _ b: Int) -> Bool {
            guard let la = lower[a], let ua = upper[a], let lb = lower[b], let ub = upper[b] else { return false }
            return all(la .<= lb) && all(ua .>= ub)
        }
        let inner: Int
        if holds(largest[0], largest[1]) { inner = largest[1] }
        else if holds(largest[1], largest[0]) { inner = largest[0] }
        else { return (vertices, indices) }

        var remap = [Int32](repeating: -1, count: vertices.count)
        var kept: [SIMD3<Float>] = []
        var keptIndices: [UInt32] = []
        keptIndices.reserveCapacity(indices.count)
        for i in stride(from: 0, to: indices.count - 2, by: 3) where root(Int(indices[i])) != inner {
            for corner in indices[i..<(i + 3)] {
                let v = Int(corner)
                if remap[v] < 0 { remap[v] = Int32(kept.count); kept.append(vertices[v]) }
                keptIndices.append(UInt32(remap[v]))
            }
        }
        return (kept, keptIndices)
    }
}
