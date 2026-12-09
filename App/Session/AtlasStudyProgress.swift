import AcuPointKit
import Foundation
import Observation

/// Name-recall ratings. Kept in their own file because a lesson's rating means something else
/// ("could explain the location and anatomy") and is compared against the lesson's version.
@MainActor @Observable
final class AtlasStudyProgress {
    private static let version = "name-recall-v1"
    private(set) var records: [StudyProgressRecord] = []
    private(set) var error: String?
    private var store: StudyProgressStore?

    func refresh() async {
        if store == nil {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AcuPoints/name-recall-progress.json")
            do { store = try StudyProgressStore(fileURL: url) }
            catch { self.error = "進捗を開けませんでした。既存ファイルは保持しています: \(error.localizedDescription)"; return }
        }
        records = await store?.allRecords() ?? []
    }

    func record(code: String, side: String, remembered: Bool) async {
        guard let store else { error = error ?? "進捗の保存先がありません。"; return }
        do {
            try await store.record(pointCode: code, side: side, lessonVersion: Self.version, rating: remembered ? .explained : .again)
            records = await store.allRecords()
            error = nil
        } catch { self.error = "進捗を保存できませんでした: \(error.localizedDescription)" }
    }

    /// With a side, only that side counts (a midline point has one record of its own). Without one,
    /// a point counts once if either side was remembered: trunk ranges ask each point once.
    func rememberedCodes(side: String?) -> Set<String> {
        Set(records.filter { $0.rating == .explained && (side == nil || $0.side == side || $0.side == "midline") }.map(\.pointCode))
    }
}
