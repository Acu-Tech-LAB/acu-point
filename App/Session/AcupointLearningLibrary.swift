import AcuPointKit
import Foundation
import Observation

@MainActor @Observable
final class AcupointLearningLibrary {
    private(set) var catalog: TextbookLessonCatalog?
    private(set) var sourceError: String?
    private(set) var progressError: String?
    private(set) var progress: StudyProgressRecord?
    private(set) var saving = false
    private var store: StudyProgressStore?
    private var loaded = false
    private var progressKey = ""

    func load() {
        guard !loaded else { return }
        loaded = true
        let catalogURL = Bundle.main.url(forResource: "textbook-lessons", withExtension: "json", subdirectory: "Resources/Acupoints")
            ?? Bundle.main.url(forResource: "textbook-lessons", withExtension: "json")
        if let catalogURL {
            do { catalog = try JSONDecoder().decode(TextbookLessonCatalog.self, from: Data(contentsOf: catalogURL)) }
            catch { sourceError = "解剖教材データを読み込めませんでした: \(error.localizedDescription)" }
        } else {
            sourceError = "解剖教材データが見つかりません。"
        }
        do {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AcuPoints/study-progress.json")
            store = try StudyProgressStore(fileURL: url)
        } catch { progressError = "復習記録を開けませんでした。既存ファイルは保持しています: \(error.localizedDescription)" }
    }

    func lesson(code: String) -> TextbookLesson? { catalog?.lessons.first { $0.code == code } }

    func refresh(code: String, side: String) async {
        let key = "\(code)/\(side)"
        progressKey = key; progress = nil
        let entry = await store?.entry(pointCode: code, side: side)
        guard progressKey == key, !Task.isCancelled else { return }
        progress = entry
    }

    func record(code: String, side: String, version: String, rating: StudySelfRating, notes: String) async {
        guard let store else { progressError = progressError ?? "復習記録の保存先がありません。"; return }
        let key = "\(code)/\(side)"
        saving = true
        do {
            try await store.record(pointCode: code, side: side, lessonVersion: version, rating: rating, notes: notes)
            if progressKey == key { await refresh(code: code, side: side) }
            progressError = nil
        } catch { progressError = "保存できませんでした: \(error.localizedDescription)" }
        saving = false
    }
}
