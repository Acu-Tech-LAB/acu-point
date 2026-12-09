import AcuPointKit
import SwiftUI

struct AcupointLessonView: View {
    enum Step: String, CaseIterable { case location = "位置", anatomy = "関連解剖", observation = "3D・エコー", recall = "確かめる" }
    private enum Cover: String, Identifiable { case section; var id: String { rawValue } }
    @Bindable var scan: ScanSession
    @Environment(PurchaseManager.self) private var purchases
    @State private var library = AcupointLearningLibrary()
    @State private var step: Step = .location
    @State private var expandedVicinityGroups: Set<VicinityGroups.Group> = []
    @State private var locationAnswerRevealed = false
    @State private var locatingAnswerRevealed = false
    @State private var anatomyAnswerRevealed = false
    @State private var notes = ""
    @State private var activeCover: Cover?
    @State private var showLibrary = false
    /// A point chosen from the list here starts at the first step; switching sides keeps the step.
    @State private var shownPointID: String?

    private var point: StandardAcupointCatalogFile.Point? { scan.learningPoint }
    private var lesson: TextbookLesson? { point.flatMap { library.lesson(code: $0.code) } }
    /// The lesson file holds no location text for any point, so the catalog's is the usual source.
    private var locationText: String { lesson.map(\.locationText).flatMap { $0.isEmpty ? nil : $0 } ?? point?.locationDescription ?? "" }
    private var locatingText: String { lesson.map(\.locatingText).flatMap { $0.isEmpty ? nil : $0 } ?? point?.locatingDescription ?? "" }
    private var version: String {
        let base = "lesson-v1/\(library.catalog?.source.fileSHA256 ?? "no-book")/\(scan.standardAcupointCatalog?.metadata.commit ?? "no-catalog")/\(lesson == nil ? "unmatched" : "matched")"
        return base
    }
    private var sideTitle: String {
        switch scan.learningSide { case "left": "本人の左"; case "right": "本人の右"; case "midline": "正中"; default: "左右未設定" }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("学習の段階", selection: $step) {
                ForEach(Step.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(12)
            if step == .observation { observation }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch step {
                        case .location: locationContent
                        case .anatomy: anatomyContent
                        case .recall: recallContent
                        case .observation: EmptyView()
                        }
                    }.padding(16).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Theme.background).tint(Theme.accent)
        .task(id: scan.learningKey) {
            library.load()
            if shownPointID != nil, shownPointID != point?.id { step = .location }
            shownPointID = point?.id
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--inspect-lesson") { step = .observation }
            #endif
            locationAnswerRevealed = false
            locatingAnswerRevealed = false
            anatomyAnswerRevealed = false
            if let point {
                let key = scan.learningKey
                await library.refresh(code: point.code, side: scan.learningSide)
                guard key == scan.learningKey, !Task.isCancelled else { return }
                notes = library.progress?.notes ?? ""
            }
            if step == .observation { await scan.prepareLessonObservation() }
        }
        .task(id: step) {
            if step == .observation, scan.learningObservation == .idle { await scan.prepareLessonObservation() }
        }
        .fullScreenCover(item: $activeCover) { cover in
            switch cover {
            case .section:
                VStack {
                    HStack { Text("\(point?.code ?? "") · \(sideTitle)"); Spacer(); Button("閉じる") { activeCover = nil } }.padding()
                    SectionPanel(session: scan, onFullScreen: nil)
                }.background(.black).foregroundStyle(.white)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Button { scan.goBack() } label: { Image(systemName: "chevron.left").frame(width: 32, height: 40) }.accessibilityLabel("戻る")
                VStack(alignment: .leading, spacing: 2) {
                    Text([point?.displayName, point?.code].compactMap { $0 }.joined(separator: "  ")).font(.title3.weight(.semibold))
                    Text(point?.meridianDisplayName ?? "").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
            }
            HStack {
                Label(sideTitle, systemImage: "figure.stand").font(.caption.weight(.semibold))
                Spacer()
                if let point, !point.midline {
                    ForEach(point.locations) { location in
                        Button(location.side == "left" ? "本人の左" : "本人の右") { scan.changeLearningLocation(location.id) }
                            .font(.caption).buttonStyle(.bordered)
                            .tint(scan.learningLocationID == location.id ? Theme.accent : .gray)
                    }
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 6).background(Theme.panel)
    }

    private var locationContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let lesson {
                if !lesson.specialRoles.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("要穴").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(lesson.specialRoles, id: \.self) { role in
                                Text(role).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 9)
                                    .foregroundStyle(Theme.accent).background(Theme.accent.opacity(0.10), in: Capsule())
                            }
                        }
                    }
                    .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }
                textCard("位置", text: locationText)
                textCard("取り方", text: locatingText)
                citation
            } else {
                if !locationText.isEmpty { textCard("位置", text: locationText) }
                if !locatingText.isEmpty { textCard("取り方", text: locatingText) }
                if !locationText.isEmpty || !locatingText.isEmpty { citation }
            }
            Button { step = .anatomy } label: { Label("関連解剖へ進む", systemImage: "arrow.right") }.buttonStyle(.borderedProminent)
        }
    }

    private var anatomyContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            anatomyFields
            if let lesson {
                ForEach(Array(lesson.notes.enumerated()), id: \.offset) { _, note in textCard("補足", text: note) }
                citation
            }
            Button { step = .observation } label: { Label("3D・エコーで見る", systemImage: "viewfinder") }.buttonStyle(.borderedProminent)
        }
    }

    private var anatomyFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lesson {
                ForEach(["muscleTendon", "motorNerve", "cutaneousNerve", "vessel"], id: \.self) { kind in
                    let values = lesson.anatomyFields.filter { $0.kind == kind }.map(\.text)
                    if !values.isEmpty { textCard(fieldTitle(kind), text: values.joined(separator: "\n")) }
                }
                if lesson.anatomyFields.contains(where: { $0.kind == "unparsed" }) {
                    textCard("その他の記載", text: lesson.anatomyFields.filter { $0.kind == "unparsed" }.map(\.text).joined(separator: "\n"))
                }
            } else if let sourceError = library.sourceError {
                Text(sourceError).font(.subheadline).foregroundStyle(.orange)
            } else {
                Text("この経穴の関連解剖データはありません。3Dモデルで構造を観察してください。")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var observation: some View {
        Group {
            switch scan.learningObservation {
            case .idle, .loading:
                VStack(spacing: 16) { ProgressView(); Text("この経穴の3Dと断面を準備しています") }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .unavailable(message):
                ContentUnavailableView {
                    Label("位置の観察データがありません", systemImage: "figure.stand")
                } description: { Text(message) } actions: {
                    Button("再試行") { Task { await scan.prepareLessonObservation() } }
                    Button("関連解剖を見る") { step = .anatomy }
                }
            case .ready:
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 850
                    let landscapeWorkspace = geometry.size.width >= 1180 && geometry.size.height >= 680
                    if landscapeWorkspace {
                        HStack(alignment: .top, spacing: 12) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    Label("断面の構造", systemImage: "text.magnifyingglass")
                                        .font(.headline).padding(.horizontal, 4)
                                    observationControls
                                        .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                                    vicinityContent
                                    profileContent
                                    associatedStructures
                                    nearbyStructures
                                }.padding(.vertical, 4)
                            }
                            .frame(width: min(380, geometry.size.width * 0.29))

                            VStack(alignment: .leading, spacing: 8) {
                                Label("3D・エコー", systemImage: "square.3.layers.3d")
                                    .font(.headline).padding(.horizontal, 4)
                                let panelHeight = min(600, max(420, geometry.size.height - 44))
                                HStack(spacing: 12) {
                                    lessonBody.frame(maxWidth: .infinity).frame(height: panelHeight)
                                    SectionPanel(session: scan, onFullScreen: { activeCover = .section })
                                        .frame(maxWidth: .infinity).frame(height: panelHeight)
                                }
                                .overlay {
                                    if scan.frame?.revision != scan.revision || scan.isComputing {
                                        ZStack { Theme.background.opacity(0.9); ProgressView("同じ断面を計算中…") }
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .padding(12).frame(maxWidth: 1600).frame(maxWidth: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 12) {
                                observationControls
                                let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                                layout {
                                    lessonBody.frame(height: wide ? 400 : 290)
                                    SectionPanel(session: scan, onFullScreen: { activeCover = .section }).frame(height: wide ? 400 : 330)
                                }
                                .overlay {
                                    if scan.frame?.revision != scan.revision || scan.isComputing {
                                        ZStack { Theme.background.opacity(0.9); ProgressView("同じ断面を計算中…") }
                                    }
                                }
                                vicinityContent
                                profileContent
                                associatedStructures
                                nearbyStructures
                            }.padding(12).frame(maxWidth: 1400).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private var observationControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(scan.learningAtReference ? "経穴の断面" : "操作中の断面").font(.subheadline.weight(.semibold))
                Spacer()
                Button("経穴へ戻す") { scan.restoreLessonReference() }.font(.caption).buttonStyle(.bordered)
            }
            HStack {
                Button("回旋 0°") { scan.setRotation(0) }.buttonStyle(.bordered)
                Button("回旋 90°") { scan.setRotation(90) }.buttonStyle(.bordered)
                Toggle("皮膚", isOn: $scan.skinVisible).fixedSize()
                Spacer()
            }.font(.caption)
            if let index = scan.selectedIndex, let structure = scan.pack?.structures.first(where: { $0.index == index }) {
                let current = scan.frame?.revision == scan.revision
                let inSection = current && (scan.frame?.stats.contains { $0.index == index } ?? false)
                Text("3Dで選択：\(structure.displayName) · \(current ? (inSection ? "断面にも表示" : "この断面には検出されていません") : "断面を更新中")")
                    .font(.caption).foregroundStyle(Theme.accent)
            }
        }
    }

    private var lessonBody: some View {
        ZStack(alignment: .topLeading) {
            Body3DView(session: scan, revision: scan.revision, selection: scan.selectedIndex,
                skinVisible: scan.skinVisible, resetToken: scan.cameraResetToken, zoomLevel: scan.zoomLevel,
                overviewToken: scan.overviewToken, acupointRevision: scan.acupointRevision,
                showAcupointNames: scan.showLessonAcupointNames)
            if scan.showLessonAcupointNames { AcupointLabelOverlay(state: scan.acupointLabels) }
            HStack(spacing: 8) {
                Toggle("経穴周囲だけ表示", isOn: $scan.localAnatomyDisplay)
                    .font(.caption.weight(.semibold)).tint(Theme.accent)
                    .padding(10).background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                    .fixedSize()
                Toggle(isOn: $scan.showLessonAcupointNames) {
                    Label("経穴名", systemImage: "character.textbox")
                }
                .toggleStyle(.button).font(.caption.weight(.semibold)).tint(Theme.accent)
                .padding(4).background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                .fixedSize()
                .accessibilityHint("3Dに経穴の名前を表示します")
            }.padding(10)
        }.clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var profileContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("断面の中央を通る構造").font(.headline)
            if let profile = scan.learningProfile, profile.revision == scan.frame?.revision, profile.revision == scan.revision {
                // Gaps with no model structure are skipped: only named structures are listed, so the ranges may jump.
                let named = profile.intervals.filter { $0.classification != "outside" && $0.structureIndex != nil }
                ForEach(named) { item in intervalRow(item) }
                if named.isEmpty {
                    Text("この断面の中央に構造は見つかりませんでした。").font(.subheadline)
                }
                if !profile.boundaryIntervals.isEmpty {
                    DisclosureGroup("細い構造も見る") {
                        ForEach(profile.boundaryIntervals.filter { $0.structureIndex != nil }) { item in intervalRow(item) }
                    }.font(.subheadline)
                }
            } else { ProgressView("断面を更新中") }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var vicinityContent: some View {
        let displayedDepthMM = scan.state?.depthMM ?? 40
        let displayedDepthCM = displayedDepthMM / 10
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("経穴の周囲の構造").font(.headline)
                Spacer()
                if let vicinity = scan.learningVicinity, vicinity.pointKey == scan.learningKey {
                    Text("\(vicinity.entries.filter { $0.minimumDepthMM <= displayedDepthMM + 1e-6 }.count)件")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                }
            }
            Text(String(format: "半径3 cm・深さ%.0f cm。深さはモデル上の値で、刺入の深さではありません。", displayedDepthCM))
                .font(.caption).foregroundStyle(Theme.secondaryText)
            if let vicinity = scan.learningVicinity, vicinity.pointKey == scan.learningKey {
                let entries = vicinity.entries.filter { $0.minimumDepthMM <= displayedDepthMM + 1e-6 }
                if entries.isEmpty {
                    Text("この範囲に構造はありません。").font(.subheadline)
                } else {
                    ForEach(vicinitySections(entries)) { section in
                        vicinitySection(section)
                    }
                }
            } else { ProgressView("読み込み中") }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    /// The name as the textbook would write it: no confirmed side prefix, and no part such as 「の長頭」.
    private func vicinitySections(_ entries: [PointCylinderEntry]) -> [VicinityGroups.Section] {
        let text = matchTerm((lesson?.anatomyFields ?? []).map(\.text).joined(separator: " "))
        let items = entries.map { entry -> VicinityGroups.Item in
            let structure = scan.pack?.structures.first { $0.index == entry.structureIndex }
            let name = structure?.nameJA ?? ""
            let prefix = structure?.laterality == "right" ? "右" : (structure?.laterality == "left" ? "左" : "")
            let term = !prefix.isEmpty && name.hasPrefix(prefix) ? String(name.dropFirst()) : name
            let whole = term.components(separatedBy: "の").first ?? term
            return .init(id: entry.structureIndex, group: .init(tissueKind: structure?.tissue.rawValue ?? ""),
                         isNamedInTextbook: whole.count >= 3 && text.contains(matchTerm(whole)), depthMM: entry.minimumDepthMM)
        }
        return VicinityGroups.sections(items)
    }

    private func vicinitySection(_ section: VicinityGroups.Section) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(section.group.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(section.top.count + section.rest.count)件").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            ForEach(section.top) { item in vicinityRow(item) }
            if !section.rest.isEmpty {
                DisclosureGroup("他\(section.rest.count)件", isExpanded: Binding(
                    get: { expandedVicinityGroups.contains(section.group) },
                    set: { if $0 { expandedVicinityGroups.insert(section.group) } else { expandedVicinityGroups.remove(section.group) } }
                )) {
                    ForEach(section.rest) { item in vicinityRow(item) }
                }
                .font(.subheadline)
                // A structure chosen on the body or in the section must not stay hidden in a closed list.
                .onChange(of: scan.selectedIndex, initial: true) { _, selected in
                    if section.rest.contains(where: { $0.id == selected }) { expandedVicinityGroups.insert(section.group) }
                }
            }
        }
        .padding(.top, 6)
    }

    private func vicinityRow(_ item: VicinityGroups.Item) -> some View {
        let structure = scan.pack?.structures.first { $0.index == item.id }
        return Button { scan.selectedIndex = item.id } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(structure?.displayName ?? "名称未設定の構造").font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(structure?.tissueJA ?? "組織分類未設定").font(.caption).foregroundStyle(Theme.secondaryText)
                        if item.isNamedInTextbook {
                            Text("関連解剖").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Theme.accent.opacity(0.1), in: Capsule())
                        }
                    }
                }
                Spacer(minLength: 4)
                Text(String(format: "深さ %.1f mm", item.depthMM))
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                Image(systemName: scan.selectedIndex == item.id ? "checkmark.circle.fill" : "scope")
                    .foregroundStyle(Theme.accent)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.vertical, 4)
    }

    private func intervalRow(_ interval: SectionLearningInterval) -> some View {
        let structure = interval.structureIndex.flatMap { index in scan.pack?.structures.first { $0.index == index } }
        return Button {
            if let structure { scan.selectedIndex = structure.index }
        } label: {
            HStack {
                Text(structure?.displayName ?? "名称未設定の構造").font(.subheadline)
                Spacer()
                Text(String(format: "%.1f–%.1f mm", interval.startDepthMM, interval.endDepthMM)).font(.caption.monospacedDigit())
            }.foregroundStyle(Theme.accent).padding(.vertical, 5)
        }.buttonStyle(.plain)
    }

    private var associatedStructures: some View {
        let candidates = textbookStructureCandidates
        return VStack(alignment: .leading, spacing: 8) {
            if !candidates.isEmpty { Text("関連解剖を3Dで見る").font(.headline) }
            ForEach(candidates) { structure in
                Button { scan.selectedIndex = structure.index } label: {
                    HStack { Text(structure.displayName); Spacer(); Image(systemName: scan.selectedIndex == structure.index ? "checkmark.circle.fill" : "scope") }
                }.font(.subheadline).padding(.vertical, 4)
            }
        }.padding(candidates.isEmpty ? 0 : 14).frame(maxWidth: .infinity, alignment: .leading).background(candidates.isEmpty ? Color.clear : Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var textbookStructureCandidates: [PackStructure] {
        guard let lesson, let pack = scan.pack else { return [] }
        let text = matchTerm(lesson.anatomyFields.map(\.text).joined(separator: " "))
        return pack.structures.filter {
            guard let name = $0.nameJA, name.count >= 3,
                  $0.laterality == scan.learningSide || $0.laterality == "both" || $0.laterality == "bilateral" || $0.laterality == "midline" || $0.laterality == "unspecified" else { return false }
            // The model carries laterality in both metadata and the display name.
            // Remove only a metadata-confirmed prefix for name-candidate matching.
            let prefix = $0.laterality == "right" ? "右" : ($0.laterality == "left" ? "左" : "")
            let term = !prefix.isEmpty && name.hasPrefix(prefix) ? String(name.dropFirst()) : name
            return term.count >= 3 && text.contains(matchTerm(term))
        }.sorted { $0.displayName < $1.displayName }
    }

    private var nearbyStructures: some View {
        DisclosureGroup("断面全体の構造") {
            if let frame = scan.frame, frame.revision == scan.revision {
            ForEach(frame.stats) { stat in
                if let structure = scan.pack?.structures.first(where: { $0.index == stat.index }) {
                    Button { scan.selectedIndex = stat.index } label: {
                        HStack { Text(structure.displayName); Spacer(); Text(structure.tissueJA).foregroundStyle(Theme.secondaryText) }
                    }.font(.subheadline).padding(.vertical, 4)
                }
            }
            } else { Text("断面を更新中です").font(.caption).foregroundStyle(Theme.secondaryText) }
        }.padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var recallContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("質問に答えてから、カードごとに答えを開いて確認します。").font(.subheadline).foregroundStyle(Theme.secondaryText)
            flashCard(question: "位置は？", isRevealed: $locationAnswerRevealed) {
                Text(locationText.isEmpty ? "この経穴の位置の記載は未収録です。" : locationText)
                    .font(.body).textSelection(.enabled)
            }
            flashCard(question: "取り方は？", isRevealed: $locatingAnswerRevealed) {
                Text(locatingText.isEmpty ? "この経穴の取り方の記載は未収録です。" : locatingText)
                    .font(.body).textSelection(.enabled)
            }
            if lesson != nil {
                flashCard(question: "関連解剖は？", isRevealed: $anatomyAnswerRevealed) {
                    anatomyFields
                }
            }
            Text("自己評価を記録").font(.headline)
            TextField("自分の言葉でメモ", text: $notes, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder)
            HStack {
                Button("もう一度") { save(.again) }.buttonStyle(.bordered)
                Button("説明できた") { save(.explained) }.buttonStyle(.borderedProminent)
            }.disabled(library.saving)
            if let record = library.progress, record.pointCode == point?.code, record.side == scan.learningSide {
                if record.lessonVersion != version {
                    Text("教材が更新されました。もう一度確認しましょう。")
                } else {
                    Text("\(sideTitle)の自己評価：\(record.rating == .again ? "もう一度" : "説明できた")")
                    Text(record.lastReviewedAt).font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            if let error = library.progressError { Text(error).font(.caption).foregroundStyle(.orange) }
            nextActions
        }
    }

    /// Where to go after the last step, so the learner does not have to step back through every screen.
    private var nextActions: some View {
        VStack(spacing: 10) {
            if scan.lessonReturnsToAtlas {
                nextButton("部位に戻る", symbol: "figure.arms.open") { scan.goBack() }
            }
            nextButton("経穴一覧に戻る", symbol: "list.bullet") { showLibrary = true }
            nextButton("ホームに戻る", symbol: "house") { scan.goHomeTop() }
        }
        .padding(.top, 10)
        .sheet(isPresented: $showLibrary) { AcupointLibraryView(session: scan).preferredColorScheme(.light) }
    }

    private func nextButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
    }

    private func flashCard<Answer: View>(
        question: String,
        isRevealed: Binding<Bool>,
        @ViewBuilder answer: () -> Answer
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(question).font(.headline)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isRevealed.wrappedValue.toggle() }
                } label: {
                    Label(isRevealed.wrappedValue ? "閉じる" : "開く", systemImage: isRevealed.wrappedValue ? "eye.slash" : "eye")
                        .frame(minWidth: 76)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(isRevealed.wrappedValue ? "答えを隠します" : "答えを表示します")
            }
            if isRevealed.wrappedValue {
                answer()
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private func save(_ rating: StudySelfRating) {
        guard let point else { return }
        let side = scan.learningSide, version = version, notes = notes
        Task { await library.record(code: point.code, side: side, version: version, rating: rating, notes: notes) }
    }
    private func textCard(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            Text(text.isEmpty ? "未収録です。" : text).font(.body).textSelection(.enabled)
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
    private func fieldTitle(_ kind: String) -> String {
        switch kind { case "muscleTendon": "筋・腱"; case "motorNerve": "筋枝"; case "cutaneousNerve": "皮枝"; case "vessel": "血管"; default: "その他" }
    }
    /// The one reference a learner sees here. Everything else about sources is in the home screen's info.
    private var citation: some View {
        Text("参考：新版 経絡経穴概論 第2版（医道の日本社）").font(.caption2).foregroundStyle(Theme.secondaryText)
    }
    private func matchTerm(_ value: String) -> String {
        value.replacingOccurrences(of: "侧", with: "側").replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
    }
}
