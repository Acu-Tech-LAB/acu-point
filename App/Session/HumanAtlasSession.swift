import SwiftUI
import AcuPointKit
import Foundation
import Observation
import simd
import UIKit

enum AtlasLayer: String, CaseIterable, Identifiable {
    case skin, bone, muscle, tendon, fascia, artery, vein, nerve, organ, points, meridians, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .skin: "皮膚"
        case .bone: "骨・関節"
        case .muscle: "筋"
        case .tendon: "腱・靭帯"
        case .fascia: "膜"
        case .artery: "動脈"
        case .vein: "静脈"
        case .nerve: "神経"
        case .organ: "臓器・その他"
        case .points: "経穴"
        case .meridians: "経絡"
        case .custom: "独自ポイント"
        }
    }
    var symbol: String {
        switch self {
        case .skin: "figure.stand"
        case .bone: "figure.strengthtraining.traditional"
        case .muscle: "figure.arms.open"
        case .tendon: "link"
        case .fascia: "square.3.layers.3d"
        case .artery, .vein: "drop"
        case .nerve: "bolt.horizontal"
        case .organ: "lungs"
        case .points, .custom: "mappin.and.ellipse"
        case .meridians: "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
    static func layer(for tissue: TissueKind) -> Self {
        switch tissue {
        case .skin: .skin
        case .bone, .cartilage: .bone
        case .muscle: .muscle
        case .tendon: .tendon
        case .fascia: .fascia
        case .artery: .artery
        case .vein: .vein
        case .nerve: .nerve
        default: .organ
        }
    }
}

struct AtlasLocation: Identifiable, Sendable {
    let point: StandardAcupointCatalogFile.Point
    let sourceLocationID: String
    let side: String
    let positionMM: SIMD3<Double>
    let normal: SIMD3<Double>
    let attachment: SurfaceAttachment
    var id: String { sourceLocationID }
    var sideTitle: String { side == "left" ? "左" : side == "right" ? "右" : "正中" }
}

struct AtlasMeridianFile: Decodable, Sendable {
    struct Path: Decodable, Sendable { let id: String; let vertices: [Double] }
    struct Anchor: Decodable, Sendable {
        struct Target: Decodable, Sendable { let position: [Double]; let normal: [Double] }
        let key: String
        let target: Target
    }
    /// A place the text measures from that is not itself a point, such as 腋窩横紋前端.
    struct Landmark: Decodable, Sendable { let name: String; let side: String; let position: [Double]; let normal: [Double] }
    let points: [Anchor]
    let paths: [Path]
    let landmarks: [Landmark]?
    nonisolated static let bundledAnchors: [String: Anchor.Target] = {
        let url = Bundle.main.url(forResource: "jicio-meridian-surface", withExtension: "json", subdirectory: "Resources/Acupoints")
            ?? Bundle.main.url(forResource: "jicio-meridian-surface", withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(Self.self, from: data) else { return [:] }
        return Dictionary(file.points.map { ($0.key, $0.target) }, uniquingKeysWith: { first, _ in first })
    }()
}

/// One drawn point name. Kept apart from the session so camera movement redraws only the label layer.
struct AtlasLabel: Identifiable {
    let id: String
    let name: String
    let meridianID: String
    let anchor: CGPoint
    let rect: CGRect
    let isSelected: Bool
    let location: AtlasLocation
    /// Overrides the meridian colour and dot size, e.g. for the cun scale's marks.
    var tint: Color? = nil
    var dotDiameter: CGFloat = 7
}

/// High-contrast colours for the cun scale: some meridian colours (yellow, beige) vanish on skin.
enum CunMarkStyle {
    static let scale = Color(red: 0.0, green: 0.38, blue: 1.0)
    static let placed = Color(red: 1.0, green: 0.0, blue: 0.55)
    static let answer = Color(red: 0.0, green: 0.72, blue: 0.25)
    /// Colour and dot size for a label shown during cun training.
    static func style(id: String) -> (Color, CGFloat) {
        switch id {
        case "cun-placed": (placed, 18)
        case "cun-zero", "cun-end": (scale, 12)
        default: (answer, 18)
        }
    }
}

@MainActor @Observable
final class AtlasLabelState {
    var labels: [AtlasLabel] = []
    var hiddenCount = 0
    /// Too many points face the camera for names to be readable.
    var isTooDense = false
}

@MainActor @Observable
final class HumanAtlasSession {
    enum Load: Equatable { case idle, loading, ready, failed(String) }
    enum Selection: Equatable { case structure(String), point(String, String?), custom(UUID) }
    enum Interaction: String, CaseIterable { case explore = "観察", place = "ポイント配置" }
    private(set) var load: Load = .idle
    private(set) var atlas: WholeBodyAtlas?
    private(set) var locations: [AtlasLocation] = []
    private(set) var meridianPaths: [AtlasMeridianFile.Path] = []
    /// The app teaches points through what lies under them, so it opens with muscles and vessels under 30% transparent skin.
    static let defaultLayers: Set<AtlasLayer> = [.skin, .muscle, .artery, .vein, .points, .meridians, .custom]
    static let defaultSkinOpacity = 0.7
    var layers = HumanAtlasSession.defaultLayers
    var skinOpacity = HumanAtlasSession.defaultSkinOpacity
    var selection: Selection?
    var meridianID: String?
    var regionID: String?
    /// Precomputed from the projected points. A limb range has one entry per side.
    private(set) var learningRegions: [String: ResolvedLearningRegion] = [:]
    /// Landmarks with no point of their own, in mm, keyed "name|side".
    private var landmarkPositions: [String: SIMD3<Double>] = [:]
    private(set) var learningRegion: ResolvedLearningRegion?
    var learningSide = "right"
    var labelsVisible = true
    let labelState = AtlasLabelState()
    let progress = AtlasStudyProgress()
    let quiz = PointQuizLibrary()
    struct RecallRun: Equatable {
        var session: RecallSession
        let title: String
        var isRevealed = false
        /// Trace only: names already walked stay on the body.
        var traced: [String] = []
        /// Answer-on-the-body quiz: four names to choose from, and the one chosen.
        var choices: [String]?
        var picked: String?
    }
    private(set) var recall: RecallRun?
    /// 要穴マップ: only this kind of point is shown, on the whole body.
    private(set) var specialGroup: SpecialPointGroup?
    struct MapQuizRun: Equatable {
        let title: String
        var questions: [QuizQuestion]
        var index = 0
        var pick: Int?
        var correct = 0
        var answered = 0
        var missed: [QuizQuestion] = []
        var current: QuizQuestion? { questions.indices.contains(index) ? questions[index] : nil }
    }
    private(set) var mapQuiz: MapQuizRun?
    /// 取穴トレーニング: one point worked through in steps on a scale drawn over the bones.
    struct CunRun: Equatable {
        let course: CunCourse
        var mode: CunMode = .ruler
        var drills: [CunDrill]
        var index = 0
        var stepIndex = 0
        var pick: Int?
        var isClean = true
        var cleanCount = 0
        var finished = 0
        var missed: [CunDrill] = []
        /// Points already worked once in this run. A miss comes back a few points later, once.
        var attempted: Set<String> = []
        /// Where the learner put the point, once the place step is answered.
        var placedTenths: Int?
        var isRepeat: Bool { drill.map { attempted.contains($0.code) } ?? false }
        var drill: CunDrill? { drills.indices.contains(index) ? drills[index] : nil }
        var step: CunDrill.Step? { drill.flatMap { $0.steps.indices.contains(stepIndex) ? $0.steps[stepIndex] : nil } }
        var ruler: CunRuler? { drill.flatMap { drill in course.rulers.first { $0.id == drill.rulerID } } }
        var title: String { mode == .ruler ? "物差しトレーニング" : "取穴位置 4択クイズ" }
        @MainActor var tallyKey: String { mode == .ruler ? PointQuizLibrary.cunTrainingKey : PointQuizLibrary.cunChoiceKey }
    }
    /// A scale on the skin of the side on show, tenths of a cun from zero to position. It is display only.
    struct CunScale: Equatable {
        let rulerID: String
        let top: Int
        let positions: [Int: SIMD3<Double>]
        let normal: SIMD3<Double>
    }
    private(set) var cunRun: CunRun?
    /// How wide the camera frames the current scale; nil outside the scale training.
    private(set) var cunFrameWidthMM: Double?
    /// The mark the learner moves along the scale in the place step, in tenths from zero, on 5分 notches.
    var cunPlacementTenths: Int?
    /// 筋の地図: one muscle or nerve lit under the skin, then the point it leads to.
    struct AnatomyRun: Equatable {
        let course: AnatomyCourse
        var drills: [AnatomyDrill]
        var index = 0
        var stepIndex = 0
        var pick: Int?
        var isClean = true
        var cleanCount = 0
        var finished = 0
        var missed: [AnatomyDrill] = []
        var drill: AnatomyDrill? { drills.indices.contains(index) ? drills[index] : nil }
        var step: AnatomyDrill.Step? { drill.flatMap { $0.steps.indices.contains(stepIndex) ? $0.steps[stepIndex] : nil } }
    }
    private(set) var anatomyRun: AnatomyRun?
    /// 重なりスルー: one point, each answer lighting one more kind of tissue under it.
    struct LayerRun: Equatable {
        let course: LayerCourse
        var drills: [LayerDrill]
        var index = 0
        var stepIndex = 0
        var pick: Int?
        var isClean = true
        var cleanCount = 0
        var finished = 0
        var missed: [LayerDrill] = []
        var drill: LayerDrill? { drills.indices.contains(index) ? drills[index] : nil }
        var step: LayerDrill.Step? { drill.flatMap { $0.steps.indices.contains(stepIndex) ? $0.steps[stepIndex] : nil } }
        /// Steps whose tissue is on show: those answered, with the current one once it is.
        var revealedSteps: [LayerDrill.Step] {
            guard let drill else { return [] }
            return Array(drill.steps.prefix(stepIndex + (pick == nil ? 0 : 1)))
        }
    }
    private(set) var layerRun: LayerRun?
    private var anatomyFocus: AtlasLocation?
    private(set) var cunScale: CunScale?
    private var layersBeforeCun: (layers: Set<AtlasLayer>, skinOpacity: Double)?
    var isQuizzing: Bool { recall != nil || mapQuiz != nil || cunRun != nil || anatomyRun != nil || layerRun != nil }
    /// These runs answer in a panel beside or below the scene, so no controls cover the scene.
    var usesQuizPanel: Bool { mapQuiz != nil || cunRun != nil || anatomyRun != nil || layerRun != nil }
    var showsLabels: Bool { labelsVisible || isQuizzing }
    var canStartRecall: Bool { learningRegion != nil || meridianID != nil }
    var recallIsTrace: Bool { meridianID != nil }
    /// Changes whenever the point being asked, or what is shown of it, changes.
    var recallKey: String {
        if let mapQuiz { return "map|\(mapQuiz.questions.count)|\(mapQuiz.index)|\(mapQuiz.pick ?? -1)" }
        if let layerRun { return "layer|\(layerRun.drills.count)|\(layerRun.index)|\(layerRun.stepIndex)|\(layerRun.pick ?? -1)|\(learningSide)" }
        if let anatomyRun { return "anatomy|\(anatomyRun.drills.count)|\(anatomyRun.index)|\(anatomyRun.stepIndex)|\(anatomyRun.pick ?? -1)|\(learningSide)" }
        if let cunRun { return "cun|\(cunRun.drills.count)|\(cunRun.index)|\(cunRun.stepIndex)|\(cunRun.pick ?? -1)|\(shownPlacementTenths ?? -1)|\(learningSide)" }
        guard let recall else { return "" }
        return "\(recall.session.current?.id ?? "finished")|\(recall.isRevealed)|\(recall.traced.count)"
    }
    var recallFocus: AtlasLocation? {
        if let layerRun { return layerRun.drill.flatMap { mapLocation($0.code) } }
        if let anatomyRun {
            guard let drill = anatomyRun.drill else { return nil }
            return anatomyRevealsPoints ? mapLocation(drill.code) : anatomyFocus
        }
        if let cunRun {
            guard let drill = cunRun.drill else { return nil }
            if cunRevealsPoint { return mapLocation(drill.code) }
            return cunScale.flatMap { scale in scale.positions[scale.top / 10 * 5].flatMap { cunMark(id: "cun-focus-\(scale.rulerID)", at: $0) } }
        }
        if let mapQuiz {
            guard let question = mapQuiz.current, let code = question.focusCode, question.marksFocus || mapQuiz.pick != nil else { return nil }
            return mapLocation(code)
        }
        return recall?.session.current.flatMap { item in locations.first { $0.id == item.id } }
    }
    /// The only names shown during recall: the point asked, plus those already walked on a trace.
    var recallLabelLocations: [AtlasLocation] {
        if layerRun != nil { return recallFocus.map { [$0] } ?? [] }
        if anatomyRun != nil { return anatomyRevealsPoints ? anatomyAnswerLocations : [] }
        if cunRun != nil {
            let marks = cunMarks.compactMap { mark in cunScale?.positions[mark.tenths].flatMap { cunMark(id: mark.id, at: $0) } }
            return marks + (cunRevealsPoint ? [recallFocus].compactMap { $0 } : [])
        }
        if let mapQuiz {
            guard let question = mapQuiz.current else { return [] }
            let compared = mapQuiz.pick == nil ? [] : question.comparedCodes.compactMap(mapLocation)
            return (recallFocus.map { [$0] } ?? []) + compared
        }
        guard let recall else { return [] }
        let ids = recall.traced + (recall.session.current.map { [$0.id] } ?? [])
        return ids.compactMap { id in locations.first { $0.id == id } }
    }
    func labelText(for location: AtlasLocation) -> String {
        if let mark = cunMarks.first(where: { $0.id == location.id }) { return mark.text }
        if let mapQuiz {
            if mapQuiz.pick == nil, mapQuiz.current?.marksFocus == true, mapQuiz.current?.focusCode == location.point.code { return "？" }
            return location.point.displayName
        }
        if let specialGroup, recall == nil { return specialGroup.label(code: location.point.code, name: location.point.displayName) }
        if let recall, !recall.isRevealed, recall.session.current?.id == location.id { return "？" }
        return location.point.displayName
    }
    /// One location per point: the chosen side where there is one, so trunk ranges ask each point once.
    private var recallItems: [RecallSession.Item] {
        var seen = Set<String>()
        let scoped = visibleLocations
            .filter { learningRegion != nil || $0.side == learningSide || $0.side == "midline" }
            .sorted { a, b in
                if a.point.meridianID != b.point.meridianID { return a.point.meridianID < b.point.meridianID }
                if (a.point.pointOrder ?? 999) != (b.point.pointOrder ?? 999) { return (a.point.pointOrder ?? 999) < (b.point.pointOrder ?? 999) }
                return (a.side == learningSide ? 0 : 1) < (b.side == learningSide ? 0 : 1)
            }
            .filter { seen.insert($0.point.code).inserted }
        return scoped.map { RecallSession.Item(id: $0.id, code: $0.point.code) }
    }
    func startRecall(title: String) {
        guard canStartRecall else { return }
        selection = nil
        let isTrace = recallIsTrace
        let items = isTrace ? recallItems : recallItems.shuffled()
        let done = progress.rememberedCodes(side: learningRegion?.side ?? (isTrace ? learningSide : nil))
        recall = RecallRun(session: RecallSession(items: items, keepsOrder: isTrace, alreadyRemembered: done), title: title)
    }
    func revealRecall() { recall?.isRevealed = true }
    func answerRecall(remembered: Bool) {
        guard var run = recall, let item = run.session.current, let location = locations.first(where: { $0.id == item.id }) else { return }
        run.session.answer(remembered: remembered)
        if run.session.keepsOrder { run.traced.append(item.id) }
        run.isRevealed = false
        recall = run
        Task { await progress.record(code: item.code, side: location.side, remembered: remembered) }
    }
    func retryMissedRecall() {
        guard let run = recall else { return }
        recall = RecallRun(session: run.session.retryingMissed(), title: run.title, choices: run.choices)
        if run.choices != nil { prepareChoices() }
    }
    func endRecall() { recall = nil }

    /// Same run as recall, but answered from four names. The other three are the nearest points, so position decides it.
    func startChoiceRecall(title: String) {
        guard canStartRecall else { return }
        selection = nil
        recall = RecallRun(session: RecallSession(items: recallItems.shuffled(), keepsOrder: false), title: title)
        prepareChoices()
    }
    private func prepareChoices() {
        guard var run = recall, let focus = recallFocus else { return }
        let others = locations.filter { ($0.side == focus.side || $0.side == "midline") && $0.point.code != focus.point.code && !$0.point.name.isEmpty }
            .sorted { norm($0.positionMM - focus.positionMM) < norm($1.positionMM - focus.positionMM) }
        var names: [String] = []
        for other in others where other.point.displayName != focus.point.displayName && !names.contains(other.point.displayName) {
            names.append(other.point.displayName)
            if names.count == 3 { break }
        }
        run.choices = (names + [focus.point.displayName]).shuffled()
        run.picked = nil
        run.isRevealed = false
        recall = run
    }
    func pickChoice(_ name: String) {
        guard var run = recall, run.picked == nil, let focus = recallFocus else { return }
        run.picked = name
        run.isRevealed = true
        recall = run
        quiz.record(code: focus.point.code, topicKey: PointQuizLibrary.model3DKey, correct: name == focus.point.displayName)
    }
    func nextChoice() {
        guard var run = recall, let picked = run.picked, let focus = recallFocus else { return }
        run.session.answer(remembered: picked == focus.point.displayName)
        recall = run
        prepareChoices()
    }
    private func mapLocation(_ code: String) -> AtlasLocation? {
        locations.first { $0.point.code == code && ($0.side == learningSide || $0.side == "midline") }
    }
    /// Only what has been answered is drawn, so the body cannot answer the step on screen.
    var layerStructureIDs: Set<String>? {
        guard let run = layerRun else { return nil }
        return Set(run.revealedSteps.flatMap { $0.layer.terms.flatMap { $0.structures[learningSide] ?? [] } })
    }
    func layerPointCount(_ course: LayerCourse) -> Int { quiz.layerMap.filter { $0.group == course.id }.count }
    func startLayerRun(_ course: LayerCourse, side: String) {
        endLayerRun()
        showWholeBody()
        selection = nil; meridianID = nil
        learningSide = side
        layersBeforeCun = (layers, skinOpacity)
        layers = [.skin, .points]
        let names = quiz.catalogPoints.mapValues(\.displayName)
        var rng = SystemRandomNumberGenerator()
        let drills = LayerDrills.drills(course: course, points: quiz.layerMap, names: names, count: 5, weakCodes: quiz.weakCodes, using: &rng)
        beginLayerRun(LayerRun(course: course, drills: drills))
    }
    private func beginLayerRun(_ run: LayerRun) {
        layerRun = run
        aimLayerPoint()
    }
    private func aimLayerPoint() {
        updateLayerSkin()
        guard let focus = recallFocus else { return }
        resumeRendering()
        cameraTargetMM = focus.positionMM
        cameraExtentMM = 340
        cameraBack = focus.normal.y > 0.3
        cameraPitch = 0
        cameraToken += 1
    }
    /// The skin thins as each tissue is added, so what was answered stays visible under it.
    private func updateLayerSkin() {
        let shown = layerRun?.revealedSteps.count ?? 0
        skinOpacity = [0.85, 0.4, 0.3, 0.25, 0.2][min(shown, 4)]
    }
    func answerLayer(_ choice: Int) {
        guard var run = layerRun, run.pick == nil, let step = run.step else { return }
        run.pick = choice
        if choice != step.answerIndex { run.isClean = false }
        layerRun = run
        updateLayerSkin()
    }
    func nextLayerStep() {
        guard var run = layerRun, run.pick != nil, let drill = run.drill else { return }
        run.stepIndex += 1
        run.pick = nil
        guard run.stepIndex >= drill.steps.count else { layerRun = run; updateLayerSkin(); return }
        quiz.record(code: drill.code, topicKey: PointQuizLibrary.layerMapKey, correct: run.isClean)
        run.finished += 1
        if run.isClean { run.cleanCount += 1 } else { run.missed.append(drill) }
        run.index += 1
        run.stepIndex = 0
        run.isClean = true
        layerRun = run
        aimLayerPoint()
    }
    func retryLayerMissed() {
        guard let run = layerRun, !run.missed.isEmpty else { return }
        beginLayerRun(LayerRun(course: run.course, drills: run.missed))
    }
    /// Safe to call with no run.
    func endLayerRun() {
        guard layerRun != nil else { return }
        if let saved = layersBeforeCun { layers = saved.layers; skinOpacity = saved.skinOpacity }
        layersBeforeCun = nil
        layerRun = nil
    }
    /// The points appear only once the point step has been answered, then all of them: the muscle's map.
    var anatomyRevealsPoints: Bool { anatomyRun?.step?.kind == .point && anatomyRun?.pick != nil }
    var anatomyAnswerLocations: [AtlasLocation] { anatomyRun?.drill?.entry.answers.compactMap(mapLocation) ?? [] }
    /// The lit structures for the side on show, or nil outside a run.
    var anatomyStructureIDs: Set<String>? {
        guard let run = anatomyRun else { return nil }
        return Set(run.drill?.entry.structures[learningSide] ?? [])
    }
    func anatomyDrillCount(_ course: AnatomyCourse) -> Int { quiz.anatomyMap.filter { $0.group == course.id }.count }
    func startAnatomyMap(_ course: AnatomyCourse, side: String) {
        endAnatomyMap()
        showWholeBody()
        selection = nil; meridianID = nil
        learningSide = side
        layersBeforeCun = (layers, skinOpacity)
        layers = [.skin, .points]
        skinOpacity = 0.35
        let names = quiz.catalogPoints.mapValues(\.displayName)
        var rng = SystemRandomNumberGenerator()
        let drills = AnatomyDrills.drills(course: course, entries: quiz.anatomyMap, names: names, count: 10, weakCodes: quiz.weakCodes, using: &rng)
        beginAnatomyRun(AnatomyRun(course: course, drills: drills))
    }
    private func beginAnatomyRun(_ run: AnatomyRun) {
        anatomyRun = run
        aimAnatomyEntry()
    }
    /// Frames the lit structures and faces the side their points lie on.
    private func aimAnatomyEntry() {
        guard let run = anatomyRun, let drill = run.drill else { anatomyFocus = nil; return }
        let ids = Set(drill.entry.structures[learningSide] ?? [])
        let bounds = (atlas?.structures ?? []).filter { ids.contains($0.id) }.map(\.primary.structure.boundsMM)
        guard let first = bounds.first, let base = mapLocation(drill.code) else { anatomyFocus = nil; return }
        var low = SIMD3(first.min[0], first.min[1], first.min[2]), high = SIMD3(first.max[0], first.max[1], first.max[2])
        for b in bounds {
            low = pointwiseMin(low, SIMD3(b.min[0], b.min[1], b.min[2]))
            high = pointwiseMax(high, SIMD3(b.max[0], b.max[1], b.max[2]))
        }
        let center = (low + high) / 2
        let sum = anatomyAnswerLocations.map(\.normal).reduce(SIMD3<Double>.zero, +)
        let normal = norm(sum) > 1e-6 ? sum / norm(sum) : base.normal
        anatomyFocus = AtlasLocation(point: base.point, sourceLocationID: "anatomy-\(drill.entry.id)", side: base.side, positionMM: center, normal: normal, attachment: base.attachment)
        resumeRendering()
        cameraTargetMM = center
        cameraExtentMM = max(260, norm(high - low) * 1.25)
        cameraBack = normal.y > 0.3
        cameraPitch = 0
        cameraToken += 1
    }
    func answerAnatomy(_ choice: Int) {
        guard var run = anatomyRun, run.pick == nil, let step = run.step else { return }
        run.pick = choice
        if choice != step.answerIndex { run.isClean = false }
        anatomyRun = run
    }
    func nextAnatomyStep() {
        guard var run = anatomyRun, run.pick != nil, let drill = run.drill else { return }
        run.pick = nil
        run.stepIndex += 1
        guard run.stepIndex >= drill.steps.count else { anatomyRun = run; return }
        quiz.record(code: drill.code, topicKey: PointQuizLibrary.anatomyMapKey, correct: run.isClean)
        run.finished += 1
        if run.isClean { run.cleanCount += 1 } else { run.missed.append(drill) }
        run.index += 1
        run.stepIndex = 0
        run.isClean = true
        anatomyRun = run
        aimAnatomyEntry()
    }
    func retryAnatomyMissed() {
        guard let run = anatomyRun, !run.missed.isEmpty else { return }
        beginAnatomyRun(AnatomyRun(course: run.course, drills: run.missed))
    }
    /// Safe to call with no run.
    func endAnatomyMap() {
        guard anatomyRun != nil else { return }
        if let saved = layersBeforeCun { layers = saved.layers; skinOpacity = saved.skinOpacity }
        layersBeforeCun = nil
        anatomyRun = nil; anatomyFocus = nil
    }
    /// The real point appears only once its place on the scale has been answered.
    /// In the 4択 quiz the point shows once its distance is answered.
    var cunRevealsPoint: Bool { (cunRun?.step?.kind == .place || cunRun?.step?.kind == .distance) && cunRun?.pick != nil }
    /// A name for each step shows only what that step does not ask.
    private var cunMarks: [(id: String, text: String, tenths: Int)] {
        guard let run = cunRun, let step = run.step, let ruler = run.ruler, step.kind != .landmark, let scale = cunScale else { return [] }
        var marks = [(id: "cun-zero", text: "基準 \(ruler.reference)", tenths: 0)]
        if let end = ruler.endTitle, let total = ruler.totalTenths, scale.positions[total] != nil {
            let spanKnown = step.kind != .span || run.pick != nil
            marks.append((id: "cun-end", text: spanKnown ? "\(CunText.format(tenths: total)) \(end)" : end, tenths: total))
        }
        if step.kind == .place, let placed = shownPlacementTenths {
            marks.append((id: "cun-placed", text: run.pick == nil ? "ここ？" : "置いた位置", tenths: placed))
        }
        return marks
    }
    private func cunMark(id: String, at position: SIMD3<Double>) -> AtlasLocation? {
        guard let code = cunRun?.drill?.code, let base = mapLocation(code), let normal = cunScale?.normal else { return nil }
        return AtlasLocation(point: base.point, sourceLocationID: id, side: base.side, positionMM: position, normal: normal, attachment: base.attachment)
    }
    /// The scale's range for the place step, and where the mark starts: halfway, so its start says nothing.
    var cunPlacementRange: ClosedRange<Int>? { cunScale.map { 0...$0.top } }
    var shownPlacementTenths: Int? {
        guard let run = cunRun, run.step?.kind == .place, let scale = cunScale else { return nil }
        return run.placedTenths ?? cunPlacementTenths ?? scale.top / 10 * 5
    }
    func answerCunPlacement() {
        guard var run = cunRun, run.pick == nil, run.step?.kind == .place, let drill = run.drill, let placed = shownPlacementTenths else { return }
        run.placedTenths = placed
        let right = CunTraining.isPlacedRight(placed, drill: drill)
        run.pick = right ? 0 : 1
        if !right { run.isClean = false }
        cunRun = run
    }
    func cunCount(_ course: CunCourse) -> Int { pointAccess.map { course.codes.intersection($0).count } ?? course.codes.count }
    func canOpen(_ course: CunCourse) -> Bool {
        LearningRegion.all.first { $0.id == course.regionID }.map(canOpen) ?? false
    }
    #if DEBUG
    /// `--inspect-cun <course> <side>`: opens a course at its place step, so the scale and its labels show.
    func inspectCunFromArguments() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "--inspect-cun"), i + 2 < arguments.count,
              let course = CunCourse.all.first(where: { $0.id == arguments[i + 1] }) else { return }
        for _ in 0..<100 where quiz.points.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        startCunTraining(course, side: arguments[i + 2])
        if let j = arguments.firstIndex(of: "--inspect-cun-point"), j + 1 < arguments.count, let run = cunRun,
           let first = run.drills.firstIndex(where: { $0.code == arguments[j + 1] }) {
            var drills = run.drills
            drills.insert(drills.remove(at: first), at: 0)
            beginCunRun(CunRun(course: run.course, mode: run.mode, drills: drills))
        }
        while let step = cunRun?.step, step.kind != .place {
            answerCun(step.answerIndex)
            nextCunStep()
        }
    }
    #endif
    func startCunTraining(_ course: CunCourse, side: String, mode: CunMode = .ruler) {
        guard let region = LearningRegion.all.first(where: { $0.id == course.regionID }), canOpen(region) else { return }
        endCunTraining()
        focus(learningRegion: region, side: side)
        layersBeforeCun = (layers, skinOpacity)
        // The bones are the landmarks: nothing else may cover them.
        layers = [.skin, .bone, .points]
        skinOpacity = 0.3
        var rng = SystemRandomNumberGenerator()
        let drills = CunTraining.drills(course: course, points: quiz.points, count: 8, access: pointAccess, weakCodes: quiz.weakCodes,
                                        mode: mode, using: &rng)
        beginCunRun(CunRun(course: course, mode: mode, drills: drills))
    }
    private func beginCunRun(_ run: CunRun) {
        cunScale = nil
        cunRun = run
        widenDisplay(for: run)
        aimCunScale()
    }
    /// Draws the scale of the current point. Moves the camera only when the scale changes.
    private func aimCunScale() {
        guard let run = cunRun, let ruler = run.ruler, cunScale?.rulerID != ruler.id else { return }
        guard let (line, normal, top) = cunLine(ruler) else { cunScale = nil; return }
        var positions: [Int: SIMD3<Double>] = [:]
        for tenths in stride(from: 0, through: top, by: 5) {
            let p = line.position(tenths: tenths)
            let hit = atlas?.contactSurface.firstHit(ray: .init(origin: p + normal * 40, direction: -normal), maximumDistance: 80)
            positions[tenths] = hit?.position ?? p
        }
        cunScale = CunScale(rulerID: ruler.id, top: top, positions: positions, normal: normal)
        resumeRendering()
        // Frame the whole scale, its end, and the point asked, with room for the bones and names around them.
        var ends = [0, top].compactMap { positions[$0] }
        if let total = ruler.totalTenths { ends.append(line.position(tenths: total)) }
        if let point = run.drill.flatMap({ mapLocation($0.code) })?.positionMM { ends.append(point) }
        if let first = ends.first {
            let lo = ends.reduce(first, simd_min) - SIMD3(repeating: 40), hi = ends.reduce(first, simd_max) + SIMD3(repeating: 40)
            cameraTargetMM = (lo + hi) / 2
            cameraExtentMM = max(220, (hi.z - lo.z) * 1.2)
            cunFrameWidthMM = max(220, (hi.x - lo.x) * 1.3)
        }
        cameraBack = normal.y > 0.3
        cameraPitch = 0
        cameraToken += 1
    }
    /// The straight scale of a ruler through its anchor points, the side it faces, and how far it reaches.
    private func cunLine(_ ruler: CunRuler) -> (line: CunLine, normal: SIMD3<Double>, top: Int)? {
        let text = { [quiz] (code: String) in quiz.catalogPoints[code]?.locationDescription ?? "" }
        let samples = ruler.samples(locationOf: text)
        let anchors = samples.compactMap { sample in mapLocation(sample.code).map { (tenths: sample.tenths, location: $0) } }
        var fitted = anchors.map { (tenths: $0.tenths, position: $0.location.positionMM) }
        // Where the reference is a real place on the body (腋窩横紋前端), the scale starts there and runs to its far end,
        // the way the span is measured; the points then sit beside it at their heights.
        if let zero = landmarkPositions["\(ruler.reference)|\(learningSide)"] {
            let end = fitted.first { $0.tenths == ruler.totalTenths }
            fitted = [(tenths: 0, position: zero)] + (end.map { [$0] } ?? fitted)
        }
        guard let line = CunLine(samples: fitted) else { return nil }
        let sum = anchors.map(\.location.normal).reduce(SIMD3<Double>.zero, +)
        return (line, sum / max(norm(sum), 1e-9), ruler.topTenths(asked: samples.map(\.tenths)))
    }
    /// The study range plus every scale the run uses, with room for the bones at each end, so a reference such as
    /// 気衝 above the thigh is never cut off. Set once per run, so the body is not redrawn between questions.
    private func widenDisplay(for run: CunRun) {
        guard let region = learningRegion else { return }
        var lo = region.minimumMM, hi = region.maximumMM
        for drill in run.drills {
            guard let ruler = run.course.rulers.first(where: { $0.id == drill.rulerID }), let (line, _, top) = cunLine(ruler) else { continue }
            for tenths in [0, top] + (ruler.totalTenths.map { [$0] } ?? []) {
                let p = line.position(tenths: tenths)
                lo = simd_min(lo, p - SIMD3(repeating: 60)); hi = simd_max(hi, p + SIMD3(repeating: 60))
            }
            if let point = mapLocation(drill.code)?.positionMM { lo = simd_min(lo, point); hi = simd_max(hi, point) }
        }
        focusBoundsMM = (lo, hi)
    }
    func answerCun(_ choice: Int) {
        guard var run = cunRun, run.pick == nil, let step = run.step else { return }
        run.pick = choice
        if choice != step.answerIndex { run.isClean = false }
        cunRun = run
    }
    func nextCunStep() {
        guard var run = cunRun, run.pick != nil, let drill = run.drill else { return }
        run.pick = nil
        run.placedTenths = nil
        cunPlacementTenths = nil
        run.stepIndex += 1
        if run.stepIndex >= drill.steps.count {
            // Only the first try counts: the repeat comes right after the answer was shown.
            if !run.attempted.contains(drill.code) {
                quiz.record(code: drill.code, topicKey: run.tallyKey, correct: run.isClean)
                run.finished += 1
                run.attempted.insert(drill.code)
                if run.isClean { run.cleanCount += 1 } else {
                    run.missed.append(drill)
                    var rng = SystemRandomNumberGenerator()
                    run.drills.insert(drill.reshuffled(using: &rng), at: min(run.index + 4, run.drills.count))
                }
            }
            run.index += 1
            run.stepIndex = 0
            run.isClean = true
        }
        cunRun = run
        aimCunScale()
    }
    func retryCunMissed() {
        guard let run = cunRun, !run.missed.isEmpty else { return }
        beginCunRun(CunRun(course: run.course, mode: run.mode, drills: run.missed))
    }
    /// Safe to call with no run.
    func endCunTraining() {
        if let saved = layersBeforeCun { layers = saved.layers; skinOpacity = saved.skinOpacity }
        layersBeforeCun = nil
        if cunRun != nil, let region = learningRegion { focusBoundsMM = (region.minimumMM, region.maximumMM) }
        cunRun = nil; cunScale = nil; cunFrameWidthMM = nil
    }
    func openSpecialMap(_ group: SpecialPointGroup) {
        showWholeBody(back: group.viewsFromBack)
        selection = nil; meridianID = nil; mapQuiz = nil
        specialGroup = group
    }
    func closeSpecialMap() {
        specialGroup = nil; mapQuiz = nil
    }
    func startMapQuiz() {
        guard let specialGroup else { return }
        selection = nil; meridianID = nil
        var positions: [String: SIMD3<Double>] = [:]
        for location in locations where location.side == learningSide || location.side == "midline" { positions[location.point.code] = location.positionMM }
        var rng = SystemRandomNumberGenerator()
        let questions = SpecialPointMapQuiz.questions(group: specialGroup, points: quiz.points, positions: positions, count: 12, weakCodes: quiz.weakCodes, using: &rng)
        beginMapRun(MapQuizRun(title: specialGroup.title, questions: questions))
    }
    private func beginMapRun(_ run: MapQuizRun) {
        mapQuiz = run
        aimMapCamera()
    }
    /// The whole body is kept drawn, so moving between questions costs only the camera.
    private func aimMapCamera() {
        resumeRendering()
        if let focus = recallFocus {
            cameraTargetMM = focus.positionMM; cameraExtentMM = 520; cameraBack = focus.normal.y > 0.3
        } else {
            cameraTargetMM = nil; cameraExtentMM = 1850; cameraBack = specialGroup?.viewsFromBack ?? false
        }
        cameraPitch = 0
        cameraToken += 1
    }
    func answerMapQuiz(_ choice: Int) {
        guard var run = mapQuiz, run.pick == nil, let question = run.current else { return }
        run.pick = choice
        run.answered += 1
        let isRight = choice == question.answerIndex
        if isRight { run.correct += 1 } else { run.missed.append(question) }
        mapQuiz = run
        quiz.record(code: question.focusCode, topicKey: PointQuizLibrary.specialMapKey, correct: isRight)
        // A marked point is already in view and turned toward the camera.
        if !question.marksFocus { aimMapCamera() }
    }
    func nextMapQuestion() {
        guard var run = mapQuiz, run.pick != nil else { return }
        run.index += 1
        run.pick = nil
        beginMapRun(run)
    }
    func retryMapMissed() {
        guard let run = mapQuiz, !run.missed.isEmpty else { return }
        beginMapRun(MapQuizRun(title: "間違えた問題", questions: run.missed.shuffled()))
    }
    func endMapQuiz() {
        mapQuiz = nil
        aimMapCamera()
    }
    /// Points remembered in a range, limited to what the current purchase can show.
    func rememberedCount(in region: ResolvedLearningRegion) -> Int {
        let codes = pointAccess.map { region.codes.intersection($0) } ?? region.codes
        return codes.intersection(progress.rememberedCodes(side: region.side)).count
    }
    /// Meridians with a point in the current scope, in 流注 order; ignores the meridian filter itself.
    func legendMeridianIDs(order: [String]) -> [String] {
        let present = Set(locations.filter { location in
            (learningRegion.map { $0.locationIDs.contains(location.id) } ?? true) &&
            (specialGroup.map { $0.codes.contains(location.point.code) } ?? true) &&
            (pointAccess.map { $0.contains(location.point.code) } ?? true)
        }.map(\.point.meridianID))
        return order.filter(present.contains)
    }
    /// Point codes the current purchase state may show; nil means all. Starts closed until entitlements resolve.
    var pointAccess: Set<String>? = AcuPointsLiteAccess.freePointCodes
    var isInFreeRange: Bool { learningRegion?.region.id == AcuPointsLiteAccess.freeRegionID }
    func canOpen(_ region: LearningRegion) -> Bool { pointAccess == nil || region.id == AcuPointsLiteAccess.freeRegionID }
    struct RegionReference: Codable, Equatable { let id: String; let side: String }
    /// Per-device convenience only; absence is normal (first launch, cleared data).
    private(set) var lastRegion: RegionReference? = UserDefaults.standard.data(forKey: "acupoints.lastRegion")
        .flatMap { try? JSONDecoder().decode(RegionReference.self, from: $0) }
    private var loadTask: Task<Void, Never>?
    private var renderSpan: LoadMetrics.Span?
    private(set) var footFocusSide: String?
    private(set) var handFocusSide: String?
    private var focusBoundsMM: (minimum: SIMD3<Double>, maximum: SIMD3<Double>)?
    var query = ""
    var interaction: Interaction = .explore
    var newPointName = ""
    var message: String?
    struct RestingCamera {
        let token: Int
        let target: SIMD3<Float>
        let distance: Float
        let yaw: Float
        let pitch: Float
    }
    var stillImage: UIImage?
    var freezeRequested = false
    var restingCamera: RestingCamera?
    func resumeRendering() { stillImage = nil; freezeRequested = false }
    var localDisplay = true
    var economicalRendering = true
    var renderedTriangles = 0
    var renderedCount = 0
    var rendering = false
    private(set) var cameraToken = 0
    private(set) var cameraTargetMM: SIMD3<Double>?
    private(set) var cameraExtentMM: Double = 1850
    private(set) var cameraBack = false
    private(set) var cameraPitch: Float = 0

    func learningRegion(_ region: LearningRegion, side: String) -> ResolvedLearningRegion? {
        learningRegions["\(region.id)|\(region.isLateral ? side : "both")"]
    }
    func containsPoint(_ point: StandardAcupointCatalogFile.Point) -> Bool? {
        learningRegion.map { $0.codes.contains(point.code) }
    }

    func beginRenderMeasurement() { renderSpan?.end("cancelled"); renderSpan = LoadMetrics.begin("scene render") }
    func endRenderMeasurement() {
        renderSpan?.end("\(renderedCount) structures, \(renderedTriangles) triangles")
        renderSpan = nil
    }

    /// Data only: reads manifests and the skin, and builds no GPU resources.
    func prepare(scan: ScanSession) async {
        await loadIfNeeded(catalog: scan.standardAcupointCatalog, manifests: scan.manifests)
        if let atlas { scan.useWholeBodyLocations(locations, packHashes: atlas.packComputeHashes) }
        await progress.refresh()
        await quiz.load(catalog: scan.standardAcupointCatalog)
    }

    func loadIfNeeded(catalog: StandardAcupointCatalogFile?, manifests: [String: AnatomyPackManifest] = [:]) async {
        if let loadTask { await loadTask.value; return }
        let task = Task { await performLoad(catalog: catalog, manifests: manifests) }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func performLoad(catalog: StandardAcupointCatalogFile?, manifests: [String: AnatomyPackManifest]) async {
        guard load == .idle || { if case .failed = load { return true }; return false }() else { return }
        load = .loading
        guard let directory = Bundle.main.url(forResource: "AnatomyPacks", withExtension: nil) else {
            load = .failed("解剖データがアプリに含まれていません。"); return
        }
        let pathURL = Bundle.main.url(forResource: "jicio-meridian-surface", withExtension: "json", subdirectory: "Resources/Acupoints")
            ?? Bundle.main.url(forResource: "jicio-meridian-surface", withExtension: "json")
        do {
            let span = LoadMetrics.begin("atlas ready")
            let result = try await Task.detached(priority: .userInitiated) {
                let atlas = try LoadMetrics.measure("atlas load") { try WholeBodyAtlas.load(directory: directory, manifests: manifests) }
                let surface = try LoadMetrics.measure("meridian decode") {
                    try pathURL.map { try JSONDecoder().decode(AtlasMeridianFile.self, from: Data(contentsOf: $0)) }
                }
                let anchors = Dictionary(uniqueKeysWithValues: (surface?.points ?? []).map { ($0.key, $0.target) })
                let locations = LoadMetrics.measure("point projection") {
                    catalog.map { Self.project($0, atlas: atlas, displayAnchors: anchors) } ?? []
                }
                let paths = surface?.paths ?? []
                guard paths.allSatisfy({ $0.vertices.count.isMultiple(of: 6) && $0.vertices.allSatisfy(\.isFinite) }) else {
                    throw WholeBodyAtlasError.invalidGeometry("meridian segments")
                }
                let regionPoints = locations.map {
                    LearningRegionPoint(locationID: $0.id, code: $0.point.code, side: $0.side,
                                        sourceRegion: $0.point.sourceRegion, positionMM: $0.positionMM)
                }
                let regions = LearningRegion.all.flatMap { region in
                    (region.isLateral ? ["right", "left"] : [nil]).compactMap { ResolvedLearningRegion.resolve(region, side: $0, points: regionPoints) }
                }
                return (atlas, locations, paths, Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) }), surface?.landmarks ?? [])
            }.value
            atlas = result.0; locations = result.1; meridianPaths = result.2; learningRegions = result.3
            landmarkPositions = Dictionary(result.4.compactMap { mark -> (String, SIMD3<Double>)? in
                guard mark.position.count == 3 else { return nil }
                return ("\(mark.name)|\(mark.side)", JICStageFrame.pointMM(SIMD3(mark.position[0], mark.position[1], mark.position[2])))
            }, uniquingKeysWith: { first, _ in first })
            load = .ready
            span.end()
            LoadMetrics.milestone("atlas ready")
            showWholeBody()
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let i = arguments.firstIndex(of: "--inspect-hand"), i + 1 < arguments.count {
                focusHand(side: arguments[i + 1])
                if arguments.contains("--inspect-bones") { layers.insert(.bone); skinOpacity = 0.25 }
                if arguments.contains("--inspect-back") { setFacing(back: true) }
            }
            if let i = arguments.firstIndex(of: "--inspect-foot"), i + 1 < arguments.count {
                focusFoot(side: arguments[i + 1])
                if arguments.contains("--inspect-bones") { layers.insert(.bone); skinOpacity = 0.25 }
                if arguments.contains("--inspect-back") { setFacing(back: true) }
            }
            if let i = arguments.firstIndex(of: "--inspect-region"), i + 2 < arguments.count,
               let region = LearningRegion.all.first(where: { $0.id == arguments[i + 1] }) {
                focus(learningRegion: region, side: arguments[i + 2])
                if arguments.contains("--inspect-back") { setFacing(back: true) }
                if arguments.contains("--inspect-recall") { startRecall(title: region.title) }
            }
            #endif
        } catch { load = .failed("全身データを読み込めませんでした: \(error.localizedDescription)") }
    }

    var selectedStructure: WholeBodyStructure? {
        guard case let .structure(id) = selection else { return nil }
        return atlas?.structures.first { $0.id == id }
    }

    /// A display window only. The original full skin BVH remains available for attachment checks.
    var displayRegion: DisplayRegion? {
        guard localDisplay, specialGroup == nil, anatomyRun == nil, layerRun == nil, let center = cameraTargetMM else { return nil }
        if let bounds = focusBoundsMM {
            return DisplayRegion(minimum: SIMD3<Float>(bounds.minimum) - SIMD3(repeating: 20),
                                 maximum: SIMD3<Float>(bounds.maximum) + SIMD3(repeating: 20))
        }
        let radius = Float(max(100, cameraExtentMM / 2))
        return DisplayRegion(minimum: SIMD3<Float>(center) - SIMD3(repeating: radius),
                             maximum: SIMD3<Float>(center) + SIMD3(repeating: radius))
    }
    var displayKey: String {
        guard let r = displayRegion else { return "whole" }
        return "\(r.minimum.x),\(r.minimum.y),\(r.minimum.z):\(r.maximum.x),\(r.maximum.y),\(r.maximum.z)"
    }
    var visibleStructures: [WholeBodyStructure] {
        if let ids = anatomyStructureIDs ?? layerStructureIDs {
            return (atlas?.structures ?? []).filter { $0.tissue == .skin || ids.contains($0.id) }
        }
        return (atlas?.structures ?? []).filter {
            let layer = AtlasLayer.layer(for: $0.tissue)
            guard layers.contains(layer), layer == .skin || regionID == nil || $0.regions.contains(regionID!) else { return false }
            guard let region = displayRegion else { return true }
            let b = $0.primary.structure.boundsMM
            return region.intersects(minimum: SIMD3(Float(b.min[0]), Float(b.min[1]), Float(b.min[2])),
                                     maximum: SIMD3(Float(b.max[0]), Float(b.max[1]), Float(b.max[2])))
        }
    }
    var visibleLocations: [AtlasLocation] {
        locations.filter { location in
            (meridianID == nil || location.point.meridianID == meridianID) &&
            (specialGroup.map { $0.codes.contains(location.point.code) } ?? true) &&
            (location.side == learningSide || location.side == "midline") &&
            (learningRegion.map { $0.locationIDs.contains(location.id) } ?? true) &&
            (pointAccess.map { $0.contains(location.point.code) } ?? true) &&
            (handFocusSide == nil || (location.side == handFocusSide && location.point.sourceRegion == "arm")) &&
            (footFocusSide == nil || (location.side == footFocusSide && location.point.sourceRegion == "leg")) &&
            (regionID == nil || StandardAcupointProjector.packID(for: location.point, locationID: location.sourceLocationID) == regionID) &&
            (displayRegion.map { $0.intersects(minimum: SIMD3<Float>(location.positionMM), maximum: SIMD3<Float>(location.positionMM)) } ?? true)
        }
    }

    /// A meridian is drawn on one side only. Each file path holds a single side, or the midline for 督脈 and 任脈.
    func showsSide(of path: AtlasMeridianFile.Path) -> Bool {
        guard !["GV", "CV"].contains(path.id), !path.vertices.isEmpty else { return true }
        var sum = 0.0
        for i in stride(from: 0, to: path.vertices.count, by: 3) { sum += path.vertices[i] }
        return (sum < 0) == (learningSide == "right")
    }

    func displayedVertices(_ path: AtlasMeridianFile.Path) -> [Double] {
        guard let region = displayRegion else { return path.vertices }
        var values: [Double] = []
        for i in stride(from: 0, to: path.vertices.count, by: 6) {
            let a = JICStageFrame.pointMM(SIMD3(path.vertices[i], path.vertices[i+1], path.vertices[i+2]))
            let b = JICStageFrame.pointMM(SIMD3(path.vertices[i+3], path.vertices[i+4], path.vertices[i+5]))
            let delta = b - a
            var start = 0.0, end = 1.0
            for axis in 0..<3 {
                let lo = Double(region.minimum[axis]), hi = Double(region.maximum[axis])
                if abs(delta[axis]) < 1e-10 {
                    if a[axis] < lo || a[axis] > hi { end = -1 }
                } else {
                    let t0 = (lo - a[axis]) / delta[axis], t1 = (hi - a[axis]) / delta[axis]
                    start = max(start, min(t0, t1)); end = min(end, max(t0, t1))
                }
            }
            if start <= end {
                for p in [a + delta * start, a + delta * end] {
                    let v = JICStageFrame.stagePoint(p); values += [v.x, v.y, v.z]
                }
            }
        }
        return values
    }

    func toggle(_ layer: AtlasLayer) {
        if layers.contains(layer) { layers.remove(layer) } else { layers.insert(layer) }
    }
    func showWholeBody(back: Bool = false) {
        resumeRendering()
        closeSpecialMap()
        handFocusSide = nil; footFocusSide = nil; focusBoundsMM = nil; cameraPitch = 0; learningRegion = nil
        regionID = nil; cameraTargetMM = nil; cameraExtentMM = 1850; cameraBack = back; cameraToken += 1
    }
    /// Foot ranges are read from above (足背) and below (足底) rather than front and back.
    var viewsFromAbove: Bool { footFocusSide != nil || learningRegion?.region.viewsFromAbove == true }
    func setFacing(back: Bool) {
        resumeRendering()
        cameraBack = !viewsFromAbove && back
        cameraPitch = viewsFromAbove ? (back ? -1.35 : 1.35) : 0
        cameraToken += 1
    }
    func focus(learningRegion region: LearningRegion, side: String) {
        guard canOpen(region), let resolved = learningRegion(region, side: side) else { return }
        resumeRendering()
        closeSpecialMap()
        recall = nil
        lastRegion = RegionReference(id: region.id, side: side)
        if let data = try? JSONEncoder().encode(lastRegion) { UserDefaults.standard.set(data, forKey: "acupoints.lastRegion") }
        selection = nil; meridianID = nil; regionID = nil
        handFocusSide = nil; footFocusSide = nil
        learningSide = side
        learningRegion = resolved
        let lo = resolved.minimumMM, hi = resolved.maximumMM
        focusBoundsMM = (lo, hi)
        cameraTargetMM = (lo + hi) / 2
        cameraExtentMM = max(200, (region.viewsFromAbove ? max(hi.y - lo.y, hi.x - lo.x) : max(hi.x - lo.x, hi.z - lo.z)) * 1.25)
        cameraBack = region.viewsFromBack
        cameraPitch = region.viewsFromAbove ? 1.35 : 0
        cameraToken += 1
    }
    func focus(region: String?) {
        closeSpecialMap()
        resumeRendering()
        handFocusSide = nil; footFocusSide = nil; focusBoundsMM = nil; cameraPitch = 0; learningRegion = nil
        guard let region, let atlas else { showWholeBody(); return }
        regionID = region
        let items = atlas.structures.filter { $0.tissue != .skin && $0.regions.contains(region) }
        guard !items.isEmpty else { return }
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for item in items {
            let bounds = item.variants.first { $0.packID == region }!.structure.boundsMM
            for axis in 0..<3 { lo[axis] = min(lo[axis], bounds.min[axis]); hi[axis] = max(hi[axis], bounds.max[axis]) }
        }
        cameraTargetMM = (lo + hi) / 2
        cameraExtentMM = max(hi.x - lo.x, hi.z - lo.z) * 1.25
        cameraBack = false; cameraToken += 1
    }
    func focusHand(side: String) {
        closeSpecialMap()
        resumeRendering()
        let points = locations.filter { $0.side == side && $0.point.sourceRegion == "arm" }
        guard !points.isEmpty else { return }
        learningSide = side
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for point in points { for axis in 0..<3 { lo[axis] = min(lo[axis], point.positionMM[axis]); hi[axis] = max(hi[axis], point.positionMM[axis]) } }
        selection = nil; meridianID = nil; learningRegion = nil
        footFocusSide = nil; cameraPitch = 0
        handFocusSide = side; focusBoundsMM = (lo, hi)
        regionID = side == "right" ? "right_upper_limb" : "left_upper_limb"
        cameraTargetMM = (lo + hi) / 2
        cameraExtentMM = max(230, max(hi.x - lo.x, hi.z - lo.z) * 1.5)
        cameraBack = false; cameraToken += 1
    }
    func focusFoot(side: String) {
        closeSpecialMap()
        resumeRendering()
        let points = locations.filter { $0.side == side && $0.point.sourceRegion == "leg" }
        guard !points.isEmpty else { return }
        learningSide = side
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for point in points { for axis in 0..<3 { lo[axis] = min(lo[axis], point.positionMM[axis]); hi[axis] = max(hi[axis], point.positionMM[axis]) } }
        selection = nil; meridianID = nil; handFocusSide = nil; footFocusSide = side; learningRegion = nil
        focusBoundsMM = (lo, hi)
        regionID = side == "right" ? "right_lower_leg" : "left_lower_leg"
        cameraTargetMM = (lo + hi) / 2
        cameraExtentMM = max(260, max(hi.y - lo.y, hi.x - lo.x) * 1.4)
        cameraBack = false; cameraPitch = 1.35; cameraToken += 1
    }
    func select(structure: WholeBodyStructure) {
        resumeRendering()
        handFocusSide = nil; footFocusSide = nil; focusBoundsMM = nil; cameraPitch = 0; learningRegion = nil
        selection = .structure(structure.id); regionID = nil
        layers.insert(AtlasLayer.layer(for: structure.tissue))
        if structure.tissue != .skin { skinOpacity = min(skinOpacity, 0.15) }
        cameraTargetMM = structure.centerMM
        let b = structure.primary.structure.boundsMM
        cameraExtentMM = max(160, max(b.max[0] - b.min[0], b.max[2] - b.min[2]) * 1.5)
        cameraToken += 1
    }
    func select(point: StandardAcupointCatalogFile.Point, locationID: String? = nil) {
        resumeRendering()
        if specialGroup?.codes.contains(point.code) == false { closeSpecialMap() }
        // Inside a study range, selecting one of its points must not leave the range.
        // Choosing the opposite side of a point moves to the same range on that side.
        if let current = learningRegion, current.region.isLateral, let locationID,
           let target = locations.first(where: { $0.id == locationID && $0.point.id == point.id }),
           target.side != current.side, let mirrored = learningRegion(current.region, side: target.side),
           mirrored.locationIDs.contains(target.id) {
            focus(learningRegion: current.region, side: target.side)
        }
        // With no side asked for, the side on screen; a request for the other side switches to it.
        func location(where allowed: (AtlasLocation) -> Bool) -> AtlasLocation? {
            let matching = locations.filter { $0.point.id == point.id && (locationID == nil || $0.id == locationID) && allowed($0) }
            return matching.first { $0.side == learningSide || $0.side == "midline" } ?? matching.first
        }
        if let learningRegion, let position = location(where: { learningRegion.locationIDs.contains($0.id) }) {
            if position.side != "midline" { learningSide = position.side }
            selection = .point(point.id, position.id)
            layers.insert(.points)
            return
        }
        learningRegion = nil
        handFocusSide = nil; footFocusSide = nil; focusBoundsMM = nil; cameraPitch = 0
        let position = location(where: { _ in true })
        if let position, position.side != "midline" { learningSide = position.side }
        selection = .point(point.id, position?.id)
        // On the map, choosing a point must not narrow the map to its meridian.
        if specialGroup == nil { meridianID = point.meridianID }
        regionID = nil
        layers.insert(.points)
        if let position {
            cameraTargetMM = position.positionMM; cameraExtentMM = 300
            cameraBack = position.normal.y > 0.3; cameraToken += 1
        }
    }

    func select(user point: TreatmentPoint) {
        resumeRendering()
        handFocusSide = nil; footFocusSide = nil; focusBoundsMM = nil; cameraPitch = 0; learningRegion = nil
        selection = .custom(point.id)
        if let position = userPosition(point) {
            regionID = nil; layers.insert(.custom)
            cameraTargetMM = position; cameraExtentMM = 300; cameraToken += 1
        }
    }

    /// A legacy attachment is accepted only after all pack skin arrays have been verified identical.
    func userPosition(_ point: TreatmentPoint) -> SIMD3<Double>? {
        guard let atlas, let p = point.positionMM, p.isFinite, let a = point.surfaceAttachment,
              a.meshID == atlas.skinID, a.coordinateTransformID == WholeBodyAtlas.frameID,
              a.triangleIndex >= 0, a.triangleIndex < atlas.contactSurface.triangles.count,
              a.normalOffsetMM.isFinite, a.barycentric.count == 3,
              a.barycentric.allSatisfy({ $0.isFinite && $0 >= -1e-6 && $0 <= 1 + 1e-6 }),
              abs(a.barycentric.reduce(0, +) - 1) < 1e-6 else { return nil }
        let legacyHash = point.customAttributes["packID"].flatMap { atlas.packComputeHashes[$0] }
        guard a.meshVersionOrHash == atlas.surfaceHash || a.meshVersionOrHash == legacyHash else { return nil }
        let surface = atlas.contactSurface, t = surface.triangles[a.triangleIndex]
        let x = surface.vertices[t.x], y = surface.vertices[t.y], z = surface.vertices[t.z]
        let n = cross(y - x, z - x), length = norm(n)
        guard length > 1e-12 else { return nil }
        let reconstructed = x * a.barycentric[0] + y * a.barycentric[1] + z * a.barycentric[2] + n / length * a.normalOffsetMM
        let saved = SIMD3(p.x, p.y, p.z)
        return norm(reconstructed - saved) < 0.1 ? saved : nil
    }

    func place(hit: ContactHit, scan: ScanSession) async {
        guard let atlas, let repository = scan.pointRepository else { message = "保存先を開けませんでした。"; return }
        let name = newPointName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { message = "ポイント名を入力してください。"; return }
        guard let attachment = Self.attachment(hit: hit, atlas: atlas, transformID: WholeBodyAtlas.frameID) else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        let point = TreatmentPoint(name: name, category: "全身の学習ポイント", createdAt: now, updatedAt: now,
            positionMM: .init(x: hit.position.x, y: hit.position.y, z: hit.position.z), surfaceAttachment: attachment,
            customAttributes: ["packID": "whole_body", "bodyID": WholeBodyAtlas.bodyID],
            provenance: .init(sourceURL: "user://local-3d-placement", author: "local user", version: "2",
                              file: "AcuPoints/user-data.json", license: "user-authored", retrievedAt: now))
        do {
            try await repository.upsertTreatmentPoint(point)
            await scan.refreshTreatmentPoints()
            selection = .custom(point.id); layers.insert(.custom)
            message = "「\(name)」を保存しました。"; newPointName = ""; interaction = .explore
        } catch { message = "保存できませんでした: \(error.localizedDescription)" }
    }

    nonisolated private static func project(_ catalog: StandardAcupointCatalogFile, atlas: WholeBodyAtlas,
                                           displayAnchors: [String: AtlasMeridianFile.Anchor.Target]) -> [AtlasLocation] {
        // Only the pinned source conversion is recognized. Unknown catalog versions stay searchable.
        guard catalog.metadata.commit == "e8b9ad1c17e67a25e94406100e3fb5c296c24f7a" else { return [] }
        return catalog.points.flatMap { point -> [AtlasLocation] in
            guard !point.surfaceUnavailable else { return [] }
            return point.locations.compactMap { location in
                guard location.positionSource.count == 3, location.normalSource.count == 3,
                      location.positionSource.allSatisfy(\.isFinite), location.normalSource.allSatisfy(\.isFinite) else { return nil }
                // Dots and paths share the regenerated display anchors. Preserve the
                // original catalog coordinates and measure displacement from them.
                let sourcePoint = JICStageFrame.pointMM(SIMD3(location.positionSource[0], location.positionSource[1], location.positionSource[2]))
                // The catalog's own coordinates belong to the old body; a point Acu361 does not place (GV24+) is not drawn.
                let target = displayAnchors[location.id]
                guard target != nil || displayAnchors.isEmpty else { return nil }
                let position = target?.position ?? location.positionSource
                let direction = target?.normal ?? location.normalSource
                guard position.count == 3, direction.count == 3,
                      position.allSatisfy(\.isFinite), direction.allSatisfy(\.isFinite) else { return nil }
                let p = JICStageFrame.pointMM(SIMD3(position[0], position[1], position[2]))
                let n = JICStageFrame.normal(SIMD3(direction[0], direction[1], direction[2]))
                guard norm(n) > 1e-10 else { return nil }
                let normal = n / norm(n)
                // Search outward from the anchor, so another body part cannot win
                // merely by lying between a distant ray origin and this point.
                let candidates = [
                    atlas.contactSurface.firstHit(ray: .init(origin: p + normal * 0.01, direction: -normal), maximumDistance: 45),
                    atlas.contactSurface.firstHit(ray: .init(origin: p - normal * 0.01, direction: normal), maximumDistance: 45)
                ].compactMap { $0 }.filter { point.midline || (location.side == "left" ? $0.position.x >= -1 : $0.position.x <= 1) }
                guard let hit = candidates.min(by: { norm($0.position - p) < norm($1.position - p) }),
                      var attachment = attachment(hit: hit, atlas: atlas, transformID: "jic-stage-to-bp3d-v1") else { return nil }
                attachment.precisionMM = norm(hit.position - sourcePoint)
                return AtlasLocation(point: point, sourceLocationID: location.id, side: location.side,
                    positionMM: hit.position, normal: normal, attachment: attachment)
            }
        }
    }

    nonisolated private static func attachment(hit: ContactHit, atlas: WholeBodyAtlas, transformID: String) -> SurfaceAttachment? {
        let surface = atlas.contactSurface
        guard surface.triangles.indices.contains(hit.triangleIndex) else { return nil }
        let t = surface.triangles[hit.triangleIndex]
        let a = surface.vertices[t.x], b = surface.vertices[t.y], c = surface.vertices[t.z]
        let v0 = b - a, v1 = c - a, v2 = hit.position - a
        let d00 = dot(v0, v0), d01 = dot(v0, v1), d11 = dot(v1, v1), d20 = dot(v2, v0), d21 = dot(v2, v1)
        let denominator = d00 * d11 - d01 * d01
        guard abs(denominator) > 1e-12 else { return nil }
        let v = (d11 * d20 - d01 * d21) / denominator, w = (d00 * d21 - d01 * d20) / denominator
        return .init(meshID: atlas.skinID, meshVersionOrHash: atlas.surfaceHash, triangleIndex: hit.triangleIndex,
                     barycentric: [1 - v - w, v, w], coordinateTransformID: transformID, calibrationStatus: .unreviewed)
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func norm(_ p: SIMD3<Double>) -> Double { sqrt(dot(p, p)) }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
