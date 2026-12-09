import AcuPointKit
import RealityKit
import UIKit
import os

/// Reusable GPU resources, independent of a SwiftUI screen's lifetime. No anatomy is persisted.
@MainActor final class SceneMeshStore {
    static let shared = SceneMeshStore()
    @MainActor struct Resource: Sendable { let mesh: MeshResource; let triangles: Int; let collision: CollisionComponent? }
    struct Request: Sendable {
        let id: String
        let key: String
        let region: DisplayRegion?
        let pickable: Bool
        let clipsHeight: Bool
        let source: @Sendable () throws -> (vertices: [SIMD3<Float>], indices: [UInt32])
    }
    private struct Prepared: Sendable { let positions: [SIMD3<Float>]; let normals: [SIMD3<Float>]; let indices: [UInt32] }
    private final class Entry: NSObject {
        let value: Resource
        init(_ value: Resource) { self.value = value }
    }
    private let cache = NSCache<NSString, Entry>()
    private var pending: [String: Task<Resource?, Error>] = [:]
    private let logger = Logger(subsystem: "miyamotonao.acupoints", category: "MeshCache")
    private var warning: NSObjectProtocol?
    private(set) var generations = 0
    private(set) var hits = 0
    private init() {
        cache.totalCostLimit = 96 * 1024 * 1024
        warning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cache.removeAllObjects() }
        }
    }
    func resource(key: String, region: DisplayRegion? = nil, pickable: Bool = false, clipsHeight: Bool = false,
                  source: @escaping @Sendable () throws -> (vertices: [SIMD3<Float>], indices: [UInt32])) async throws -> Resource? {
        if let value = cached(key) { return value }
        if let task = pending[key] { return try await task.value }
        let task = Task<Resource?, Error> {
            let prepared = try await Task.detached(priority: .userInitiated) {
                try Self.prepare(region: region, clipsHeight: clipsHeight, source: source)
            }.value
            return try self.finish(key: key, pickable: pickable, prepared: prepared)
        }
        pending[key] = task
        defer { pending[key] = nil }
        return try await task.value
    }

    /// Prepares many meshes side by side and hands each to `deliver` as it finishes, so the order
    /// follows finishing, not `requests`. Main-thread work yields regularly so the view keeps drawing.
    func resources(_ requests: [Request], deliver: (String, Result<Resource?, Error>) -> Void) async {
        var waiting: [Request] = []
        for request in requests {
            if let value = cached(request.key) { deliver(request.id, .success(value)) } else { waiting.append(request) }
        }
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        var lastYield = ContinuousClock.now
        await withTaskGroup(of: (Request, Result<Prepared, Error>).self) { group in
            var next = waiting.makeIterator()
            func add() -> Bool {
                guard let request = next.next() else { return false }
                group.addTask(priority: .userInitiated) {
                    (request, Result { try Self.prepare(region: request.region, clipsHeight: request.clipsHeight, source: request.source) })
                }
                return true
            }
            for _ in 0..<width where !add() { break }
            while let (request, prepared) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); return }
                deliver(request.id, prepared.flatMap { value in Result { try self.finish(key: request.key, pickable: request.pickable, prepared: value) } })
                _ = add()
                if lastYield.duration(to: .now) > .milliseconds(8) {
                    await Task.yield()
                    lastYield = .now
                }
            }
        }
    }

    private func cached(_ key: String) -> Resource? {
        guard let value = cache.object(forKey: key as NSString)?.value else { return nil }
        hits += 1; logger.debug("Mesh cache hit \(key, privacy: .public)")
        return value
    }

    private nonisolated static func prepare(region: DisplayRegion?, clipsHeight: Bool,
                                            source: @Sendable () throws -> (vertices: [SIMD3<Float>], indices: [UInt32])) throws -> Prepared {
        let raw = try source()
        let mesh = region.map {
            clipsHeight ? $0.cropClippingHeight(vertices: raw.vertices, indices: raw.indices) : $0.crop(vertices: raw.vertices, indices: raw.indices)
        } ?? raw
        let positions = mesh.vertices.map { WorldFrame.point(SIMD3(Double($0.x), Double($0.y), Double($0.z))) }
        // Some source display meshes duplicate vertices at every face. Share only
        // shading normals at identical positions; keep geometry and triangle IDs intact.
        var shared: [SIMD3<Float>: Int] = [:]
        shared.reserveCapacity(positions.count)
        let slots = positions.map { position -> Int in
            if let slot = shared[position] { return slot }
            let slot = shared.count
            shared[position] = slot
            return slot
        }
        var accumulated = [SIMD3<Float>](repeating: .zero, count: shared.count)
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = Int(mesh.indices[i]), b = Int(mesh.indices[i+1]), c = Int(mesh.indices[i+2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            accumulated[slots[a]] += n; accumulated[slots[b]] += n; accumulated[slots[c]] += n
        }
        let normals = slots.map { slot -> SIMD3<Float> in
            let n = accumulated[slot]
            return simd_length_squared(n) > 1e-20 ? simd_normalize(n) : SIMD3(0, 1, 0)
        }
        return Prepared(positions: positions, normals: normals, indices: mesh.indices)
    }

    private func finish(key: String, pickable: Bool, prepared: Prepared) throws -> Resource? {
        guard !prepared.indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: key)
        descriptor.positions = MeshBuffers.Positions(prepared.positions)
        descriptor.normals = MeshBuffers.Normals(prepared.normals)
        descriptor.primitives = .triangles(prepared.indices)
        let mesh = try MeshResource.generate(from: [descriptor])
        var collision: CollisionComponent?
        if pickable {
            let pickingEntity = ModelEntity(mesh: mesh)
            pickingEntity.generateCollisionShapes(recursive: false)
            collision = pickingEntity.components[CollisionComponent.self]
        }
        let resource = Resource(mesh: mesh, triangles: prepared.indices.count / 3, collision: collision)
        generations += 1
        logger.debug("Mesh generated \(key, privacy: .public): \(resource.triangles) triangles")
        // Approximate CPU/GPU copies; NSCache may evict sooner under memory pressure.
        cache.setObject(Entry(resource), forKey: key as NSString, cost: prepared.positions.count * 48 + prepared.indices.count * 8)
        return resource
    }
    static func configure(_ view: ARView, economical: Bool) {
        view.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disableCameraGrain])
        view.contentScaleFactor = economical ? 1 : UIScreen.main.scale
    }
}
