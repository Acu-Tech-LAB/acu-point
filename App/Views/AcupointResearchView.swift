import SwiftUI
import Translation

struct AcupointResearchView: View {
    enum Section: String, CaseIterable, Identifiable {
        case themes = "研究で取り扱われるテーマ"
        case coUse = "併用される経穴"
        case papers = "関連する主要な論文"
        var id: String { rawValue }
    }

    let pointCode: String
    let pointName: String
    @Environment(\.dismiss) private var dismiss
    @State private var library = AcupointResearchLibrary()
    @State private var section: Section = .themes
    @State private var query = ""
    @State private var selectedTag: String?
    @State private var paperPage = 0
    @State private var translations: [String: String] = [:]
    @State private var translationConfiguration: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var translationFailed = false

    private let pageSize = 5
    private var evidence: [AcupointResearchDataset.EvidenceCandidate] { library.evidence(for: pointCode) }
    private var coUse: [AcupointResearchDataset.CoUseCandidate] { library.coUse(for: pointCode) }
    private var papers: [AcupointResearchLibrary.Paper] { library.papers(for: pointCode) }

    private var tagCounts: [(key: String, label: String, count: Int, translated: Bool)] {
        var grouped: [String: (label: String, papers: Set<String>, translated: Bool)] = [:]
        for item in evidence {
            let paperKey = AcupointResearchLibrary.paperKey(doi: item.doi, title: item.title, year: item.year)
            for tag in Set((item.tags ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }) {
                let label = AcupointResearchLibrary.japaneseTag(tag) ?? tag
                let key = label.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                var bucket = grouped[key] ?? (label, [], false)
                bucket.papers.insert(paperKey)
                bucket.translated = bucket.translated || AcupointResearchLibrary.japaneseTag(tag) != nil
                grouped[key] = bucket
            }
        }
        return grouped.map { (key: $0.key, label: $0.value.label, count: $0.value.papers.count, translated: $0.value.translated) }
            .sorted { $0.count == $1.count ? $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending : $0.count > $1.count }
    }

    private var coUseGroups: [AcupointResearchLibrary.CoUseGroup] {
        let groups = library.coUseGroups(for: pointCode)
        guard !query.isEmpty else { return groups }
        return groups.filter { group in
            [group.code, group.name, group.paperTitles.joined(separator: " ")]
                .compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredPapers: [AcupointResearchLibrary.Paper] {
        papers.filter { paper in
            (selectedTag == nil || paper.tags.contains(where: { (AcupointResearchLibrary.japaneseTag($0) ?? $0).caseInsensitiveCompare(selectedTag!) == .orderedSame })) &&
            (query.isEmpty || [paper.title, paper.doi, paper.journal, paper.year]
                .compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }

    private var visiblePapers: [AcupointResearchLibrary.Paper] {
        let start = paperPage * pageSize
        return Array(filteredPapers.dropFirst(start).prefix(pageSize))
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.loadFailed {
                    ContentUnavailableView("研究データを読み込めません", systemImage: "doc.text.magnifyingglass",
                                           description: Text("アプリ内の研究データを確認できませんでした。"))
                } else if library.dataset == nil {
                    ProgressView("研究データを読み込み中")
                } else {
                    content
                }
            }
            .background(Theme.background)
            .navigationTitle("\(pointCode) \(pointName) · 研究エビデンス")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
            }
            .task {
                library.load()
                #if !targetEnvironment(simulator)
                if translationConfiguration == nil {
                    translationConfiguration = .init(source: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "ja"))
                }
                #endif
            }
            .onChange(of: section) { _, _ in refreshTranslations() }
            .onChange(of: paperPage) { _, _ in refreshTranslations() }
            .onChange(of: selectedTag) { _, _ in paperPage = 0; refreshTranslations() }
            .translationTask(translationConfiguration) { session in
                await translateVisibleContent(using: session)
            }
        }
        .tint(Theme.accent)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                noticeCard
                Picker("研究情報", selection: $section) {
                    ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if section != .themes || !query.isEmpty { searchField }
                switch section {
                case .themes: themeList
                case .coUse: coUseList
                case .papers: paperList
                }
                datasetFooter
            }
            .padding(16)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var noticeCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("文献データの読み方", systemImage: "info.circle.fill")
                .font(.headline).foregroundStyle(Theme.accent)
            Text("文献から抽出した研究テーマと経穴の記載です。疾患への効果や推奨を示す情報ではありません。同じ論文内での検出は、同一の介入群で併用されたことを必ずしも意味しません。")
                .font(.subheadline).foregroundStyle(Theme.secondaryText)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
            TextField(section == .coUse ? "経穴名・論文名で検索" : "論文名・DOIで検索", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("検索を消去")
            }
        }
        .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private var themeList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("研究テーマ（論文単位）").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                Spacer()
                if isTranslating { ProgressView().controlSize(.small); Text("日本語訳を準備中").font(.caption2).foregroundStyle(Theme.secondaryText) }
                else if translationFailed { Text("一部のタグは日本語訳未収載").font(.caption2).foregroundStyle(Theme.secondaryText) }
            }
            if tagCounts.isEmpty { emptyMessage("この経穴のテーマ候補はありません") }
            ForEach(tagCounts, id: \.key) { item in
                Button {
                    selectedTag = item.label
                    query = ""
                    section = .papers
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(translations["tag:\(item.key)"] ?? item.label)
                                .font(.body.weight(.medium)).foregroundStyle(.primary)
                            if translations["tag:\(item.key)"] != nil {
                                Text(item.label).font(.caption2).foregroundStyle(Theme.secondaryText)
                            } else if !item.translated {
                                Text("英語原タグ: \(item.label)").font(.caption2).foregroundStyle(Theme.secondaryText)
                            }
                        }
                        Spacer()
                        Text("\(item.count)論文").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .padding(13).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var coUseList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("同じ論文内に対象経穴とともに検出された経穴を、重複論文をまとめて表示しています。介入群での同時使用は原文確認が必要です。")
                .font(.caption).foregroundStyle(Theme.secondaryText)
            if coUseGroups.isEmpty { emptyMessage("併用候補がありません") }
            ForEach(coUseGroups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.code).font(.headline.monospaced())
                        if let name = group.name, !name.isEmpty { Text(name).font(.subheadline).foregroundStyle(Theme.secondaryText) }
                        Spacer()
                        Text("\(group.paperCount)論文").font(.caption.weight(.semibold).monospacedDigit())
                    }
                    if let patterns = group.patterns.first, !patterns.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("論文内で抽出された経穴群").font(.caption).foregroundStyle(Theme.secondaryText)
                            Text(patterns).font(.caption2.monospaced()).textSelection(.enabled)
                        }
                    }
                    DisclosureGroup("該当論文・原文コンテキスト") {
                        ForEach(group.items) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title ?? "題名未収録").font(.subheadline.weight(.medium))
                                metadataLine(year: item.year, journal: item.journal, doi: item.doi)
                                if let context = item.contexts, !context.isEmpty {
                                    Text(readableContext(context)).font(.caption).textSelection(.enabled)
                                }
                                Divider()
                            }.padding(.vertical, 4)
                        }
                    }
                    .font(.caption.weight(.medium))
                }
                .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var paperList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(filteredPapers.count)件の関連論文").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                Spacer()
                if isTranslating { ProgressView().controlSize(.small); Text("抄録を翻訳中").font(.caption2).foregroundStyle(Theme.secondaryText) }
            }
            if !filteredPapers.contains(where: { $0.abstract != nil }) {
                Text("利用条件を確認できる原文抄録がない論文は、抄録を収録せずDOIから確認できます。")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            if let selectedTag {
                HStack {
                    Text("テーマ: \(translations["tag:\(selectedTag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))"] ?? selectedTag)").font(.caption.weight(.semibold))
                    Spacer()
                    Button("解除") { self.selectedTag = nil }.font(.caption)
                }
            }
            if filteredPapers.isEmpty { emptyMessage("条件に合う論文はありません") }
            ForEach(Array(visiblePapers.enumerated()), id: \.element.id) { index, paper in
                paperCard(paper, translationIndex: index)
            }
            if filteredPapers.count > pageSize {
                HStack {
                    Button("前へ") { paperPage = max(0, paperPage - 1) }.disabled(paperPage == 0)
                    Spacer()
                    Text("\(paperPage + 1) / \((filteredPapers.count + pageSize - 1) / pageSize)").font(.caption.monospacedDigit())
                    Spacer()
                    Button("次へ") { if (paperPage + 1) * pageSize < filteredPapers.count { paperPage += 1 } }
                        .disabled((paperPage + 1) * pageSize >= filteredPapers.count)
                }
                .font(.subheadline.weight(.medium)).padding(.vertical, 6)
            }
            Text("並び順は関連候補の表示順です。被引用数や研究の質による重要度評価は行っていません。")
                .font(.caption2).foregroundStyle(Theme.secondaryText)
        }
    }

    private func paperCard(_ paper: AcupointResearchLibrary.Paper, translationIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(paper.title).font(.headline)
            metadataLine(year: paper.year, journal: paper.journal, doi: paper.doi)
            if !paper.tags.isEmpty {
                Text(paper.tags.prefix(5).joined(separator: " · ")).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            if let abstract = paper.abstract {
                VStack(alignment: .leading, spacing: 6) {
                    Label(paper.abstractJapanese == nil ? "抄録の日本語訳 · 端末内自動翻訳" : "抄録の日本語訳 · 収載訳", systemImage: "character.bubble")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                    if let translated = paper.abstractJapanese ?? translations["abstract:\(paper.id)"] {
                        Text(translated).font(.subheadline).textSelection(.enabled)
                        if let source = paper.abstract {
                            DisclosureGroup("英語原文抄録") {
                                Text(source).font(.caption).textSelection(.enabled).padding(.top, 5)
                            }.font(.caption)
                        }
                    } else if translationFailed {
                        Text("端末の翻訳機能を利用できません。DOIから原文を確認してください。")
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                    } else {
                        if translationConfiguration != nil {
                            Text(abstract).font(.subheadline).textSelection(.enabled)
                            Text("日本語訳を準備中です。初回は言語データのダウンロードが必要な場合があります。")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                        } else {
                            Text("日本語訳未収載。下の英語原文抄録を確認できます。")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                            DisclosureGroup("英語原文抄録") {
                                Text(abstract).font(.caption).textSelection(.enabled).padding(.top, 5)
                            }.font(.caption)
                        }
                    }
                    Text("原文出典: \(paper.attribution ?? paper.title)。本アプリでは日本語翻訳（翻訳による変更）を表示します。")
                        .font(.caption2).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
                    if let statement = paper.licenseStatement, !statement.isEmpty {
                        DisclosureGroup("出版社の原文ライセンス表記") {
                            Text(statement).font(.caption2).textSelection(.enabled).padding(.top, 4)
                        }
                        .font(.caption2)
                    }
                    if let license = paper.license, let licenseURL = paper.licenseURL, let url = URL(string: licenseURL) {
                        Link("ライセンス: \(license)", destination: url).font(.caption2)
                    } else if let license = paper.license {
                        Text("利用条件の版とリンクを確認できません: \(license)。商用配布前に原文で確認してください。")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                }
                .padding(11).background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Label("原文抄録は未収録（利用条件または抄録本文を確認できず）", systemImage: "doc.text.magnifyingglass")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            if let doi = paper.doi, let url = URL(string: "https://doi.org/\(doi)") {
                Link(destination: url) {
                    Label("DOIで論文を開く", systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.medium))
                }
            }
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private func metadataLine(year: String?, journal: String?, doi: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                if let year { Text(year) }
                if let journal { Text(journal) }
            }.font(.caption).foregroundStyle(Theme.secondaryText)
            if let doi { Text("DOI: \(doi)").font(.caption2).foregroundStyle(Theme.secondaryText).textSelection(.enabled) }
        }
    }

    private func readableContext(_ context: String) -> String {
        context
            .replacingOccurrences(of: "|", with: "\n")
            .replacingOccurrences(of: "Standard code:", with: "\n標準コード:")
            .replacingOccurrences(of: "Local/Chinese name:", with: "\n現地名:")
            .replacingOccurrences(of: "Context in study:", with: "\n論文中の記載:")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var datasetFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            Text("\(library.dataset?.scope?.evidenceFiles ?? 0)経穴別の抽出データを収録")
            if let generated = library.dataset?.generatedAtUTC { Text("データ生成: \(generated)") }
            Text("テーマ件数はDOIまたは題名・年で重複をまとめた論文数です。")
            Text("日本語訳は端末内の自動翻訳です。翻訳には原文照合が必要です。")
        }
        .font(.caption2).foregroundStyle(Theme.secondaryText).padding(.top, 8)
    }

    private var translationInputs: [(id: String, text: String)] {
        switch section {
        case .themes:
            return tagCounts.prefix(100).compactMap { item in
                !item.translated ? ("tag:\(item.key)", item.label) : nil
            }
        case .coUse:
            return []
        case .papers:
            return visiblePapers.compactMap { paper in paper.abstract.map { ("abstract:\(paper.id)", $0) } }
        }
    }

    private func refreshTranslations() {
        guard translationConfiguration != nil else { return }
        translationConfiguration?.invalidate()
    }

    @MainActor
    private func translateVisibleContent(using session: TranslationSession) async {
        let inputs = translationInputs.filter { translations[$0.id] == nil }
        guard !inputs.isEmpty else { isTranslating = false; return }
        isTranslating = true
        translationFailed = false
        let requests = inputs.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id) }
        do {
            for try await response in session.translate(batch: requests) {
                guard let id = response.clientIdentifier else { continue }
                translations[id] = response.targetText
            }
            isTranslating = false
        } catch {
            isTranslating = false
            translationFailed = true
        }
    }

    private func emptyMessage(_ text: String) -> some View {
        ContentUnavailableView(text, systemImage: "doc.text.magnifyingglass")
            .frame(maxWidth: .infinity).padding(.vertical, 8)
    }
}
