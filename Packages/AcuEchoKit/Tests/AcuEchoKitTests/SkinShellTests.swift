import Testing
import simd
@testable import AcuEchoKit

struct SkinShellTests {
    /// A closed box as twelve triangles, added after `base` vertices.
    private func box(_ half: Float, base: UInt32 = 0) -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        var vertices: [SIMD3<Float>] = []
        for x in [-half, half] { for y in [-half, half] { for z in [-half, half] { vertices.append(SIMD3(x, y, z)) } } }
        let faces: [UInt32] = [0,1,3, 0,3,2, 4,6,7, 4,7,5, 0,4,5, 0,5,1, 2,3,7, 2,7,6, 0,2,6, 0,6,4, 1,5,7, 1,7,3]
        return (vertices, faces.map { $0 + base })
    }

    @Test func innerSurfaceIsLeftOut() {
        let outer = box(10), inner = box(8, base: 8)
        let result = SkinShell.outer(vertices: outer.vertices + inner.vertices, indices: outer.indices + inner.indices)
        #expect(result.indices.count == 36)
        #expect(result.vertices.count == 8)
        #expect(result.vertices.allSatisfy { abs($0.x) == 10 })
    }

    @Test func orderOfThePartsDoesNotMatter() {
        let inner = box(8), outer = box(10, base: 8)
        let result = SkinShell.outer(vertices: inner.vertices + outer.vertices, indices: inner.indices + outer.indices)
        #expect(result.vertices.allSatisfy { abs($0.x) == 10 })
    }

    @Test func positionsAreNotMoved() {
        let outer = box(10), inner = box(8, base: 8)
        let all = outer.vertices + inner.vertices
        let result = SkinShell.outer(vertices: all, indices: outer.indices + inner.indices)
        for (i, index) in result.indices.enumerated() {
            #expect(result.vertices[Int(index)] == outer.vertices[Int(outer.indices[i])])
        }
    }

    @Test func aSingleSurfaceIsReturnedUnchanged() {
        let single = box(10)
        let result = SkinShell.outer(vertices: single.vertices, indices: single.indices)
        #expect(result.indices == single.indices)
    }

    @Test func partsSideBySideAreKept() {
        let a = box(5)
        let b = box(5, base: 8)
        let moved = b.vertices.map { $0 + SIMD3<Float>(100, 0, 0) }
        let result = SkinShell.outer(vertices: a.vertices + moved, indices: a.indices + b.indices)
        #expect(result.indices.count == 72)
    }
}
