import RealityKit
import SwiftUI
import UIKit

/// Pack frame (BodyParts3D mm, Z up) <-> RealityKit world (m, Y up). A pure rotation (-90° about X)
/// plus scale; handedness is preserved. Anterior (-Y in the pack) faces the default camera (+Z).
enum WorldFrame {
    static func point(_ p: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(p.x), Float(p.z), Float(-p.y)) * 0.001 }
    static func vector(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.z), Float(-v.y)) }
    static func packPoint(_ w: SIMD3<Float>) -> SIMD3<Double> { SIMD3(Double(w.x), Double(-w.z), Double(w.y)) * 1000 }
    static func packVector(_ w: SIMD3<Float>) -> SIMD3<Double> { SIMD3(Double(w.x), Double(-w.z), Double(w.y)) }
}

struct AcupointLabel: Identifiable {
    let id: String
    let name: String
    let meridianID: String
    let anchor: CGPoint
    let rect: CGRect
    let isFocus: Bool
}

@MainActor @Observable
final class AcupointLabelState {
    var labels: [AcupointLabel] = []
}

/// Point names in screen space: crisp Japanese text at any zoom, drawn above the 3D view.
struct AcupointLabelOverlay: View {
    let state: AcupointLabelState

    var body: some View {
        // Read here: a read inside the Canvas closure does not redraw when the labels change.
        let labels = state.labels
        Canvas { context, _ in
            // Leaders first, so no line runs across another label's text.
            for label in labels {
                let edge = CGPoint(x: min(max(label.anchor.x, label.rect.minX), label.rect.maxX),
                                   y: min(max(label.anchor.y, label.rect.minY), label.rect.maxY))
                var leader = Path()
                leader.move(to: label.anchor); leader.addLine(to: edge)
                context.stroke(leader, with: .color(AtlasPalette.meridian(label.meridianID)), lineWidth: 1)
            }
            for label in labels {
                let color = AtlasPalette.meridian(label.meridianID)
                let plate = Path(roundedRect: label.rect, cornerRadius: 5)
                context.fill(plate, with: .color(label.isFocus ? Theme.accent : .white.opacity(0.94)))
                context.stroke(plate, with: .color(color), lineWidth: label.isFocus ? 1.5 : 1)
                let text = Text(label.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(label.isFocus ? Color.white : color)
                context.draw(text, at: CGPoint(x: label.rect.midX, y: label.rect.midY))
            }
        }
        .allowsHitTesting(false)
    }
}

/// SwiftUI does not call `updateUIView` when only the view's size changes, and labels need the size.
private final class LabeledARView: ARView {
    var onResize: (() -> Void)?
    private var previousSize = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousSize {
            previousSize = bounds.size
            onResize?()
        }
    }
}

struct Body3DView: UIViewRepresentable {
    @Environment(\.scenePhase) private var scenePhase
    let session: ScanSession
    // Explicit inputs so SwiftUI re-runs updateUIView when any of them change.
    let revision: Int
    let selection: Int?
    let skinVisible: Bool
    let resetToken: Int
    let zoomLevel: Int
    let overviewToken: Int
    let acupointRevision: Int
    var showAcupointNames = false

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> ARView {
        let view = LabeledARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.onResize = { [weak coordinator = context.coordinator] in coordinator?.updateLabels() }
        view.clipsToBounds = true
        SceneMeshStore.configure(view, economical: true)
        view.environment.background = .color(UIColor(red: 0.89, green: 0.91, blue: 0.92, alpha: 1))
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        view.isHidden = scenePhase != .active
        context.coordinator.root.isEnabled = scenePhase == .active
        context.coordinator.showNames = showAcupointNames
        context.coordinator.sync()
    }
    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.buildTask?.cancel(); view.scene.anchors.removeAll(); view.isHidden = true
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let session: ScanSession
        weak var view: ARView?
        let root = AnchorEntity(world: .zero)
        let camera = PerspectiveCamera()
        var structureEntities: [Int: ModelEntity] = [:]
        var acupointEntities: [UUID: Entity] = [:]
        var standardDots: ModelEntity?
        /// The names drawn over the view; the 3D title on the selected point stands in for them when off.
        var showNames = false { didSet { if showNames != oldValue { labelLayoutKey = ""; selectedTitle?.isEnabled = !showNames; updateLabels() } } }
        private var labelPoints: [ProjectedStandardAcupoint] = []
        private var selectedTitle: Entity?
        var selectedStandardDot = Entity()
        var baseMaterials: [Int: RealityKit.Material] = [:]
        let probe = Entity()
        var builtPackVersion: String?
        var buildTask: Task<Void, Never>?
        var lastState: ProbeState?
        var lastSelection: Int?
        var lastSkinVisible = true
        var lastResetToken = -1
        var lastZoomLevel = 0
        var lastOverviewToken = 0
        var lastAcupointRevision = -1
        var lastAcupointPackID: String?
        // orbit camera (independent of the probe)
        var target = SIMD3<Float>(0, 0.2, 0)
        var yaw: Float = 0
        var pitch: Float = 0.12
        var distance: Float = 0.75

        init(session: ScanSession) { self.session = session }

        func install(in view: ARView) {
            self.view = view
            camera.camera.fieldOfViewInDegrees = 40
            camera.camera.fieldOfViewOrientation = .vertical
            root.addChild(camera)
            let light = DirectionalLight()
            light.light.intensity = 2500
            light.look(at: .zero, from: SIMD3(0.4, 1.2, 1.0), relativeTo: nil)
            root.addChild(light)
            let fill = DirectionalLight()
            fill.light.intensity = 900
            fill.look(at: .zero, from: SIMD3(-0.8, 0.3, -0.6), relativeTo: nil)
            root.addChild(fill)
            root.addChild(probe)
            view.scene.addAnchor(root)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            let orbit = UIPanGestureRecognizer(target: self, action: #selector(handleOrbit(_:)))
            orbit.minimumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            for g in [tap, pan, orbit, pinch] as [UIGestureRecognizer] { g.delegate = self; view.addGestureRecognizer(g) }
            sync()
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: sync with the session

        func sync() {
            guard let pack = session.pack else { return }
            let geometryKey = "\(pack.id)|\(pack.manifest.displaySHA256)|\(String(describing: session.lessonDisplayRegion))"
            if builtPackVersion != geometryKey { build(pack: pack, version: geometryKey) }
            if lastAcupointRevision != session.acupointRevision || lastAcupointPackID != geometryKey {
                updateAcupoints(pack: pack)
                lastAcupointRevision = session.acupointRevision
                lastAcupointPackID = geometryKey
            }
            if session.cameraResetToken != lastResetToken {
                lastResetToken = session.cameraResetToken
                if let s = session.state { frameCamera(on: s, pack: pack) }
            }
            if session.overviewToken != lastOverviewToken {
                let initialLesson = lastOverviewToken < 0 && session.screen == .lesson
                lastOverviewToken = session.overviewToken
                if !initialLesson { frameWholeRegion(pack: pack) }
            }
            if session.state != lastState, let s = session.state { updateProbe(s, pack: pack); lastState = s }
            if session.selectedIndex != lastSelection { updateSelection(); lastSelection = session.selectedIndex }
            if session.skinVisible != lastSkinVisible {
                lastSkinVisible = session.skinVisible
                structureEntities[pack.skinIndex]?.isEnabled = session.skinVisible
            }
            if session.zoomLevel != lastZoomLevel {
                distance = max(0.12, min(2.2, distance * pow(0.8, Float(session.zoomLevel - lastZoomLevel))))
                lastZoomLevel = session.zoomLevel
            }
            updateCamera()
        }

        private func build(pack: AnatomyPack, version: String) {
            let region = session.lessonDisplayRegion
            let skinRegion = session.lessonSkinRegion
            builtPackVersion = version
            buildTask?.cancel()
            structureEntities.values.forEach { $0.removeFromParent() }
            structureEntities = [:]; baseMaterials = [:]
            buildTask = Task { [weak self] in
                guard let self else { return }
                for s in pack.structures {
                    guard !Task.isCancelled else { return }
                    let bounds = pack.manifest.structures[s.index].boundsMM
                    let isSkin = s.index == pack.skinIndex
                    if !isSkin, let region, !region.intersects(minimum: SIMD3(Float(bounds.min[0]), Float(bounds.min[1]), Float(bounds.min[2])), maximum: SIMD3(Float(bounds.max[0]), Float(bounds.max[1]), Float(bounds.max[2]))) { continue }
                    let structureRegion = isSkin ? skinRegion : region
                    let key = "section|\(pack.manifest.displaySHA256)|\(s.id)|\(String(describing: structureRegion))|\(isSkin ? "outer" : "whole")"
                    guard let resource = try? await SceneMeshStore.shared.resource(key: key, region: structureRegion, clipsHeight: isSkin && skinRegion != nil, source: {
                        let mesh = pack.displayMesh(s.index)
                        return isSkin ? SkinShell.outer(vertices: mesh.vertices, indices: mesh.indices) : mesh
                    }) else { continue }
                    guard !Task.isCancelled, self.builtPackVersion == version else { return }
                    let material = Self.material(for: s.tissue, isSkin: s.index == pack.skinIndex)
                    let entity = ModelEntity(mesh: resource.mesh, materials: [material])
                    self.baseMaterials[s.index] = material
                    self.structureEntities[s.index] = entity
                    self.root.addChild(entity)
                    entity.isEnabled = s.index != pack.skinIndex || self.session.skinVisible
                    self.updateSelection()
                    await Task.yield()
                }
            }
            buildProbeModel()
        }

        static func material(for tissue: TissueKind, isSkin: Bool) -> RealityKit.Material {
            if isSkin {
                var m = PhysicallyBasedMaterial()
                m.baseColor = .init(tint: UIColor(red: 0.86, green: 0.74, blue: 0.66, alpha: 1))
                m.roughness = 0.8
                m.specular = .init(floatLiteral: 0)
                m.blending = .transparent(opacity: .init(floatLiteral: 0.22))
                return m
            }
            let c = EchoRenderer.schematicColor(tissue)
            if tissue == .air || tissue == .fluid {
                // lungs / airways / cavity fluid: translucent so heart, vessels and ribs stay visible through them
                var m = PhysicallyBasedMaterial()
                m.baseColor = .init(tint: UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1))
                m.roughness = 0.7
                m.blending = .transparent(opacity: .init(floatLiteral: tissue == .air ? 0.28 : 0.45))
                return m
            }
            return SimpleMaterial(color: UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1), roughness: 0.6, isMetallic: false)
        }

        private func buildProbeModel() {
            probe.children.removeAll()
            // housing: 42 mm (lens width) x 70 mm (height, away from skin) x 12 mm (thickness)
            let housing = ModelEntity(mesh: .generateBox(size: SIMD3(0.042, 0.07, 0.012), cornerRadius: 0.004),
                                      materials: [SimpleMaterial(color: UIColor(white: 0.15, alpha: 1), roughness: 0.4, isMetallic: false)])
            housing.position = SIMD3(0, 0.036, 0)
            let lens = ModelEntity(mesh: .generateBox(size: SIMD3(0.040, 0.002, 0.010)),
                                   materials: [SimpleMaterial(color: UIColor(red: 0.2, green: 0.85, blue: 0.75, alpha: 1), roughness: 0.3, isMetallic: false)])
            lens.position = SIMD3(0, 0.001, 0)
            var planeMaterial = UnlitMaterial(color: UIColor(red: 0.2, green: 0.85, blue: 0.85, alpha: 1))
            planeMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.28))
            let plane = ModelEntity(mesh: .generatePlane(width: 0.040, height: 0.040), materials: [planeMaterial])
            plane.name = "scanPlane"
            probe.addChild(housing); probe.addChild(lens); probe.addChild(plane)
        }

        private func updateAcupoints(pack: AnatomyPack) {
            acupointEntities.values.forEach { $0.removeFromParent() }
            acupointEntities.removeAll()
            standardDots?.removeFromParent()
            standardDots = nil
            selectedStandardDot.removeFromParent()
            selectedStandardDot = Entity()
            for point in session.treatmentPoints where point.customAttributes["packID"] == pack.id {
                guard let position = point.positionMM, position.isFinite else { continue }
                let attached = point.surfaceAttachment.map {
                    $0.meshID == pack.manifest.contactSurfaceStructureID &&
                    $0.meshVersionOrHash == pack.manifest.computeSHA256 &&
                    $0.coordinateTransformID == pack.manifest.coordinateFrameID && $0.barycentric.count == 3
                } ?? false
                let importedMapped = point.customAttributes["positionMapped"] == "true"
                guard attached || importedMapped else { continue }
                let anchor = Entity()
                anchor.position = WorldFrame.point(SIMD3(position.x, position.y, position.z))
                let marker = ModelEntity(mesh: .generateSphere(radius: 0.006),
                    materials: [UnlitMaterial(color: importedMapped && !attached
                        ? UIColor(red: 1, green: 0.62, blue: 0.12, alpha: 1)
                        : UIColor(red: 0.95, green: 0.22, blue: 0.16, alpha: 1))])
                marker.name = "acupoint-marker"
                anchor.addChild(marker)
                let labelMesh = MeshResource.generateText(point.name,
                    extrusionDepth: 0.0002, font: .boldSystemFont(ofSize: 12),
                    containerFrame: .zero, alignment: .center, lineBreakMode: .byTruncatingTail)
                let label = ModelEntity(mesh: labelMesh, materials: [UnlitMaterial(color: .white)])
                label.scale = SIMD3(repeating: 0.001)
                label.position = SIMD3(-0.018, 0.009, 0)
                anchor.addChild(label)
                root.addChild(anchor)
                acupointEntities[point.id] = anchor
            }

            let standardPoints = session.projectedStandardAcupoints.filter { point in
                if let region = session.lessonDisplayRegion {
                    let p = SIMD3<Float>(point.positionMM)
                    guard region.intersects(minimum: p, maximum: p) else { return false }
                }
                return point.anatomyPackID == pack.id &&
                point.attachment.meshID == pack.manifest.contactSurfaceStructureID &&
                point.attachment.meshVersionOrHash == pack.manifest.computeSHA256 &&
                point.attachment.coordinateTransformID == pack.manifest.coordinateFrameID
            }
            labelPoints = standardPoints
            labelLayoutKey = ""
            if let cloud = pointCloud(standardPoints.filter { $0.id != session.selectedStandardAcupointID }) {
                let entity = ModelEntity(mesh: cloud,
                    materials: [UnlitMaterial(color: UIColor(red: 0.91, green: 0.20, blue: 0.17, alpha: 1))])
                root.addChild(entity)
                standardDots = entity
            }
            if let selected = standardPoints.first(where: { $0.id == session.selectedStandardAcupointID }) {
                let anchor = Entity()
                anchor.position = WorldFrame.point(selected.positionMM + selected.outwardNormal * 2)
                let marker = ModelEntity(mesh: .generateSphere(radius: 0.007),
                    materials: [UnlitMaterial(color: UIColor(red: 1, green: 0.73, blue: 0.12, alpha: 1))])
                anchor.addChild(marker)
                let title = "\(selected.source.code)  \(selected.source.displayName)"
                let labelMesh = MeshResource.generateText(title, extrusionDepth: 0.0002,
                    font: .boldSystemFont(ofSize: 12), containerFrame: .zero,
                    alignment: .center, lineBreakMode: .byTruncatingTail)
                let label = ModelEntity(mesh: labelMesh, materials: [UnlitMaterial(color: .white)])
                label.scale = SIMD3(repeating: 0.001)
                label.position = SIMD3(-0.035, 0.011, 0)
                label.isEnabled = !showNames
                selectedTitle = label
                anchor.addChild(label)
                root.addChild(anchor)
                selectedStandardDot = anchor
            }
        }

        private func pointCloud(_ points: [ProjectedStandardAcupoint]) -> MeshResource? {
            guard !points.isEmpty else { return nil }
            let directions: [SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
            let faces = [[2, 0, 4], [2, 4, 1], [2, 1, 5], [2, 5, 0], [3, 4, 0], [3, 1, 4], [3, 5, 1], [3, 0, 5]]
            let radius: Float = 0.0038
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var indices: [UInt32] = []
            positions.reserveCapacity(points.count * 6)
            normals.reserveCapacity(points.count * 6)
            indices.reserveCapacity(points.count * 24)
            for point in points {
                let center = WorldFrame.point(point.positionMM + point.outwardNormal * 1.5)
                let base = UInt32(positions.count)
                for direction in directions {
                    positions.append(center + direction * radius)
                    normals.append(direction)
                }
                for face in faces {
                    let a = directions[face[0]], b = directions[face[1]], c = directions[face[2]]
                    let normal = simd_cross(b - a, c - a)
                    let order = simd_dot(normal, a + b + c) >= 0 ? face : [face[0], face[2], face[1]]
                    indices.append(contentsOf: order.map { base + UInt32($0) })
                }
            }
            var descriptor = MeshDescriptor(name: "standard-acupoint-markers")
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.normals = MeshBuffers.Normals(normals)
            descriptor.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [descriptor])
        }

        private func updateProbe(_ state: ProbeState, pack: AnatomyPack) {
            let a = ProbeKinematics.axes(pack: pack, state: state)
            // local x -> width, y -> out of the body (-depth), z -> lens thickness (plane normal)
            let x = WorldFrame.vector(a.width), y = WorldFrame.vector(-a.depth), z = WorldFrame.vector(a.lateral)
            probe.orientation = simd_quatf(simd_float3x3(columns: (x, y, z)))
            probe.position = WorldFrame.point(state.contactMM)
            if let plane = probe.children.first(where: { $0.name == "scanPlane" }) as? ModelEntity {
                let w = Float(state.apertureMM) * 0.001, d = Float(state.depthMM) * 0.001
                plane.model?.mesh = .generatePlane(width: w, height: d)
                plane.position = SIMD3(0, -d / 2, 0)
            }
        }

        private func updateSelection() {
            for (index, entity) in structureEntities {
                guard let base = baseMaterials[index] else { continue }
                if index == session.selectedIndex {
                    var m = UnlitMaterial(color: UIColor(red: 0.25, green: 0.95, blue: 0.9, alpha: 1))
                    m.blending = .opaque
                    entity.model?.materials = [m]
                } else {
                    entity.model?.materials = [base]
                }
            }
        }

        // MARK: camera

        private func frameCamera(on state: ProbeState, pack: AnatomyPack) {
            target = WorldFrame.point(state.contactMM)
            let outward = WorldFrame.vector(state.outwardNormal)
            yaw = atan2(outward.x, outward.z)
            pitch = max(-1.3, min(1.3, asin(outward.y)))
            distance = session.lessonDisplayRegion == nil ? 0.55 : 0.42
        }

        /// Front view that fits every structure of the pack (skin excluded).
        private func frameWholeRegion(pack: AnatomyPack) {
            var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
            for s in pack.structures where s.index != pack.skinIndex {
                lo = SIMD3(min(lo.x, s.boundsMin.x), min(lo.y, s.boundsMin.y), min(lo.z, s.boundsMin.z))
                hi = SIMD3(max(hi.x, s.boundsMax.x), max(hi.y, s.boundsMax.y), max(hi.z, s.boundsMax.z))
            }
            guard lo.x.isFinite else { return }
            target = WorldFrame.point((lo + hi) / 2)
            let extent = Float(max(hi.x - lo.x, hi.z - lo.z)) * 0.001 // width/height seen from the front
            let fov = Float(camera.camera.fieldOfViewInDegrees) * .pi / 180
            distance = max(0.3, min(2.2, extent / (2 * tan(fov / 2)) * 1.15))
            yaw = 0      // camera on the anterior side
            pitch = 0.05
            updateCamera()
        }

        private func updateCamera() {
            let offset = SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
            camera.look(at: target, from: target + offset, relativeTo: nil)
            updateLabels()
        }

        // MARK: point names

        // Clear of the switches over the 3D view.
        private static let labelTopInset: CGFloat = 60
        private static let labelBottomInset: CGFloat = 8
        private static let labelFontSize: CGFloat = 12
        private var labelLayoutKey = ""
        private var labelOffsets: [String: CGRect] = [:]
        private var gestureActive = false

        private func screenPoint(_ world: SIMD3<Float>, cameraPosition: SIMD3<Float>, orientation: simd_quatf, size: CGSize) -> CGPoint? {
            let local = orientation.inverse.act(world - cameraPosition)
            guard local.z < -0.001 else { return nil }
            let t = tan(Float(camera.camera.fieldOfViewInDegrees) * .pi / 360)
            let aspect = Float(size.width / size.height)
            return CGPoint(x: CGFloat((local.x / -local.z / (t * aspect) + 1) / 2) * size.width,
                           y: CGFloat((1 - local.y / -local.z / t) / 2) * size.height)
        }

        /// A full layout runs when the view has settled. While a gesture moves the camera, labels keep their
        /// spot relative to the point, so they don't reshuffle under the finger.
        func updateLabels() {
            let state = session.acupointLabels
            guard showNames, let view, view.bounds.width > 0, view.bounds.height > 0, let pack = session.pack else {
                if !state.labels.isEmpty { state.labels = [] }
                labelLayoutKey = ""
                return
            }
            let size = view.bounds.size
            let position = camera.position(relativeTo: nil), orientation = camera.orientation(relativeTo: nil)
            let focusID = session.selectedStandardAcupointID
            let visible = labelPoints.compactMap { point -> (point: ProjectedStandardAcupoint, screen: CGPoint)? in
                let world = WorldFrame.point(point.positionMM + point.outwardNormal * 1.5)
                guard point.id == focusID || simd_dot(WorldFrame.vector(point.outwardNormal), position - world) > 0,
                      let screen = screenPoint(world, cameraPosition: position, orientation: orientation, size: size),
                      screen.x >= 0, screen.y >= 0, screen.x <= size.width, screen.y <= size.height else { return nil }
                return (point, screen)
            }
            let key = "\(position)|\(orientation.vector)|\(size)|\(focusID ?? "")|\(labelPoints.count)"
            if key != labelLayoutKey, !gestureActive {
                labelLayoutKey = key
                labelOffsets = [:]
                let origin = WorldFrame.packPoint(position)
                let anchors = visible.filter { item in
                    if item.point.id == focusID { return true }
                    // The skin nearer than the point hides it: the far side of a limb or the head.
                    let delta = item.point.positionMM - origin
                    let length = (delta * delta).sum().squareRoot()
                    return length > 8 && pack.contactSurface.firstHit(ray: .init(origin: origin, direction: delta / length), maximumDistance: length - 6) == nil
                }.map { item in
                    AtlasLabelLayout.Anchor(id: item.point.id, point: item.screen,
                        size: CGSize(width: CGFloat(item.point.source.displayName.count) * Self.labelFontSize + 10, height: Self.labelFontSize + 6),
                        isSelected: item.point.id == focusID)
                }
                let bounds = CGRect(x: 6, y: Self.labelTopInset, width: size.width - 12, height: size.height - Self.labelTopInset - Self.labelBottomInset)
                let placed = AtlasLabelLayout.place(anchors, in: bounds)
                for anchor in anchors {
                    if let rect = placed[anchor.id] { labelOffsets[anchor.id] = rect.offsetBy(dx: -anchor.point.x, dy: -anchor.point.y) }
                }
            }
            state.labels = visible.compactMap { item in
                guard let offset = labelOffsets[item.point.id] else { return nil }
                return AcupointLabel(id: item.point.id, name: item.point.source.displayName, meridianID: item.point.source.meridianID,
                                     anchor: item.screen, rect: offset.offsetBy(dx: item.screen.x, dy: item.screen.y), isFocus: item.point.id == focusID)
            }
        }

        private func trackGesture(_ recognizer: UIGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed: gestureActive = true
            default: gestureActive = false
            }
        }

        // MARK: gestures

        /// Ray through a screen point from our own camera (vertical FOV set in install), so it does not
        /// depend on AR-session state. Converted to the pack's mm frame.
        private func probeRay(at point: CGPoint) -> (SIMD3<Double>, SIMD3<Double>)? {
            guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
            let aspect = Float(view.bounds.width / view.bounds.height)
            let t = tan(Float(camera.camera.fieldOfViewInDegrees) * .pi / 360)
            let nx = Float(point.x / view.bounds.width) * 2 - 1
            let ny = 1 - Float(point.y / view.bounds.height) * 2
            let local = simd_normalize(SIMD3<Float>(nx * t * aspect, ny * t, -1))
            let world = camera.orientation(relativeTo: nil).act(local)
            let origin = camera.position(relativeTo: nil)
            return (WorldFrame.packPoint(origin), WorldFrame.packVector(world))
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let v = view, v.bounds.contains(g.location(in: v)) else { return }
            guard let view, let ray = probeRay(at: g.location(in: view)) else { return }
            switch session.interaction {
            case .probe: session.place(rayOriginMM: ray.0, directionMM: ray.1)
            case .acupoint: Task { await session.placeAcupoint(rayOriginMM: ray.0, directionMM: ray.1) }
            case .camera: break
            }
            sync()
        }

        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            if session.interaction == .probe {
                guard let ray = probeRay(at: g.location(in: view)) else { return }
                session.place(rayOriginMM: ray.0, directionMM: ray.1)
            } else {
                trackGesture(g)
                let t = g.translation(in: view)
                yaw -= Float(t.x) * 0.008
                pitch = max(-1.3, min(1.3, pitch + Float(t.y) * 0.008))
                g.setTranslation(.zero, in: view)
            }
            sync()
        }

        @objc func handleOrbit(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            trackGesture(g)
            let t = g.translation(in: view)
            yaw -= Float(t.x) * 0.008
            pitch = max(-1.3, min(1.3, pitch + Float(t.y) * 0.008))
            g.setTranslation(.zero, in: view)
            updateCamera()
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            trackGesture(g)
            distance = max(0.12, min(2.2, distance / Float(g.scale)))
            g.scale = 1
            updateCamera()
        }

        func zoom(_ factor: Float) { distance = max(0.12, min(2.2, distance * factor)); updateCamera() }
    }
}

private func vertexNormals(_ p: [SIMD3<Float>], _ indices: [UInt32]) -> [SIMD3<Float>] {
    var n = [SIMD3<Float>](repeating: .zero, count: p.count)
    var i = 0
    while i + 2 < indices.count {
        let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
        let f = simd_cross(p[b] - p[a], p[c] - p[a])
        n[a] += f; n[b] += f; n[c] += f
        i += 3
    }
    return n.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
}
