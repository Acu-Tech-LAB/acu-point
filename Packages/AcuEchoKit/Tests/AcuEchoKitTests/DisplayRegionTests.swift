import Testing
@testable import AcuEchoKit

struct DisplayRegionTests {
    @Test func cropsOutsideButPreservesCrossingTrianglesAndSourceCoordinates() {
        let box = DisplayRegion(minimum: SIMD3(-1,-1,-1), maximum: SIMD3(1,1,1))
        let vertices: [SIMD3<Float>] = [SIMD3(-2,0,0), SIMD3(2,0,0), SIMD3(0,2,0),
                                        SIMD3(10,10,10), SIMD3(11,10,10), SIMD3(10,11,10)]
        let indices: [UInt32] = [0,1,2,3,4,5]
        let mesh = box.crop(vertices: vertices, indices: indices)
        #expect(mesh.vertices == Array(vertices.prefix(3)))
        #expect(mesh.indices == [0,1,2])
        #expect(indices == [0,1,2,3,4,5])
        #expect(vertices.count == 6)
    }
    @Test func remapsSharedVerticesAndAllowsEmptyResults() {
        let box = DisplayRegion(minimum: .zero, maximum: SIMD3(repeating: 1))
        let vertices: [SIMD3<Float>] = [SIMD3(20,20,20),.zero,SIMD3(1,0,0),SIMD3(0,1,0),SIMD3(0,0,1)]
        let mesh = box.crop(vertices: vertices, indices: [1,2,3,1,3,4])
        #expect(mesh.vertices.count == 4)
        #expect(mesh.indices == [0,1,2,0,2,3])
        #expect(box.crop(vertices: vertices, indices: [0,0,0]).indices.isEmpty)
        #expect(box.intersects(minimum: SIMD3(-2,-2,-2), maximum: .zero))
    }

    @Test func heightClippingEndsSkinAtTheRangeAndKeepsInnerTriangles() {
        let region = DisplayRegion(minimum: SIMD3(-100, -100, 0), maximum: SIMD3(100, 100, 10))
        let vertices: [SIMD3<Float>] = [SIMD3(0, 0, 2), SIMD3(5, 0, 2), SIMD3(0, 5, 8), // inside
                                        SIMD3(20, 0, -10), SIMD3(30, 0, 20), SIMD3(20, 5, 20)] // crossing both limits
        let clipped = region.cropClippingHeight(vertices: vertices, indices: [0, 1, 2, 3, 4, 5])
        #expect(clipped.indices.count.isMultiple(of: 3))
        #expect(clipped.indices.allSatisfy { Int($0) < clipped.vertices.count })
        let used = clipped.indices.map { clipped.vertices[Int($0)] }
        #expect(used.allSatisfy { $0.z >= 0 && $0.z <= 10 })
        #expect(used.contains(SIMD3(0, 5, 8)))
        #expect(used.contains { $0.z == 0 } && used.contains { $0.z == 10 })
        #expect(clipped.indices.count > 6)
    }

    @Test func heightClippingDropsTrianglesThatOnlyTouchOutside() {
        let region = DisplayRegion(minimum: SIMD3(-100, -100, 0), maximum: SIMD3(100, 100, 10))
        let vertices: [SIMD3<Float>] = [SIMD3(0, 0, 20), SIMD3(5, 0, 20), SIMD3(0, 5, 30)]
        #expect(region.cropClippingHeight(vertices: vertices, indices: [0, 1, 2]).indices.isEmpty)
    }
}
