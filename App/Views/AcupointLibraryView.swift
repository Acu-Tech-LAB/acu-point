import AcuPointKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
private final class AcupointLibraryModel {
    private(set) var points: [TreatmentPoint] = []
    private(set) var message: String?
    private var repository: AcupointRepository?

    func load(repository: AcupointRepository?) async {
        self.repository = repository
        guard repository != nil else { message = "ローカルデータを開けませんでした。"; return }
        await refresh()
    }

    func refresh() async {
        guard let repository else { return }
        points = await repository.currentArchive().treatmentPoints.sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(name: String, category: String, notes: String, x: String, y: String, z: String) async {
        guard let repository else { return }
        let coordinates: Point3DMM?
        if x.isEmpty && y.isEmpty && z.isEmpty { coordinates = nil }
        else if let px = Double(x), let py = Double(y), let pz = Double(z), px.isFinite, py.isFinite, pz.isFinite {
            coordinates = .init(x: px, y: py, z: pz)
        } else { message = "座標はmm単位の数値3つで入力してください。未配置ならすべて空欄にします。"; return }

        let now = ISO8601DateFormatter().string(from: Date())
        let point = TreatmentPoint(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category.isEmpty ? "独自ポイント" : category, notes: notes, createdAt: now, updatedAt: now,
            positionMM: coordinates, provenance: .init(sourceURL: "user://local", author: "local user", version: "1",
                file: "AcuPoints/user-data.json", license: "user-authored", retrievedAt: now))
        do { try await repository.upsertTreatmentPoint(point); await refresh(); message = "保存しました。" }
        catch { message = "保存できませんでした: \(error.localizedDescription)" }
    }

    func delete(_ point: TreatmentPoint) async {
        do { try await repository?.deleteTreatmentPoint(id: point.id); await refresh() }
        catch { message = "削除できませんでした: \(error.localizedDescription)" }
    }

    func exportData() async -> Data? {
        do { return try await repository?.exportJSON() }
        catch { message = "JSONを書き出せませんでした: \(error.localizedDescription)"; return nil }
    }

    func importData(_ data: Data) async {
        do {
            if let document = try MeridianStudioImport.decode(data) {
                guard let repository else { message = "ローカルデータを開けませんでした。"; return }
                let now = ISO8601DateFormatter().string(from: Date())
                for point in document.acupoints {
                    try await repository.upsertTreatmentPoint(
                        MeridianStudioImport.treatmentPoint(point, model: document.model, version: document.version, now: now)
                    )
                }
                await refresh()
                let knownHashes = [
                    "1d52c883c830ff9bc53d146fe8fd199569735a6921569a401b0e05ded4825018",
                    "07a207b8310e99d3a366c669fdeccc5d00f49af9a3f1137048f9fcffa8d869e9"
                ]
                let mapped = document.model.hash.map { knownHashes.contains($0.lowercased()) } ?? false
                message = "\(document.acupoints.count)点を取り込みました。\(mapped ? "" : "位置は未配置です。")"
            } else {
                try await repository?.importJSON(data)
                await refresh()
                message = "JSONを読み込みました。標準カタログは読み取り専用です。"
            }
        }
        catch { message = "JSONを読み込めませんでした: \(error.localizedDescription)" }
    }
}

private struct AcuPointJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct AcupointLibraryView: View {
    let session: ScanSession
    @Environment(PurchaseManager.self) private var purchases
    @Environment(\.dismiss) private var dismiss
    @State private var model = AcupointLibraryModel()
    @State private var showEditor = false
    @State private var document = AcuPointJSONDocument()
    @State private var exportReady = false
    @State private var showImporter = false
    @State private var catalogSearch = ""

    private var catalogPoints: [StandardAcupointCatalogFile.Point] {
        var seen = Set<String>()
        var points = (session.standardAcupointCatalog?.points ?? []).filter { seen.insert($0.code).inserted }
        if !purchases.hasAccess { points = points.filter(AcuPointsLiteAccess.includes) }
        let query = catalogSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return points.filter { query.isEmpty || $0.matches(query: query) }.sorted {
            if $0.meridianID != $1.meridianID { return $0.meridianID < $1.meridianID }
            return ($0.pointOrder ?? Int.max) < ($1.pointOrder ?? Int.max)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("経穴を選ぶとレッスンが開きます。", systemImage: "book.closed")
                }
                Section("経穴 · \(catalogPoints.count)") {
                    if !purchases.hasAccess {
                        Text("無料プレビューは前腕21点です。")
                            .font(.footnote).foregroundStyle(.secondary)
                        NavigationLink("買い切りを見る") { PremiumOfferView() }
                    }
                    TextField("名前・読み・コードで検索", text: $catalogSearch)
                    ForEach(catalogPoints) { point in
                        Button {
                            dismiss()
                            session.startLesson(point: point)
                        } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Color.red).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack { Text(point.code).font(.caption.monospaced()).foregroundStyle(.secondary); Text(point.displayName).font(.headline) }
                                    Text([point.reading, point.meridianDisplayName].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("学ぶ")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(point.surfaceUnavailable ? Theme.secondaryText : Theme.accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if purchases.hasAccess {
                Section("人体3Dに配置済み · \(session.treatmentPoints.count)") {
                    if session.treatmentPoints.isEmpty {
                        Text("まだありません。人体3Dを開き、「経穴配置」を選んで体表をタップしてください。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(session.treatmentPoints) { point in
                        HStack {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(point.name).font(.headline)
                                Text("\(point.customAttributes["packID"] ?? "部位未設定") · 未校正")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) { Task { await session.deleteAcupoint(point) } } label: {
                                Image(systemName: "trash")
                            }.accessibilityLabel("\(point.name)を削除")
                        }
                    }
                }
                Section("独自ポイント · \(model.points.count)") {
                    if model.points.isEmpty {
                        ContentUnavailableView("ポイントはまだありません", systemImage: "mappin.and.ellipse", description: Text("＋から学習用ポイントを追加できます。"))
                    }
                    ForEach(model.points) { point in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(point.name).font(.headline)
                                Spacer()
                                Text(point.reviewStatus == .unreviewed ? "未校正" : point.reviewStatus.rawValue)
                                    .font(.caption2).padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(.orange.opacity(0.14), in: Capsule())
                            }
                            Text(point.category).font(.subheadline).foregroundStyle(.secondary)
                            if let p = point.positionMM { Text(String(format: "X %.1f · Y %.1f · Z %.1f mm", p.x, p.y, p.z)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            else { Text("位置未設定").font(.caption).foregroundStyle(.secondary) }
                            if !point.notes.isEmpty { Text(point.notes).font(.footnote).lineLimit(2) }
                        }
                        .swipeActions {
                            Button(role: .destructive) { Task { await model.delete(point) } } label: { Label("削除", systemImage: "trash") }
                        }
                    }
                }
                }
                if let message = model.message { Section { Text(message).font(.footnote).foregroundStyle(.secondary) } }
            }
            .navigationTitle("経穴・ポイント")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                if purchases.hasAccess {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("JSONを読み込む", systemImage: "square.and.arrow.down") { showImporter = true }
                        Button("JSONを書き出す", systemImage: "square.and.arrow.up") {
                            Task { if let data = await model.exportData() { document = AcuPointJSONDocument(data: data); exportReady = true } }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    Button { showEditor = true } label: { Image(systemName: "plus") }.accessibilityLabel("ポイントを追加")
                }
                }
            }
            .task { await model.load(repository: session.pointRepository) }
            .sheet(isPresented: $showEditor) {
                TreatmentPointEditor { name, category, notes, x, y, z in
                    await model.save(name: name, category: category, notes: notes, x: x, y: y, z: z)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                guard case let .success(url) = result else { return }
                Task {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) { await model.importData(data) }
                }
            }
            .fileExporter(isPresented: $exportReady, document: document, contentType: .json, defaultFilename: "acupoints-v1.json") { _ in }
        }
    }
}

private struct TreatmentPointEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "独自ポイント"
    @State private var notes = ""
    @State private var x = ""
    @State private var y = ""
    @State private var z = ""
    let onSave: (String, String, String, String, String, String) async -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("ポイント") {
                    TextField("名前", text: $name)
                    TextField("カテゴリ", text: $category)
                    TextField("メモ", text: $notes, axis: .vertical).lineLimit(2...5)
                }
                Section("任意の位置 · mm") {
                    TextField("X", text: $x).keyboardType(.numbersAndPunctuation)
                    TextField("Y", text: $y).keyboardType(.numbersAndPunctuation)
                    TextField("Z", text: $z).keyboardType(.numbersAndPunctuation)
                    Text("3座標すべてを入力するか、すべて空欄にしてください。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("新しいポイント")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await onSave(name, category, notes, x, y, z); dismiss() } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ((x.isEmpty || y.isEmpty || z.isEmpty) && !(x.isEmpty && y.isEmpty && z.isEmpty)))
                }
            }
        }
    }
}
