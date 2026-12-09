import CoreGraphics
import Foundation
import Observation
import AcuPointKit

/// Single owner of scan state. The 3D probe, the section image, labels and selection all come
/// from the same `state`/`revision`, and only the latest probe state is computed (coalesced).
@MainActor
@Observable
final class ScanSession {
    enum Load: Equatable { case loading, ready, failed(String) }
    enum Interaction: String, CaseIterable, Identifiable { case probe = "プローブ", camera = "視点", acupoint = "経穴配置"; var id: String { rawValue } }
    nonisolated static let depthPresetsMM: [Double] = [20, 30, 40, 50, 60, 80]

    struct PackEntry: Identifiable, Hashable {
        let id: String
        let title: String
        let group: String
        let presets: [AnatomyPackManifest.Preset]
    }

    private(set) var load: Load = .loading
    private(set) var catalog: [PackEntry] = []
    /// Decoded once at launch and shared with the whole-body atlas.
    private(set) var manifests: [String: AnatomyPackManifest] = [:]
    private(set) var pack: AnatomyPack?
    private var cache: [String: AnatomyPack] = [:]
    private var cacheOrder: [String] = []
    private var pendingPacks: [String: Task<AnatomyPack, Error>] = [:]
    private(set) var preset: AnatomyPackManifest.Preset?
    private(set) var state: ProbeState?
    private(set) var revision = 0
    private(set) var frame: SectionFrame?
    private(set) var image: CGImage?
    private(set) var isComputing = false
    private(set) var notice: String?

    /// Screen modes offered in the UI: エコー and ラベル付き. Grey/colour is a separate switch used by both.
    static let screenModes: [SectionDisplayMode] = [.echo, .labeled]
    var mode: SectionDisplayMode = .echo { didSet { rerender() } }
    /// Colour separation (muscle orange, artery red, vein blue, nerve yellow) on top of the echo image.
    var colorize = false { didSet { rerender() } }
    private var renderMode: SectionDisplayMode { colorize ? .color : .echo }
    var gain: Double = 1.0 { didSet { rerender() } }
    var selectedIndex: Int? { didSet { rerender() } }
    var frozen = false
    var interaction: Interaction = .probe
    var skinVisible = true
    var stepMM: Double = 5
    /// Bumped to ask the 3D view to frame the probe again.
    private(set) var cameraResetToken = 0
    /// Each step zooms the 3D camera by 0.8x (positive) or 1.25x (negative).
    var zoomLevel = 0
    var acupointName = ""
    private(set) var treatmentPoints: [TreatmentPoint] = []
    private(set) var acupointRevision = 0
    private(set) var standardAcupointCatalog: StandardAcupointCatalogFile?
    private(set) var projectedStandardAcupoints: [ProjectedStandardAcupoint] = []
    private(set) var selectedStandardAcupointID: String?
    private var wholeBodyLocations: [AtlasLocation]?
    private var wholeBodyPackHashes: [String: String] = [:]
    private var activationGeneration = 0

    enum LessonObservation: Equatable { case idle, loading, ready, unavailable(String) }
    private(set) var learningPointID: String?
    private(set) var learningLocationID: String?
    private(set) var learningObservation: LessonObservation = .idle
    private(set) var learningReferenceState: ProbeState?
    private(set) var learningProfile: SectionLearningProfileResult?
    private(set) var learningVicinity: PointCenteredCylinder?

    private var lessonPreparation: Task<Void, Never>?
    private var lessonPreparationKey: String?
    var localAnatomyDisplay = true
    /// Point names over the lesson's 3D view. Off until the learner asks for them.
    var showLessonAcupointNames = false
    let acupointLabels = AcupointLabelState()
    var lessonDisplayRegion: DisplayRegion? {
        guard screen == .lesson, localAnatomyDisplay, let vicinity = learningVicinity else { return nil }
        let start = vicinity.surfacePointMM
        let end = start + vicinity.inwardAxis * (state?.depthMM ?? 40)
        var lo = SIMD3<Float>(), hi = SIMD3<Float>()
        for axis in 0..<3 {
            let radial = vicinity.radiusMM * sqrt(max(0, 1 - vicinity.inwardAxis[axis] * vicinity.inwardAxis[axis])) + 20
            lo[axis] = Float(min(start[axis], end[axis]) - radial)
            hi[axis] = Float(max(start[axis], end[axis]) + radial)
        }
        return DisplayRegion(minimum: lo, maximum: hi)
    }
    /// Skin is shown over the whole body part, so the reader can tell where and which way they are looking,
    /// while the other structures stay around the point. The skin is one mesh, so this costs little and is
    /// shared by every point of the part.
    var lessonSkinRegion: DisplayRegion? {
        guard lessonDisplayRegion != nil, let box = pack?.manifest.regionBoxMM, box.min.count == 3, box.max.count == 3 else {
            return lessonDisplayRegion
        }
        return DisplayRegion(minimum: SIMD3(box.min.map(Float.init)), maximum: SIMD3(box.max.map(Float.init)))
    }
    var learningPoint: StandardAcupointCatalogFile.Point? {
        standardAcupointCatalog?.points.first { $0.id == learningPointID }
    }
    var learningSide: String {
        learningPoint?.locations.first { $0.id == learningLocationID }?.side
            ?? (learningPoint?.midline == true ? "midline" : "unspecified")
    }
    var learningKey: String { "\(learningPointID ?? "")/\(learningLocationID ?? "unplaced")" }
    var learningAtReference: Bool {
        guard let reference = learningReferenceState, let state else { return false }
        let delta = state.contactMM - reference.contactMM
        return vectorDot(delta, delta) < 0.01 && abs(state.rotationDegrees) < 0.01 && abs(state.tiltDegrees) < 0.01
    }

    func startLesson(point: StandardAcupointCatalogFile.Point, locationID: String? = nil) {
        if screen == .lesson, learningPointID == point.id,
           locationID == nil || learningLocationID == locationID { return }
        lessonPreparation?.cancel(); lessonPreparation = nil; lessonPreparationKey = nil
        // A point picked from the list inside a lesson may lie outside the atlas the first lesson came from.
        if screen == .lesson { returnScreen = .home }
        learningPointID = point.id
        learningLocationID = point.locations.first(where: { $0.id == locationID })?.id
            ?? point.locations.first(where: { $0.side == "right" })?.id ?? point.locations.first?.id
        learningReferenceState = nil; learningProfile = nil; learningVicinity = nil; learningObservation = .idle
        enterDetail(.lesson)
    }

    func changeLearningLocation(_ id: String) {
        guard learningPoint?.locations.contains(where: { $0.id == id }) == true else { return }
        lessonPreparation?.cancel(); lessonPreparation = nil; lessonPreparationKey = nil
        learningLocationID = id
        learningReferenceState = nil; learningProfile = nil; learningVicinity = nil; learningObservation = .idle
    }

    func prepareLessonObservation() async {
        guard learningObservation != .ready else { return }
        let key = learningKey
        if lessonPreparationKey == key, let pending = lessonPreparation { await pending.value; return }
        lessonPreparation?.cancel()
        lessonPreparationKey = key
        // Screen transitions can cancel SwiftUI's .task while the same lesson is still
        // visible. Own and coalesce preparation here; validate key and screen before publication.
        let pending = Task { await self.buildLessonObservation() }
        lessonPreparation = pending
        await pending.value
        if lessonPreparationKey == key { lessonPreparation = nil; lessonPreparationKey = nil }
    }

    private func buildLessonObservation() async {
        guard learningObservation != .loading, let point = learningPoint else { return }
        guard let locationID = learningLocationID,
              let packID = StandardAcupointProjector.packID(for: point, locationID: locationID) else {
            learningObservation = .unavailable("この経穴の外皮膚上の配置はありません。教科書の位置と関連解剖を学習できます。")
            return
        }
        let key = learningKey
        learningObservation = .loading
        guard await activate(packID: packID), learningKey == key, screen == .lesson, !Task.isCancelled else {
            if learningKey == key {
                if case let .failed(message) = load { learningObservation = .unavailable(message) }
                else { learningObservation = .unavailable("観察データを準備できませんでした。再試行できます。") }
            }
            return
        }
        guard let projected = projectedStandardAcupoints.first(where: { $0.source.id == point.id && $0.locationID == locationID }),
              let activePack = pack else {
            learningObservation = .unavailable("この位置を皮膚へ投影できませんでした。テキストの学習は続けられます。")
            return
        }
        let surfacePointMM = projected.positionMM
        let inwardAxis = -projected.outwardNormal
        let vicinity = await Task.detached(priority: .userInitiated) {
            PointCenteredCylinderAnalyzer.analyze(
                pointKey: key, surfacePointMM: surfacePointMM, inwardAxis: inwardAxis,
                radiusMM: 30, maximumDepthMM: Self.depthPresetsMM.max() ?? 80,
                structures: activePack.structures, meshes: activePack.sectionMeshes,
                skinStructureID: activePack.structures[activePack.skinIndex].id
            )
        }.value
        guard learningKey == key, screen == .lesson, !Task.isCancelled else { return }
        learningVicinity = vicinity
        let reference = ProbeState(contactMM: projected.positionMM, outwardNormal: projected.outwardNormal,
                                   rotationDegrees: 0, tiltDegrees: 0, apertureMM: 40, depthMM: 40)
        learningReferenceState = reference
        selectedStandardAcupointID = projected.id; selectedIndex = nil
        frame = nil; image = nil; learningProfile = nil
        frozen = false; preset = nil; interaction = .camera; mode = .labeled; colorize = true
        learningObservation = .ready
        set(reference)
        cameraResetToken += 1; acupointRevision += 1
    }

    func restoreLessonReference() {
        guard let reference = learningReferenceState else { return }
        frozen = false; interaction = .camera; selectedIndex = nil
        set(reference); cameraResetToken += 1
    }

    /// Shared skin arrays have already been checked by WholeBodyAtlas. Section workspaces use
    /// exactly the same point positions; only their legacy pack attachment envelope changes.
    func useWholeBodyLocations(_ locations: [AtlasLocation], packHashes: [String: String]) {
        wholeBodyLocations = locations
        wholeBodyPackHashes = packHashes
    }

    let pointRepository: AcupointRepository?

    init() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AcuPoints/user-data.json")
        pointRepository = try? AcupointRepository(fileURL: url,
            metadata: .init(updatedAt: ISO8601DateFormatter().string(from: Date())))
        standardAcupointCatalog = LoadMetrics.measure("catalog decode") { StandardAcupointCatalogFile.load() }
        if let pointRepository { Task { await reloadTreatmentPoints(from: pointRepository) } }
    }

    private func reloadTreatmentPoints(from repository: AcupointRepository) async {
        treatmentPoints = await repository.currentArchive().treatmentPoints.sorted { $0.updatedAt > $1.updatedAt }
        acupointRevision += 1
    }

    func refreshTreatmentPoints() async {
        if let pointRepository { await reloadTreatmentPoints(from: pointRepository) }
    }

    func resetCamera() { cameraResetToken += 1 }
    /// Bumped to ask the 3D view to frame the whole region (all structures of the pack) from the front.
    private(set) var overviewToken = 0
    func showWholeRegion() { overviewToken += 1 }

    private var pending = false

    private var packsBase: URL? { Bundle.main.url(forResource: "AnatomyPacks", withExtension: nil) }

    // MARK: app flow (splash -> home -> workspace)

    enum Screen: Equatable { case splash, home, atlas, workspace, lesson }
    private(set) var screen: Screen = .splash
    /// Where a lesson or the scan workspace returns to.
    private var returnScreen: Screen = .home
    private func enterDetail(_ next: Screen) {
        if screen == .home || screen == .atlas { returnScreen = screen }
        screen = next
    }
    /// Splash progress (0...1) and the step being performed, shown while data loads.
    private(set) var launchProgress: Double = 0
    private(set) var launchStep = "起動しています"
    private(set) var launchError: String?
    /// Searchable structure names across all packs (built from manifests, no geometry loaded).
    private(set) var structureIndex: [StructureEntry] = []

    struct StructureEntry: Identifiable, Hashable {
        let id: String          // packID/structureID
        let packID: String
        let packTitle: String
        let structureID: String
        let name: String
        let tissueJA: String
    }

    struct LastVisit: Codable, Equatable { let packID: String; let presetID: String; let title: String }
    private(set) var lastVisit: LastVisit? = {
        // Per-device convenience only; absence is normal (first launch, cleared data).
        guard let data = UserDefaults.standard.data(forKey: "acupoints.lastVisit") else { return nil }
        return try? JSONDecoder().decode(LastVisit.self, from: data)
    }()

    private func rememberVisit() {
        guard let pack, let preset else { return }
        let visit = LastVisit(packID: pack.id, presetID: preset.id, title: preset.title)
        lastVisit = visit
        if let data = try? JSONEncoder().encode(visit) { UserDefaults.standard.set(data, forKey: "acupoints.lastVisit") }
    }

    /// Splash work: read the catalog (titles, presets, structure names) and preload the pack the user
    /// is most likely to open first, so Home -> workspace is immediate.
    func launch() async {
        guard screen == .splash, catalog.isEmpty else { return }
        LoadMetrics.milestone("launch task started")
        guard let base = packsBase else { launchError = "解剖データ（AnatomyPacks）がアプリに含まれていません。"; return }
        launchStep = "解剖データの目録を確認しています"
        launchProgress = 0.08
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        let manifestSpan = LoadMetrics.begin("launch manifests")
        let loaded: [(PackEntry, [StructureEntry], AnatomyPackManifest)] = await Task.detached {
            ids.compactMap { id -> (PackEntry, [StructureEntry], AnatomyPackManifest)? in
                guard let data = try? Data(contentsOf: base.appendingPathComponent(id).appendingPathComponent("manifest.json")),
                      let m = try? JSONDecoder().decode(AnatomyPackManifest.self, from: data) else { return nil }
                let entry = PackEntry(id: id, title: m.title, group: m.group ?? m.title, presets: m.presets)
                let names = m.structures.filter { $0.tissueKind != "skin" }.map {
                    StructureEntry(id: "\(id)/\($0.structureID)", packID: id, packTitle: m.title, structureID: $0.structureID,
                                   name: $0.nameJA ?? $0.nameEN, tissueJA: $0.tissueJA)
                }
                return (entry, names, m)
            }
        }.value
        manifestSpan.end()
        manifests = Dictionary(uniqueKeysWithValues: zip(loaded.map(\.0.id), loaded.map(\.2)))
        let groupOrder = ["上肢", "頭頸部", "胸部・背部", "腹部・骨盤", "下肢"]
        catalog = loaded.map(\.0).sorted {
            let g0 = groupOrder.firstIndex(of: $0.group) ?? 99, g1 = groupOrder.firstIndex(of: $1.group) ?? 99
            return g0 != g1 ? g0 < g1 : $0.id < $1.id
        }
        structureIndex = loaded.flatMap(\.1)
        launchProgress = 0.25
        guard !catalog.isEmpty else { launchError = "走査できる部位がありません。"; return }

        // Home opens without 3D; the atlas and section meshes are loaded on demand.
        launchProgress = 1
        screen = .home
        LoadMetrics.milestone("home shown")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--inspect-") || $0 == "--verify-render-cache" }) { screen = .atlas }
        #endif
    }

    private func loadPack(_ packID: String) async throws -> AnatomyPack {
        if let cached = cache[packID] {
            cacheOrder.removeAll { $0 == packID }; cacheOrder.append(packID)
            return cached
        }
        guard let base = packsBase else { throw AnatomyPackError.missingSkin }
        if let pending = pendingPacks[packID] { return try await pending.value }
        let dir = base.appendingPathComponent(packID)
        let pending = Task.detached(priority: .userInitiated) { try AnatomyPack.load(directory: dir) }
        pendingPacks[packID] = pending
        defer { pendingPacks[packID] = nil }
        let loaded = try await pending.value
        if cache.count >= 2, let oldest = cacheOrder.first {
            cache.removeValue(forKey: oldest); cacheOrder.removeFirst()
        }
        cache[packID] = loaded
        cacheOrder.removeAll { $0 == packID }; cacheOrder.append(packID)
        return loaded
    }

    func goHome() {
        lessonPreparation?.cancel(); lessonPreparation = nil; lessonPreparationKey = nil
        screen = .home
    }
    func showAtlas() { screen = .atlas }
    /// Bumped to ask Home to close every list it had open, so the learner lands on the top of Home.
    private(set) var homeTopToken = 0
    func goHomeTop() {
        goHome()
        homeTopToken += 1
    }
    /// True when the lesson was opened from the 3D atlas, so it can go straight back there.
    var lessonReturnsToAtlas: Bool { screen == .lesson && returnScreen == .atlas }
    func goBack() {
        lessonPreparation?.cancel(); lessonPreparation = nil; lessonPreparationKey = nil
        screen = returnScreen
    }

    func open(packID: String, preset: AnatomyPackManifest.Preset) async {
        enterDetail(.workspace)
        guard await activate(packID: packID) else { return }
        apply(preset: preset)
        rememberVisit()
    }

    /// "全体を見る": open the region with its first scan position, then frame the whole region in 3D.
    func openOverview(packID: String) async {
        enterDetail(.workspace)
        guard await activate(packID: packID), let preset = catalog.first(where: { $0.id == packID })?.presets.first else { return }
        apply(preset: preset)
        rememberVisit()
        overviewToken += 1
    }

    func resumeLastVisit() async {
        guard let visit = lastVisit, let entry = catalog.first(where: { $0.id == visit.packID }),
              let preset = entry.presets.first(where: { $0.id == visit.presetID }) ?? entry.presets.first else { return }
        await open(packID: entry.id, preset: preset)
    }

    /// Opens the pack holding `entry`, places the probe on the nearest skin above that structure and selects it.
    func open(structure entry: StructureEntry) async {
        enterDetail(.workspace)
        guard await activate(packID: entry.packID), let pack,
              let target = pack.structures.first(where: { $0.id == entry.structureID }) else { return }
        let centre = (target.boundsMin + target.boundsMax) / 2
        guard var next = ProbeKinematics.contactNearest(pack: pack, point: centre) else {
            notice = "この構造の上に当てられる体表が見つかりませんでした。"; return
        }
        next.depthMM = state?.depthMM ?? 40
        preset = nil
        frozen = false
        set(next)
        cameraResetToken += 1
        selectedIndex = target.index
    }

    private func activate(packID: String) async -> Bool {
        activationGeneration += 1
        let generation = activationGeneration
        if pack?.id == packID { load = .ready; return true }
        load = .loading
        do {
            let loaded = try await loadPack(packID)
            guard generation == activationGeneration, !Task.isCancelled else { return false }
            pack = loaded
            if let pack, let standardAcupointCatalog {
                if let wholeBodyLocations {
                    guard wholeBodyPackHashes[pack.id] == pack.manifest.computeSHA256 else {
                        throw AnatomyPackError.hashMismatch("shared whole-body skin binding")
                    }
                    projectedStandardAcupoints = wholeBodyLocations.compactMap { location in
                        guard StandardAcupointProjector.packID(for: location.point, locationID: location.id) == pack.id else { return nil }
                        var attachment = location.attachment
                        attachment.meshVersionOrHash = pack.manifest.computeSHA256
                        attachment.coordinateTransformID = pack.manifest.coordinateFrameID
                        return ProjectedStandardAcupoint(source: location.point, locationID: location.sourceLocationID,
                            positionMM: location.positionMM, outwardNormal: location.normal, attachment: attachment, anatomyPackID: pack.id)
                    }
                } else {
                    projectedStandardAcupoints = await Task.detached(priority: .userInitiated) {
                        StandardAcupointProjector.project(standardAcupointCatalog, onto: pack)
                    }.value
                }
                acupointRevision += 1
            }
        } catch {
            load = .failed("解剖データを読み込めませんでした: \(error)")
            return false
        }
        frame = nil
        image = nil
        selectedIndex = nil
        load = .ready
        return true
    }

    func open(acupoint: StandardAcupointCatalogFile.Point, locationID: String? = nil) async {
        let targetPack = locationID.flatMap { StandardAcupointProjector.packID(for: acupoint, locationID: $0) }
            ?? StandardAcupointProjector.packID(for: acupoint)
        guard let packID = targetPack, await activate(packID: packID),
              let projected = projectedStandardAcupoints.first(where: { $0.source.code == acupoint.code && (locationID == nil || $0.locationID == locationID) }) else {
            notice = "この経穴を体表メッシュへ投影できませんでした。"; return
        }
        selectedStandardAcupointID = projected.id
        let prior = state
        let next = ProbeState(contactMM: projected.positionMM, outwardNormal: projected.outwardNormal,
            rotationDegrees: prior?.rotationDegrees ?? 0, tiltDegrees: prior?.tiltDegrees ?? 0,
            apertureMM: prior?.apertureMM ?? 40, depthMM: prior?.depthMM ?? 40)
        frozen = false
        preset = nil
        set(next)
        cameraResetToken += 1
        enterDetail(.workspace)
        acupointRevision += 1
        notice = "\(acupoint.code) — JIC由来の未校正表示です。"
    }

    func apply(preset: AnatomyPackManifest.Preset) {
        guard let pack, var next = ProbeKinematics.preset(pack: pack, preset) else {
            notice = "このプリセットの体表に接触できませんでした。"; return
        }
        next.depthMM = preset.depthMM ?? 40
        self.preset = preset
        frozen = false
        set(next)
        cameraResetToken += 1
    }

    func resetToPreset() { if let preset { apply(preset: preset) } }

    /// Every probe change goes through here: new revision, then compute the latest state only.
    func set(_ next: ProbeState) {
        guard !frozen else { notice = "Freeze中です。解除すると操作できます。"; return }
        state = next
        revision += 1
        notice = nil
        schedule()
    }

    func place(rayOriginMM: SIMD3<Double>, directionMM: SIMD3<Double>) {
        guard let pack, let current = state else { return }
        guard var next = ProbeKinematics.contactFromOutside(pack: pack, origin: rayOriginMM, direction: directionMM) else {
            notice = "体表に当たりませんでした。"; return
        }
        next.rotationDegrees = current.rotationDegrees
        next.tiltDegrees = current.tiltDegrees
        next.apertureMM = current.apertureMM
        next.depthMM = current.depthMM
        set(next)
    }

    /// Adds a user-authored point at the exact skin ray hit and binds it to this pack's mesh triangle.
    func placeAcupoint(rayOriginMM: SIMD3<Double>, directionMM: SIMD3<Double>) async {
        guard let pack else { notice = "先に部位を開いてください。"; return }
        let name = acupointName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { notice = "ポイント名を入力してから人体をタップしてください。"; return }
        guard let hit = pack.contactSurface.firstHit(ray: ContactRay(origin: rayOriginMM, direction: directionMM), maximumDistance: 5000) else {
            notice = "体表に当たりませんでした。"; return
        }
        let triangle = pack.contactSurface.triangles[hit.triangleIndex]
        let a = pack.contactSurface.vertices[triangle.x], b = pack.contactSurface.vertices[triangle.y], c = pack.contactSurface.vertices[triangle.z]
        let v0 = b - a, v1 = c - a, v2 = hit.position - a
        let d00 = vectorDot(v0, v0), d01 = vectorDot(v0, v1), d11 = vectorDot(v1, v1), d20 = vectorDot(v2, v0), d21 = vectorDot(v2, v1)
        let denominator = d00 * d11 - d01 * d01
        guard abs(denominator) > 1e-12 else { notice = "体表メッシュの位置を確定できませんでした。"; return }
        let v = (d11 * d20 - d01 * d21) / denominator
        let w = (d00 * d21 - d01 * d20) / denominator
        let u = 1 - v - w
        let now = ISO8601DateFormatter().string(from: Date())
        let attachment = SurfaceAttachment(meshID: hit.structureID, meshVersionOrHash: pack.manifest.computeSHA256,
            triangleIndex: hit.triangleIndex, barycentric: [u, v, w], coordinateTransformID: pack.manifest.coordinateFrameID,
            precisionMM: nil, calibrationStatus: .unreviewed)
        let point = TreatmentPoint(name: name, category: "経穴・学習ポイント", notes: "人体3D上でユーザーが配置。標準位置として未校正。部位: \(pack.id)",
            createdAt: now, updatedAt: now, positionMM: Point3DMM(x: hit.position.x, y: hit.position.y, z: hit.position.z),
            surfaceAttachment: attachment,
            customAttributes: ["packID": pack.id],
            provenance: DataProvenance(sourceURL: "user://local-3d-placement", author: "local user", version: "1",
                file: "AcuPoints/user-data.json", license: "user-authored", retrievedAt: now))
        guard let pointRepository else { notice = "ポイント保存先を開けませんでした。"; return }
        do {
            try await pointRepository.upsertTreatmentPoint(point)
            await reloadTreatmentPoints(from: pointRepository)
            notice = "「\(name)」を体表に配置しました（未校正）。"
        } catch { notice = "保存できませんでした: \(error.localizedDescription)" }
    }

    func deleteAcupoint(_ point: TreatmentPoint) async {
        guard let pointRepository else { return }
        do {
            try await pointRepository.deleteTreatmentPoint(id: point.id)
            await reloadTreatmentPoints(from: pointRepository)
        } catch { notice = "削除できませんでした: \(error.localizedDescription)" }
    }

    enum Direction { case proximal, distal, medial, lateral }
    func step(_ direction: Direction) {
        guard let pack, let state else { return }
        let vector: SIMD3<Double>
        switch direction {
        case .proximal: vector = pack.limbAxis(near: state.contactMM)
        case .distal: vector = -pack.limbAxis(near: state.contactMM)
        case .medial: vector = pack.medial
        case .lateral: vector = pack.lateral
        }
        if let next = ProbeKinematics.step(pack: pack, state: state, direction: vector, distanceMM: stepMM) { set(next) }
        else { notice = "その方向には体表がありません。" }
    }

    func setRotation(_ degrees: Double) {
        guard var s = state else { return }
        var d = degrees.truncatingRemainder(dividingBy: 360); if d < 0 { d += 360 }
        guard abs(d - s.rotationDegrees) >= 0.5 else { return }
        s.rotationDegrees = d; set(s)
    }

    func setTilt(_ degrees: Double) {
        guard var s = state, abs(degrees - s.tiltDegrees) >= 0.5 else { return }
        s.tiltDegrees = degrees; set(s)
    }

    func setDepth(_ mm: Double) {
        guard var s = state else { return }
        s.depthMM = mm; set(s)
    }

    func toggleFreeze() { frozen.toggle(); notice = nil }

    func select(x: Int, y: Int) {
        guard let frame else { return }
        let hit = frame.ownerIndex(x: x, y: y)
        selectedIndex = (hit == selectedIndex) ? nil : hit
    }

    // MARK: computation

    private func schedule() {
        guard !isComputing else { pending = true; return }
        guard let pack, let state else { return }
        isComputing = true
        let revision = revision, mode = renderMode, gain = gain, highlight = selectedIndex
        Task.detached(priority: .userInitiated) {
            let frame = SectionFrameBuilder.build(pack: pack, state: state, revision: revision, mmPerPixel: max(0.1, state.depthMM / 600))
            let rgba = EchoRenderer.rgba(frame: frame, pack: pack, mode: mode, settings: .init(gain: gain), highlight: highlight)
            await MainActor.run { self.finish(frame: frame, rgba: rgba) }
        }
    }

    private func finish(frame: SectionFrame, rgba: [UInt8]) {
        isComputing = false
        if frame.revision == revision {
            self.frame = frame
            if screen == .lesson { learningProfile = SectionLearningProfile.analyze(frame: frame) }
            if let s = selectedIndex, !frame.stats.contains(where: { $0.index == s }) {
                notice = "選択中の構造はこの断面にありません。"
            }
            image = makeImage(rgba, frame.columns, frame.rows)
        }
        if pending || frame.revision != revision {
            pending = false
            schedule()
        }
    }

    private func rerender() {
        guard let frame, let pack else { return }
        let mode = renderMode, gain = gain, highlight = selectedIndex
        Task.detached(priority: .userInitiated) {
            let rgba = EchoRenderer.rgba(frame: frame, pack: pack, mode: mode, settings: .init(gain: gain), highlight: highlight)
            await MainActor.run {
                guard self.frame?.revision == frame.revision else { return }
                self.image = makeImage(rgba, frame.columns, frame.rows)
            }
        }
    }
}

private func vectorDot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

func makeImage(_ rgba: [UInt8], _ width: Int, _ height: Int) -> CGImage? {
    guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}
