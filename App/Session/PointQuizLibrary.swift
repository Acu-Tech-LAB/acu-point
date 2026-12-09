import AcuPointKit
import Foundation
import Observation

/// Multiple-choice questions, written in the exam's forms from this app's own data. No past exam question is stored.
@MainActor @Observable
final class PointQuizLibrary {
    enum Scope: String, CaseIterable, Identifiable {
        case all = "全身", arm = "上肢", leg = "下肢", trunk = "体幹・頭頸部"
        var id: String { rawValue }
        func includes(_ region: String) -> Bool {
            switch self {
            case .all: true
            case .arm: region == "arm"
            case .leg: region == "leg"
            case .trunk: region != "arm" && region != "leg"
            }
        }
    }
    struct Run: Equatable {
        let title: String
        var questions: [QuizQuestion]
        var index = 0
        var pick: Int?
        var missed: [QuizQuestion] = []
        var correct = 0
        var answered = 0
        var current: QuizQuestion? { questions.indices.contains(index) ? questions[index] : nil }
    }
    static let model3DKey = "model3D"
    static let specialMapKey = "specialMap"
    static let cunTrainingKey = "cunTraining"
    static let cunChoiceKey = "cunChoice"
    static let anatomyMapKey = "anatomyMap"
    static let layerMapKey = "layerMap"

    private(set) var points: [QuizPoint] = []
    private(set) var catalogPoints: [String: StandardAcupointCatalogFile.Point] = [:]
    private(set) var weakCodes: Set<String> = []
    private(set) var tallies: [String: QuizProgressStore.TopicTally] = [:]
    private(set) var run: Run?
    private(set) var isGenerating = false
    private(set) var error: String?
    private(set) var anatomyAvailable = false
    private(set) var anatomyMap: [AnatomyMapEntry] = []
    private(set) var layerMap: [LayerMapPoint] = []
    private var store: QuizProgressStore?

    func load(catalog: StandardAcupointCatalogFile?) async {
        if store == nil {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("AcuPoints/quiz-progress.json")
            do { store = try QuizProgressStore(fileURL: url) }
            catch { self.error = "クイズの記録を開けませんでした。既存ファイルは保持しています: \(error.localizedDescription)" }
        }
        await refreshProgress()
        guard points.isEmpty, let catalog else { return }
        let named = catalog.points.filter { !$0.name.isEmpty }
        catalogPoints = Dictionary(named.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        let anatomy = Self.loadAnatomy()
        anatomyAvailable = !anatomy.isEmpty
        anatomyMap = Self.loadAnatomyMap()
        layerMap = Self.loadLayerMap()
        points = QuizAnatomyText.keepingRepeatedTerms(named.map { point in
            QuizPoint(code: point.code, name: point.name, meridianID: point.meridianID, meridianName: point.meridianDisplayName,
                      order: point.pointOrder, region: point.sourceRegion, location: point.locationDescription, anatomy: anatomy[point.code] ?? [:])
        })
    }

    /// Absence is valid: the entry then offers no course.
    private static func loadAnatomyMap() -> [AnatomyMapEntry] {
        guard let url = Bundle.main.url(forResource: "anatomy-map", withExtension: "json", subdirectory: "Resources/Acupoints")
                ?? Bundle.main.url(forResource: "anatomy-map", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(AnatomyMapFile.self, from: data) else { return [] }
        return file.entries
    }

    private static func loadLayerMap() -> [LayerMapPoint] {
        guard let url = Bundle.main.url(forResource: "layer-map", withExtension: "json", subdirectory: "Resources/Acupoints")
                ?? Bundle.main.url(forResource: "layer-map", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(LayerMapFile.self, from: data) else { return [] }
        return file.points
    }

    private static func loadAnatomy() -> [String: [QuizAnatomyKind: [String]]] {
        guard let url = Bundle.main.url(forResource: "textbook-lessons", withExtension: "json", subdirectory: "Resources/Acupoints")
                ?? Bundle.main.url(forResource: "textbook-lessons", withExtension: "json"),
              let data = try? Data(contentsOf: url), let catalog = try? JSONDecoder().decode(TextbookLessonCatalog.self, from: data) else { return [:] }
        let kinds: [String: QuizAnatomyKind] = ["muscleTendon": .muscle, "motorNerve": .motorNerve, "cutaneousNerve": .cutaneousNerve, "vessel": .vessel]
        var result: [String: [QuizAnatomyKind: [String]]] = [:]
        for lesson in catalog.lessons {
            for field in lesson.anatomyFields {
                guard let kind = kinds[field.kind] else { continue }
                result[lesson.code, default: [:]][kind, default: []] += QuizAnatomyText.terms(in: field.text, kind: kind)
            }
        }
        return result
    }

    private func refreshProgress() async {
        weakCodes = await store?.weakCodes() ?? []
        tallies = await store?.topicTallies() ?? [:]
    }

    func targetCount(scope: Scope, weakOnly: Bool, access: Set<String>?) -> Int { targets(scope: scope, weakOnly: weakOnly, access: access).count }

    private func targets(scope: Scope, weakOnly: Bool, access: Set<String>?) -> [QuizPoint] {
        points.filter { scope.includes($0.region) && (access?.contains($0.code) ?? true) && (!weakOnly || weakCodes.contains($0.code)) }
    }

    func start(title: String, topics: [QuizTopic], scope: Scope, count: Int, weakOnly: Bool, access: Set<String>?) async {
        guard !isGenerating else { return }
        isGenerating = true
        defer { isGenerating = false }
        let weak = weakCodes
        // Only a sample of a large range is turned into questions: anatomy alone yields thousands.
        let all = targets(scope: scope, weakOnly: weakOnly, access: access)
        let sample = Array((all.filter { weak.contains($0.code) } + all.filter { !weak.contains($0.code) }.shuffled()).prefix(max(40, count * 2)))
        let universe = points
        let questions = await Task.detached(priority: .userInitiated) {
            var rng = SystemRandomNumberGenerator()
            return PointQuizGenerator.questions(topics: topics, targets: sample, universe: universe, count: count, weakCodes: weak, using: &rng)
        }.value
        run = Run(title: title, questions: questions)
        error = questions.isEmpty ? "この範囲では問題を作れませんでした。範囲を広げてください。" : nil
    }

    func answer(_ choice: Int) {
        guard var current = run, current.pick == nil, let question = current.current else { return }
        current.pick = choice
        current.answered += 1
        let isRight = choice == question.answerIndex
        if isRight { current.correct += 1 } else { current.missed.append(question) }
        run = current
        record(code: question.focusCode, topicKey: question.topic.rawValue, correct: isRight)
    }

    func next() {
        guard var current = run, current.pick != nil else { return }
        current.index += 1
        current.pick = nil
        run = current
    }

    func retryMissed() {
        guard let current = run, !current.missed.isEmpty else { return }
        run = Run(title: "間違えた問題", questions: current.missed.shuffled())
    }

    func endRun() { run = nil }

    func record(code: String?, topicKey: String, correct: Bool) {
        Task {
            do {
                try await store?.record(code: code, topicKey: topicKey, correct: correct)
                await refreshProgress()
            } catch { self.error = "クイズの記録を保存できませんでした: \(error.localizedDescription)" }
        }
    }
}
