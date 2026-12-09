import AcuPointKit
import RealityKit
import SwiftUI
import UIKit

private final class AtlasARView: ARView {
    var onViewportChange: (() -> Void)?
    private var previousSize = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousSize {
            previousSize = bounds.size
            onViewportChange?()
        }
    }
}

/// Point names in screen space: crisp Japanese text at any zoom, drawn above the 3D view.
/// Taps pass through to the scene, which hit-tests `AtlasLabel.rect`.
struct AtlasLabelOverlay: View {
    let state: AtlasLabelState

    var body: some View {
        Canvas { context, _ in
            // Leaders first, so no line runs across another label's text.
            for label in state.labels {
                let color = label.tint ?? AtlasPalette.meridian(label.meridianID)
                let edge = CGPoint(x: min(max(label.anchor.x, label.rect.minX), label.rect.maxX),
                                   y: min(max(label.anchor.y, label.rect.minY), label.rect.maxY))
                var leader = Path()
                leader.move(to: label.anchor); leader.addLine(to: edge)
                context.stroke(leader, with: .color(color), lineWidth: label.tint == nil ? 1 : 2)
                let size = label.dotDiameter
                let dot = CGRect(x: label.anchor.x - size / 2, y: label.anchor.y - size / 2, width: size, height: size)
                context.fill(Path(ellipseIn: dot), with: .color(color))
                context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: size > 7 ? 2 : 1)
            }
            for label in state.labels {
                let color = label.tint ?? AtlasPalette.meridian(label.meridianID)
                let plate = Path(roundedRect: label.rect, cornerRadius: 5)
                context.fill(plate, with: .color(label.isSelected ? color : .white.opacity(0.94)))
                context.stroke(plate, with: .color(color.opacity(0.7)), lineWidth: 0.75)
                let text = Text(label.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(label.isSelected ? .white : color)
                context.draw(text, at: CGPoint(x: label.rect.midX, y: label.rect.midY))
            }
        }
        .allowsHitTesting(false)
    }
}

struct WholeBodyScene: UIViewRepresentable {
    let model: HumanAtlasSession
    let scan: ScanSession
    let renderKey: String
    @Environment(\.scenePhase) private var scenePhase

    func makeCoordinator() -> Coordinator { Coordinator(model: model, scan: scan) }
    func makeUIView(context: Context) -> ARView {
        let view = AtlasARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        SceneMeshStore.configure(view, economical: model.economicalRendering)
        view.environment.background = .color(UIColor(red: 0.91, green: 0.94, blue: 0.93, alpha: 1))
        context.coordinator.install(view)
        view.onViewportChange = { [weak coordinator = context.coordinator] in coordinator?.fitViewport() }
        return view
    }
    func updateUIView(_ view: ARView, context: Context) { view.isHidden = scenePhase != .active; context.coordinator.root.isEnabled = scenePhase == .active; context.coordinator.sync() }
    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) { coordinator.task?.cancel(); uiView.scene.anchors.removeAll(); uiView.isHidden = true; coordinator.model.rendering = false }

    @MainActor final class Coordinator: NSObject {
        let model: HumanAtlasSession
        let scan: ScanSession
        weak var view: ARView?
        let root = AnchorEntity(world: .zero)
        let camera = PerspectiveCamera()
        let overlay = Entity()
        var entities: [String: ModelEntity] = [:]
        var desiredIDs = Set<String>()
        var lastDisplayKey = ""
        var renderGeneration = 0
        var triangleCounts: [String: Int] = [:]
        var task: Task<Void, Never>?
        var lastOverlayKey = ""
        var lastSelection: HumanAtlasSession.Selection?
        var lastOpacity = -1.0
        var snapshotPending = false
        #if DEBUG
        var cacheValidationBaseline: Int?
        var cacheValidationRan = false
        #endif
        var cameraToken = -1
        var labelsDirty = true
        var lastLabelKey = ""
        var labelLocations: [AtlasLocation] = []
        /// Each placed label's rectangle relative to its anchor, kept while the camera moves.
        var labelOffsets: [String: CGRect] = [:]
        var lastRecallFocus: String?
        var target = SIMD3<Float>(0, 0.78, 0.1)
        var distance: Float = 3.4
        var yaw: Float = 0
        var pitch: Float = 0

        init(model: HumanAtlasSession, scan: ScanSession) { self.model = model; self.scan = scan }

        func install(_ view: ARView) {
            self.view = view
            camera.camera.fieldOfViewInDegrees = 36
            camera.camera.fieldOfViewOrientation = .vertical
            root.addChild(camera); root.addChild(overlay)
            for (position, intensity) in [(SIMD3<Float>(1, 2, 2), Float(2200)), (SIMD3<Float>(-1, 1, -2), Float(1500))] {
                let light = DirectionalLight(); light.light.intensity = intensity
                light.look(at: SIMD3(0, 0.8, 0), from: position, relativeTo: nil); root.addChild(light)
            }
            view.scene.addAnchor(root)
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            let orbit = UIPanGestureRecognizer(target: self, action: #selector(orbit(_:)))
            orbit.maximumNumberOfTouches = 1
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.minimumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            for gesture in [tap, orbit, pan, pinch] as [UIGestureRecognizer] { view.addGestureRecognizer(gesture) }
            sync()
        }

        func sync() {
            guard let atlas = model.atlas else { return }
            let wanted = model.visibleStructures
            let ids = Set(wanted.map(\.id))
            SceneMeshStore.configure(view!, economical: model.economicalRendering)
            let displayKey = model.displayKey
            if ids != desiredIDs || displayKey != lastDisplayKey {
                let region = model.displayRegion
                let changedRegion = displayKey != lastDisplayKey
                lastDisplayKey = displayKey
                renderGeneration += 1
                let generation = renderGeneration
                task?.cancel(); desiredIDs = ids
                for id in Array(entities.keys) where changedRegion || !ids.contains(id) {
                    triangleCounts[id] = nil
                    entities.removeValue(forKey: id)?.removeFromParent()
                }
                task = Task { [weak self] in
                    guard let self else { return }
                    self.model.rendering = true
                    self.model.beginRenderMeasurement()
                    let byID = Dictionary(wanted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    // Skin first: the body's outline appears before the structures inside it.
                    let requests = wanted.filter { self.entities[$0.id] == nil }
                        .sorted { $0.tissue == .skin && $1.tissue != .skin }
                        .map { structure in
                            SceneMeshStore.Request(id: structure.id,
                                key: "atlas|\(atlas.packDisplayHashes[structure.primary.packID] ?? "")|\(structure.id)|\(displayKey)|\(structure.tissue == .skin ? "outer" : "whole")",
                                region: region, pickable: structure.tissue != .skin, clipsHeight: true,
                                source: {
                                    let mesh = try atlas.displayMesh(for: structure)
                                    return structure.tissue == .skin ? SkinShell.outer(vertices: mesh.vertices, indices: mesh.indices) : mesh
                                })
                        }
                    var lastCount = ContinuousClock.now
                    await SceneMeshStore.shared.resources(requests) { id, result in
                        guard self.renderGeneration == generation, let structure = byID[id] else { return }
                        do {
                            guard let resource = try result.get() else { return }
                            let entity = ModelEntity(mesh: resource.mesh, materials: [self.material(structure)])
                            self.triangleCounts[structure.id] = resource.triangles
                            entity.name = structure.id
                            // Mesh selection is also available in the exact structure list. Convex pick
                            // shapes are only a UI aid; point placement always uses the skin BVH.
                            if let collision = resource.collision { entity.components.set(collision) }
                            self.entities[structure.id] = entity; self.root.addChild(entity)
                            // The count redraws SwiftUI, too costly for every structure of the whole body.
                            if lastCount.duration(to: .now) > .milliseconds(100) {
                                lastCount = .now
                                self.model.renderedCount = self.entities.count
                            }
                        } catch { self.model.message = "形状を表示できませんでした: \(structure.name)" }
                    }
                    guard !Task.isCancelled else { return }
                    guard self.renderGeneration == generation else { return }
                    self.model.renderedCount = self.entities.count
                    self.model.renderedTriangles = self.triangleCounts.values.reduce(0, +)
                    self.model.rendering = false
                    self.model.endRenderMeasurement()
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--verify-render-cache"), !self.cacheValidationRan {
                        if let baseline = self.cacheValidationBaseline {
                            self.cacheValidationRan = true
                            let regenerated = SceneMeshStore.shared.generations - baseline
                            self.model.message = "描画キャッシュ検証：再生成 \(regenerated)件・再利用 \(self.entities.count)構造"
                            if ProcessInfo.processInfo.arguments.contains("--inspect-still") { self.model.freezeRequested = true }
                        } else {
                            self.cacheValidationBaseline = SceneMeshStore.shared.generations
                            self.lastDisplayKey = ""
                            self.sync()
                        }
                    }
                    #endif
                }
            }
            if model.selection != lastSelection || model.skinOpacity != lastOpacity {
                for structure in wanted { entities[structure.id]?.model?.materials = [material(structure)] }
                lastSelection = model.selection; lastOpacity = model.skinOpacity
            }
            let overlayKey = "\(model.layers.contains(.points))|\(model.layers.contains(.meridians))|\(model.layers.contains(.custom))|\(model.learningSide)|\(model.meridianID ?? "")|\(model.regionID ?? "")|\(model.handFocusSide ?? "")|\(model.learningRegion?.id ?? "")|\(model.pointAccess == nil)|\(model.specialGroup?.id ?? "")|\(model.recallKey)|\(model.displayKey)|\(String(describing: model.selection))|\(scan.acupointRevision)"
            if lastOverlayKey != overlayKey { lastOverlayKey = overlayKey; buildOverlay() }
            if model.cameraToken != cameraToken {
                cameraToken = model.cameraToken
                target = model.cameraTargetMM.map(WorldFrame.point) ?? SIMD3(0, 0.78, 0.1)
                let aspect = max(0.35, Float((view?.bounds.width ?? 500) / max(1, view?.bounds.height ?? 800)))
                let height = Float(model.cameraExtentMM) * 0.001
                // A study range fits its own width plus room for names beside it.
                let regionWidth: Float? = model.learningRegion.map { region -> Float in
                    let span = region.maximumMM.x - region.minimumMM.x
                    return Float(max(150, span * (region.region.isLateral ? 2.2 : 1.3))) * 0.001
                }
                let cunWidth: Float? = model.cunFrameWidthMM.map { Float($0) * 0.001 }
                let width: Float = cunWidth ?? regionWidth ?? (model.cameraTargetMM == nil ? Float(0.75) : height)
                // The title and the bottom controls cover part of the view; fit the body between them.
                let viewHeight = Float(view?.bounds.height ?? 800)
                let bottomInset = bottomLabelInset
                let unobstructed = viewHeight / max(1, viewHeight - Float(Self.labelTopInset + bottomInset))
                distance = max(0.18, max(height, width / aspect) / (2 * tan(.pi / 10)) * 1.06 * unobstructed)
                yaw = model.cameraBack ? .pi : 0; pitch = model.cameraPitch
                // Center the body in the space between the title and the bottom controls.
                let shift = Float((bottomInset - Self.labelTopInset) / 2) / viewHeight * 2 * distance * tan(.pi / 10)
                target -= SIMD3(-sin(yaw) * sin(pitch), cos(pitch), -cos(yaw) * sin(pitch)) * shift
                if let pose = model.restingCamera, pose.token == model.cameraToken {
                    target = pose.target; distance = pose.distance; yaw = pose.yaw; pitch = pose.pitch
                }
            }
            let labelKey = "\(lastOverlayKey)|\(model.showsLabels)|\(model.cameraToken)"
            if labelKey != lastLabelKey { lastLabelKey = labelKey; labelsDirty = true }
            turnTowardRecallFocus()
            updateCamera()
            if model.freezeRequested, !model.rendering, !snapshotPending, let view {
                snapshotPending = true
                model.restingCamera = .init(token: model.cameraToken, target: target, distance: distance, yaw: yaw, pitch: pitch)
                view.snapshot(saveToHDR: false) { [weak self] image in
                    Task { @MainActor in
                        guard let self else { return }
                        self.snapshotPending = false
                        guard self.model.freezeRequested else { return }
                        self.model.freezeRequested = false
                        if let image { self.model.stillImage = image }
                        else { self.model.message = "静止画像を作成できませんでした。再試行できます。" }
                    }
                }
            }
        }

        func fitViewport() {
            cameraToken = -1; labelsDirty = true
            // Refitting returns to the default view, so the asked point may need facing again.
            lastRecallFocus = nil
            sync()
        }

        func material(_ structure: WholeBodyStructure) -> RealityKit.Material {
            if structure.tissue == .skin {
                var material = PhysicallyBasedMaterial()
                // Thin skin over the pale background blends almost to white. A deeper tint keeps it reading as skin.
                let thinness = CGFloat(1 - model.skinOpacity)
                material.baseColor = .init(tint: UIColor(red: 0.82, green: 0.69 - 0.27 * thinness, blue: 0.59 - 0.38 * thinness, alpha: 1))
                material.roughness = 0.9
                // A highlight is not scaled by the opacity, so it would stand out on thin skin.
                material.specular = .init(floatLiteral: 0)
                // Front faces only, so the skin blends once. It writes no depth, so muscles and vessels show through it.
                material.faceCulling = .back
                material.blending = .transparent(opacity: .init(floatLiteral: Float(model.skinOpacity)))
                return material
            }
            if model.selection == .structure(structure.id) || model.anatomyRun != nil { return UnlitMaterial(color: UIColor(red: 0.1, green: 0.8, blue: 0.67, alpha: 1)) }
            return Body3DView.Coordinator.material(for: structure.tissue, isSkin: false)
        }

        func buildOverlay() {
            overlay.children.removeAll()
            if model.cunRun != nil {
                buildCunOverlay()
            } else if model.layerRun != nil {
                if let focus = model.recallFocus {
                    let entity = ModelEntity(mesh: .generateSphere(radius: 0.005), materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(focus.point.meridianID)))])
                    entity.position = WorldFrame.point(focus.positionMM + focus.normal * 4)
                    overlay.addChild(entity)
                }
            } else if model.anatomyRun != nil {
                buildAnatomyOverlay()
            } else if model.layers.contains(.points) {
                let byMeridian = Dictionary(grouping: model.visibleLocations, by: \.point.meridianID)
                for (meridian, locations) in byMeridian {
                    let positions = locations.map { WorldFrame.point($0.positionMM + $0.normal * 3) }
                    if let mesh = atlasDots(positions, radius: model.specialGroup == nil ? 0.003 : 0.008) {
                        overlay.addChild(ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(meridian)))]))
                    }
                }
                var marked: AtlasLocation?
                if case let .point(_, id) = model.selection { marked = model.locations.first { $0.id == id } }
                if let location = model.recallFocus ?? marked {
                    let entity = ModelEntity(mesh: .generateSphere(radius: model.specialGroup == nil ? 0.0035 : 0.009), materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(location.point.meridianID)))])
                    entity.position = WorldFrame.point(location.positionMM + location.normal * 4)
                    overlay.addChild(entity)
                }
                // The points a map question compared need not belong to the group on show.
                if model.mapQuiz != nil {
                    for location in model.recallLabelLocations {
                        let entity = ModelEntity(mesh: .generateSphere(radius: 0.006), materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(location.point.meridianID)))])
                        entity.position = WorldFrame.point(location.positionMM + location.normal * 4)
                        overlay.addChild(entity)
                    }
                }
            }
            if model.layers.contains(.meridians) {
                for path in model.meridianPaths where (model.specialGroup == nil ? model.meridianID == nil || path.id == model.meridianID : path.id == model.meridianID) && model.showsSide(of: path) {
                    if let mesh = atlasSegments(model.displayedVertices(path)) {
                        overlay.addChild(ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(path.id)))]))
                    }
                }
            }
            if model.layers.contains(.custom) {
                for point in scan.treatmentPoints {
                    guard let position = model.userPosition(point) else { continue }
                    if let region = model.displayRegion {
                        let p = SIMD3<Float>(position)
                        guard region.intersects(minimum: p, maximum: p) else { continue }
                    }
                    let selected = model.selection == .custom(point.id)
                    let marker = ModelEntity(mesh: .generateSphere(radius: selected ? 0.007 : 0.0045),
                        materials: [UnlitMaterial(color: selected ? .systemOrange : UIColor(Theme.accent))])
                    marker.position = WorldFrame.point(position); overlay.addChild(marker)
                }
            }
        }

        /// Nothing until the point step is answered, so the body cannot answer it. Then every point of this muscle.
        private func buildAnatomyOverlay() {
            guard model.anatomyRevealsPoints else { return }
            for location in model.anatomyAnswerLocations {
                let entity = ModelEntity(mesh: .generateSphere(radius: location.point.code == model.anatomyRun?.drill?.code ? 0.006 : 0.004),
                                         materials: [UnlitMaterial(color: UIColor(AtlasPalette.meridian(location.point.meridianID)))])
                entity.position = WorldFrame.point(location.positionMM + location.normal * 4)
                overlay.addChild(entity)
            }
        }

        /// The scale, its whole-cun ticks and the candidates. Other points stay hidden: finding the place is the exercise.
        private func buildCunOverlay() {
            guard let run = model.cunRun, run.drill != nil, let step = run.step else { return }
            // Fixed high-contrast colours: some meridian colours (yellow, beige) vanish on skin.
            let color = UIColor(CunMarkStyle.scale)        // scale and its cun ticks
            let placedColor = UIColor(CunMarkStyle.placed) // the learner's mark
            let answerColor = UIColor(CunMarkStyle.answer) // the true point
            if let scale = model.cunScale, step.kind != .landmark {
                let lifted = { (tenths: Int) in scale.positions[tenths].map { $0 + scale.normal * 3 } }
                var values: [Double] = []
                for tenths in stride(from: 0, to: scale.top, by: 5) {
                    guard let a = lifted(tenths), let b = lifted(tenths + 5) else { continue }
                    let start = JICStageFrame.stagePoint(a), end = JICStageFrame.stagePoint(b)
                    values += [start.x, start.y, start.z, end.x, end.y, end.z]
                }
                if let mesh = atlasSegments(values) { overlay.addChild(ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])) }
                // The span step asks how many cun the scale is: its ticks would answer by counting.
                if step.kind != .span || run.pick != nil {
                    let ticks = stride(from: 0, through: scale.top, by: 10).compactMap(lifted).map(WorldFrame.point)
                    if let mesh = atlasDots(ticks, radius: 0.0040) { overlay.addChild(ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])) }
                }
                // The learner's mark on the scale; after answering it stays beside the true point.
                if step.kind == .place, let placed = model.shownPlacementTenths.flatMap(lifted).map(WorldFrame.point),
                   let mesh = atlasDots([placed], radius: 0.0080) {
                    overlay.addChild(ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: placedColor)]))
                }
            }
            if model.cunRevealsPoint, let target = model.recallFocus {
                let entity = ModelEntity(mesh: .generateSphere(radius: 0.008), materials: [UnlitMaterial(color: answerColor)])
                entity.position = WorldFrame.point(target.positionMM + target.normal * 4)
                overlay.addChild(entity)
            }
        }

        func updateCamera() {
            let offset = SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
            camera.look(at: target, from: target + offset, relativeTo: nil)
            updateLabels()
        }

        /// Keeps the camera where it is unless the asked point faces away.
        private func turnTowardRecallFocus() {
            let focus = model.recallFocus
            guard focus?.id != lastRecallFocus else { return }
            lastRecallFocus = focus?.id
            guard let focus else { return }
            let normal = simd_normalize(WorldFrame.vector(focus.normal))
            let toCamera = SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
            guard simd_dot(normal, toCamera) < 0.25 else { return }
            yaw = atan2(normal.x, normal.z)
            pitch = max(-1.35, min(1.35, asin(max(-1, min(1, normal.y)))))
            labelsDirty = true
        }

        static let labelTopInset: CGFloat = 76
        static let labelBottomInset: CGFloat = 124
        /// A map question keeps no controls over the scene, and on a phone the scene is short.
        private var bottomLabelInset: CGFloat { model.usesQuizPanel ? 12 : Self.labelBottomInset }
        private static let labelFontSize: CGFloat = 12
        private static let maximumLabeledPoints = 120

        /// Same pinhole as `ray(_:)`, without waiting for the next rendered frame.
        private func screenPoint(_ world: SIMD3<Float>, cameraPosition: SIMD3<Float>, orientation: simd_quatf, size: CGSize) -> CGPoint? {
            let local = orientation.inverse.act(world - cameraPosition)
            guard local.z < -0.001 else { return nil }
            let t = tan(Float(camera.camera.fieldOfViewInDegrees) * .pi / 360)
            let aspect = Float(size.width / size.height)
            return CGPoint(x: CGFloat((local.x / -local.z / (t * aspect) + 1) / 2) * size.width,
                           y: CGFloat((1 - local.y / -local.z / t) / 2) * size.height)
        }

        /// A full layout runs when the scope or a settled camera changes. While a gesture is moving,
        /// labels keep their spot relative to the point, so they don't reshuffle under the finger.
        func updateLabels() {
            let state = model.labelState
            guard let view, view.bounds.width > 0, view.bounds.height > 0,
                  model.showsLabels, model.layers.contains(.points), let atlas = model.atlas else {
                if !state.labels.isEmpty { state.labels = [] }
                state.hiddenCount = 0; state.isTooDense = false
                return
            }
            let size = view.bounds.size
            let cameraPosition = camera.position(relativeTo: nil), orientation = camera.orientation(relativeTo: nil)
            var selectedID: String?
            if case let .point(_, id) = model.selection { selectedID = id }
            if let focus = model.recallFocus { selectedID = focus.id }
            if labelsDirty, !gestureActive { labelLocations = model.isQuizzing ? model.recallLabelLocations : model.visibleLocations }
            let visible = labelLocations.compactMap { location -> (location: AtlasLocation, screen: CGPoint)? in
                let world = WorldFrame.point(location.positionMM + location.normal * 3)
                guard location.id == selectedID || simd_dot(WorldFrame.vector(location.normal), cameraPosition - world) > 0,
                      let screen = screenPoint(world, cameraPosition: cameraPosition, orientation: orientation, size: size) else { return nil }
                return (location, screen)
            }
            if labelsDirty, !gestureActive {
                labelsDirty = false
                state.isTooDense = visible.count > Self.maximumLabeledPoints
                labelOffsets = [:]
                if !state.isTooDense {
                    let origin = WorldFrame.packPoint(cameraPosition)
                    let region = model.displayRegion
                    let anchors = visible.filter { item in
                        if item.location.id == selectedID { return true }
                        // Skin outside the displayed range is not drawn, so it hides nothing.
                        let delta = item.location.positionMM - origin
                        let length = (delta * delta).sum().squareRoot()
                        guard length > 8, let hit = atlas.contactSurface.firstHit(ray: .init(origin: origin, direction: delta / length), maximumDistance: length - 6) else { return true }
                        guard let region else { return false }
                        let p = SIMD3<Float>(hit.position)
                        return !region.intersects(minimum: p, maximum: p)
                    }.map { item in
                        AtlasLabelLayout.Anchor(id: item.location.id, point: item.screen,
                            size: CGSize(width: CGFloat(model.labelText(for: item.location).count) * Self.labelFontSize + 10, height: Self.labelFontSize + 6),
                            isSelected: item.location.id == selectedID)
                    }
                    let bounds = CGRect(x: 6, y: Self.labelTopInset, width: size.width - 12, height: size.height - Self.labelTopInset - bottomLabelInset)
                    let placed = AtlasLabelLayout.place(anchors, in: bounds)
                    for anchor in anchors {
                        if let rect = placed[anchor.id] { labelOffsets[anchor.id] = rect.offsetBy(dx: -anchor.point.x, dy: -anchor.point.y) }
                    }
                    state.hiddenCount = max(0, anchors.count - placed.count)
                } else { state.hiddenCount = 0 }
            }
            let cunStyled = model.cunRun != nil
            state.labels = visible.compactMap { item in
                guard let offset = labelOffsets[item.location.id] else { return nil }
                var label = AtlasLabel(id: item.location.id, name: model.labelText(for: item.location), meridianID: item.location.point.meridianID,
                                       anchor: item.screen, rect: offset.offsetBy(dx: item.screen.x, dy: item.screen.y),
                                       isSelected: item.location.id == selectedID, location: item.location)
                if cunStyled { (label.tint, label.dotDiameter) = CunMarkStyle.style(id: item.location.id) }
                return label
            }
        }

        private var gestureActive = false
        private func trackGesture(_ recognizer: UIGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed: gestureActive = true
            default:
                gestureActive = false
                labelsDirty = true
            }
        }
        func ray(_ point: CGPoint) -> ContactRay? {
            guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
            let t = tan(Float(camera.camera.fieldOfViewInDegrees) * .pi / 360)
            let local = simd_normalize(SIMD3<Float>((Float(point.x / view.bounds.width) * 2 - 1) * t * Float(view.bounds.width / view.bounds.height),
                                                   (1 - Float(point.y / view.bounds.height) * 2) * t, -1))
            return .init(origin: WorldFrame.packPoint(camera.position(relativeTo: nil)),
                         direction: WorldFrame.packVector(camera.orientation(relativeTo: nil).act(local)))
        }
        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard let view, let atlas = model.atlas, !model.isQuizzing else { return }
            let p = recognizer.location(in: view)
            if model.interaction == .place {
                guard let ray = ray(p), let hit = atlas.contactSurface.firstHit(ray: ray, maximumDistance: 10000) else {
                    model.message = "皮膚の上をタップしてください。"; return
                }
                if let region = model.displayRegion {
                    let position = SIMD3<Float>(hit.position)
                    guard region.intersects(minimum: position, maximum: position) else {
                        model.message = "表示中の皮膚の上をタップしてください。"; return
                    }
                }
                Task { await model.place(hit: hit, scan: scan) }; return
            }
            if let label = model.labelState.labels.first(where: { model.labelsVisible && $0.rect.contains(p) }) {
                model.select(point: label.location.point, locationID: label.location.id); return
            }
            if model.layers.contains(.points) {
                let candidates = model.visibleLocations.compactMap { location -> (AtlasLocation, CGFloat)? in
                    guard let screen = view.project(WorldFrame.point(location.positionMM)) else { return nil }
                    let normal = WorldFrame.vector(location.normal)
                    guard simd_dot(normal, camera.position(relativeTo: nil) - WorldFrame.point(location.positionMM)) > 0 else { return nil }
                    return (location, hypot(screen.x - p.x, screen.y - p.y))
                }
                if let nearest = candidates.min(by: { $0.1 < $1.1 }), nearest.1 < 18 {
                    model.select(point: nearest.0.point, locationID: nearest.0.id); return
                }
            }
            if model.layers.contains(.custom) {
                for point in scan.treatmentPoints {
                    if let position = model.userPosition(point), let screen = view.project(WorldFrame.point(position)), hypot(screen.x - p.x, screen.y - p.y) < 18 {
                        model.selection = .custom(point.id); return
                    }
                }
            }
            if let entity = view.entity(at: p), let structure = atlas.structures.first(where: { $0.id == entity.name }) { model.select(structure: structure) }
        }
        @objc func orbit(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            let t = g.translation(in: view)
            yaw -= Float(t.x) * 0.008; pitch = max(-1.35, min(1.35, pitch + Float(t.y) * 0.008))
            g.setTranslation(.zero, in: view); trackGesture(g); updateCamera()
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            let t = g.translation(in: view)
            let right = camera.orientation(relativeTo: nil).act(SIMD3<Float>(1, 0, 0))
            let up = camera.orientation(relativeTo: nil).act(SIMD3<Float>(0, 1, 0))
            target += (-right * Float(t.x) + up * Float(t.y)) * distance * 0.0015
            g.setTranslation(.zero, in: view); trackGesture(g); updateCamera()
        }
        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            distance = max(0.12, min(8, distance / Float(g.scale))); g.scale = 1; trackGesture(g); updateCamera()
        }
    }
}

private func atlasNormals(_ positions: [SIMD3<Float>], _ indices: [UInt32]) -> [SIMD3<Float>] {
    var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
    for i in stride(from: 0, to: indices.count, by: 3) {
        let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
        let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
        normals[a] += n; normals[b] += n; normals[c] += n
    }
    return normals.map { simd_length($0) > 1e-10 ? simd_normalize($0) : SIMD3(0, 1, 0) }
}

@MainActor private func atlasDots(_ centers: [SIMD3<Float>], radius: Float) -> MeshResource? {
    guard !centers.isEmpty else { return nil }
    let directions: [SIMD3<Float>] = [SIMD3(1,0,0), SIMD3(-1,0,0), SIMD3(0,1,0), SIMD3(0,-1,0), SIMD3(0,0,1), SIMD3(0,0,-1)]
    let faces: [UInt32] = [2,4,0,2,1,4,2,5,1,2,0,5,3,0,4,3,4,1,3,1,5,3,5,0]
    var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
    for center in centers {
        let offset = UInt32(positions.count)
        positions += directions.map { center + $0 * radius }; indices += faces.map { offset + $0 }
    }
    var descriptor = MeshDescriptor(name: "whole-body-acupoints")
    descriptor.positions = MeshBuffers.Positions(positions); descriptor.primitives = .triangles(indices)
    return try? MeshResource.generate(from: [descriptor])
}

/// Each pair is an independent segment, matching upstream THREE.LineSegments topology.
@MainActor private func atlasSegments(_ values: [Double]) -> MeshResource? {
    guard values.count.isMultiple(of: 6), !values.isEmpty else { return nil }
    var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
    for i in stride(from: 0, to: values.count, by: 6) {
        let a = WorldFrame.point(JICStageFrame.pointMM(SIMD3(values[i], values[i + 1], values[i + 2])))
        let b = WorldFrame.point(JICStageFrame.pointMM(SIMD3(values[i + 3], values[i + 4], values[i + 5])))
        guard simd_length(b - a) > 1e-8 else { continue }
        let direction = simd_normalize(b - a)
        let reference: SIMD3<Float> = abs(direction.y) > 0.9 ? SIMD3(1,0,0) : SIMD3(0,1,0)
        let u = simd_normalize(simd_cross(direction, reference)) * 0.0008
        let v = simd_normalize(simd_cross(direction, u)) * 0.0008
        let offset = UInt32(positions.count)
        for p in [a,b] { positions += [p + u + v, p - u + v, p - u - v, p + u - v] }
        for edge in 0..<4 {
            let next = (edge + 1) % 4
            indices += [edge, next, edge + 4, next, next + 4, edge + 4].map { offset + UInt32($0) }
        }
    }
    guard !indices.isEmpty else { return nil }
    var descriptor = MeshDescriptor(name: "meridian-segments")
    descriptor.positions = MeshBuffers.Positions(positions); descriptor.primitives = .triangles(indices)
    return try? MeshResource.generate(from: [descriptor])
}
