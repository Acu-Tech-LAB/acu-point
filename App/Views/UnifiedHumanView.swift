import AcuPointKit
import SwiftUI

enum AtlasPalette {
    /// Dark enough for 4.5:1 text on the white label plate; every meridian has its own hue.
    static func meridian(_ id: String) -> Color {
        let hex: [String: UInt32] = ["LU": 0x0F6FB5, "LI": 0x8A5A00, "ST": 0xB3261E, "SP": 0xA8326E,
            "HT": 0xC2410C, "SI": 0x7A4FBF, "BL": 0x1D4ED8, "KI": 0x334155, "PC": 0xBE185D,
            "TE": 0x0E7490, "SJ": 0x0E7490, "GB": 0x15803D, "LR": 0x4D7C0F, "GV": 0x6D28D9, "CV": 0x0F766E]
        guard let value = hex[id] else { return Theme.accent }
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
    static func meridianShortName(_ id: String) -> String {
        let names = ["LU": "肺経", "LI": "大腸経", "ST": "胃経", "SP": "脾経", "HT": "心経", "SI": "小腸経", "BL": "膀胱経",
            "KI": "腎経", "PC": "心包経", "TE": "三焦経", "SJ": "三焦経", "GB": "胆経", "LR": "肝経", "GV": "督脈", "CV": "任脈"]
        return names[id] ?? id
    }
    static func layer(_ layer: AtlasLayer) -> Color {
        switch layer {
        case .skin: Color(red: 0.70, green: 0.52, blue: 0.39)
        case .bone: Color(red: 0.63, green: 0.58, blue: 0.43)
        case .muscle, .artery, .points: Color(red: 0.79, green: 0.24, blue: 0.24)
        case .vein: .blue
        case .nerve: Color(red: 0.70, green: 0.53, blue: 0.08)
        default: Theme.accent
        }
    }
}

/// The scene's bottom bar keeps icons only on a narrow screen, where text no longer fits.
private struct CompactBarLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact { configuration.icon } else { Label { configuration.title } icon: { configuration.icon } }
    }
}

struct UnifiedHumanView: View {
    let scan: ScanSession
    @Bindable var model: HumanAtlasSession
    @Environment(PurchaseManager.self) private var purchases
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showPlans = false
    @State private var sidebarTab = ProcessInfo.processInfo.arguments.contains("--inspect-layers") ? "レイヤー" : "探す"
    @State private var searchKind = "経穴"
    @State private var showControls = false
    @State private var showLibrary = false

    private var points: [StandardAcupointCatalogFile.Point] {
        (scan.standardAcupointCatalog?.points ?? []).filter { p in
            let q = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
            let inRegion: Bool
            if let member = model.containsPoint(p) {
                inRegion = member
            } else if let side = model.footFocusSide {
                inRegion = p.sourceRegion == "leg" && p.locations.contains { $0.side == side }
            } else if let side = model.handFocusSide {
                inRegion = p.sourceRegion == "arm" && p.locations.contains { $0.side == side }
            } else if let region = model.regionID {
                inRegion = p.locations.contains { StandardAcupointProjector.packID(for: p, locationID: $0.id) == region }
            } else { inRegion = true }
            return inRegion && (model.specialGroup?.codes.contains(p.code) ?? true) && (model.pointAccess?.contains(p.code) ?? true) && (model.meridianID == nil || p.meridianID == model.meridianID) &&
                (q.isEmpty || p.matches(query: q))
        }.sorted { $0.meridianID == $1.meridianID ? ($0.pointOrder ?? 999) < ($1.pointOrder ?? 999) : $0.meridianID < $1.meridianID }
    }
    private var structures: [WholeBodyStructure] {
        (model.atlas?.structures ?? []).filter { s in
            let q = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
            return (model.regionID == nil || s.regions.contains(model.regionID!)) &&
                (q.isEmpty || [s.name, s.id, s.primary.structure.nameEN, s.primary.structure.tissueJA].contains { $0.localizedCaseInsensitiveContains(q) })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 850
            VStack(spacing: 0) {
                header(wide: wide)
                if case let .failed(message) = model.load {
                    ContentUnavailableView {
                        Label("全身データを開けませんでした", systemImage: "exclamationmark.triangle")
                    } description: { Text(message) } actions: {
                        Button("再読み込み") { Task { await model.loadIfNeeded(catalog: scan.standardAcupointCatalog, manifests: scan.manifests) } }
                    }
                } else if model.load != .ready {
                    VStack(spacing: 18) {
                        ProgressView().tint(Theme.accent).controlSize(.large)
                        Text("1つの人体にデータをまとめています").font(.headline)
                        Text("全身の皮膚・解剖構造・経穴・経絡を準備中").font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 12) {
                        if wide {
                            VStack(spacing: 12) {
                                if model.layerRun != nil {
                                    ScrollView { layerPanel }
                                } else if model.anatomyRun != nil {
                                    ScrollView { anatomyPanel }
                                } else if model.cunRun != nil {
                                    ScrollView { cunPanel }
                                } else if model.mapQuiz != nil {
                                    ScrollView { mapQuizPanel }
                                } else if model.recall != nil {
                                    recallPanel
                                    Spacer(minLength: 0)
                                } else {
                                    controls.frame(maxHeight: .infinity)
                                    if model.selection != nil { detail.frame(maxHeight: 310) }
                                }
                            }.frame(width: geometry.size.width > 1200 ? 330 : 290)
                        }
                        VStack(spacing: 10) {
                            scene
                            if model.layerRun != nil {
                                if !wide { ScrollView { layerPanel }.frame(maxHeight: geometry.size.height * 0.48) }
                            } else if model.anatomyRun != nil {
                                if !wide { ScrollView { anatomyPanel }.frame(maxHeight: geometry.size.height * 0.48) }
                            } else if model.cunRun != nil {
                                if !wide { ScrollView { cunPanel }.frame(maxHeight: geometry.size.height * 0.48) }
                            } else if model.mapQuiz != nil {
                                if !wide { ScrollView { mapQuizPanel }.frame(maxHeight: geometry.size.height * 0.48) }
                            } else if model.recall == nil {
                                if model.specialGroup != nil { specialMapBar } else { regionBar }
                                if !wide, model.selection != nil { detail.frame(maxHeight: 220) }
                            } else if !wide {
                                recallPanel
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.padding(wide ? 16 : 10)
                }
                footer
            }
            .background(Theme.background)
            .sheet(isPresented: $showControls) {
                NavigationStack {
                    controls.navigationTitle("人体の表示と検索")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { showControls = false } } }
                }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showLibrary) { AcupointLibraryView(session: scan) }
            .sheet(isPresented: $showPlans) { NavigationStack { PremiumOfferView() } }
            .onChange(of: scan.screen) { _, screen in if screen == .workspace || screen == .lesson { showLibrary = false } }
            .task {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--inspect-layers") { sidebarTab = "レイヤー" }
                #endif
                await model.prepare(scan: scan)
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--inspect-layers") { sidebarTab = "レイヤー" }
                if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "--inspect-lesson"),
                   i + 1 < ProcessInfo.processInfo.arguments.count,
                   let point = scan.standardAcupointCatalog?.points.first(where: { $0.code == ProcessInfo.processInfo.arguments[i+1] }) {
                    scan.startLesson(point: point)
                }
                await model.inspectCunFromArguments()
                #endif
            }
        }
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 10) {
            Button { scan.goHome() } label: { Image(systemName: "chevron.left").frame(width: 32, height: 40) }
                .accessibilityLabel("戻る")
            Image("HeaderIcon").resizable().scaledToFit().frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Acu-Points").font(.title3.weight(.bold))
            }
            Spacer(minLength: 4)
            if !wide {
                if !model.isQuizzing {
                    Button { showControls = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 36, height: 40) }
                        .accessibilityLabel("検索とレイヤー")
                }
            }
            if purchases.hasAccess {
                Button { showLibrary = true } label: { Image(systemName: "mappin.and.ellipse").font(.title3).frame(width: 40, height: 40) }
                    .accessibilityLabel("経穴・独自ポイントを管理")
            }
        }.tint(Theme.accent).padding(.horizontal, 16).padding(.vertical, 10).background(Theme.panel)
    }

    private var scene: some View {
        ZStack(alignment: .topLeading) {
            if let image = model.stillImage {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.91, green: 0.94, blue: 0.93))
                    .accessibilityLabel("人体の静止表示。3D操作を再開するには再開ボタンを押してください。")
            } else {
            WholeBodyScene(model: model, scan: scan,
                renderKey: "\(model.layers.map(\.rawValue).sorted())|\(model.skinOpacity)|\(String(describing: model.selection))|\(model.learningSide)|\(model.meridianID ?? "")|\(model.regionID ?? "")|\(model.learningRegion?.id ?? "")|\(model.pointAccess == nil)|\(model.specialGroup?.id ?? "")|\(model.recallKey)|\(model.cameraToken)|\(model.localDisplay)|\(model.economicalRendering)|\(scan.acupointRevision)")
                .accessibilityLabel("全身の3D人体。1本指で回転、2本指で移動、ピンチで拡大。経穴と構造は検索からも選べます。")
            }
            if model.showsLabels { AtlasLabelOverlay(state: model.labelState).accessibilityHidden(true) }
            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(specialMapTitle ?? learningRegionTitle ?? model.footFocusSide.map { $0 == "left" ? "左足・足関節" : "右足・足関節" } ?? model.handFocusSide.map { $0 == "left" ? "左手・手関節" : "右手・手関節" } ?? model.regionID.flatMap { model.atlas?.packTitles[$0] } ?? model.meridianID.flatMap { scan.standardAcupointCatalog?.meridianTitle($0) } ?? "全身")
                            .font(.headline)
                    }
                    Spacer()
                    HStack(spacing: 0) {
                        Button(model.viewsFromAbove ? "足背" : "前面") { model.setFacing(back: false) }
                        Divider().frame(height: 16).padding(.horizontal, 12)
                        Button(model.viewsFromAbove ? "足底" : "背面") { model.setFacing(back: true) }
                    }.font(.caption.weight(.semibold)).padding(11)
                        .background(.white.opacity(0.9), in: Capsule())
                }
                if model.interaction == .place {
                    HStack {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.accent)
                        TextField("ポイント名を入力して皮膚をタップ", text: $model.newPointName)
                            .textFieldStyle(.roundedBorder)
                        Button("終了") { model.interaction = .explore }
                    }.padding(10).background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 12))
                }
                Spacer()
                if !model.isQuizzing {
                meridianLegend
                HStack {
                    if model.rendering {
                        ProgressView().controlSize(.small)
                        Text("構造を準備中 · \(model.renderedCount)").font(.caption)
                    } else {
                        Text(labelStatus).font(.caption).lineLimit(2)
                    }
                    Spacer()
                    if model.specialGroup != nil, !model.rendering {
                        Button { model.startMapQuiz() } label: {
                            Label("クイズ", systemImage: "checklist").font(.subheadline.weight(.semibold))
                        }.buttonStyle(.borderedProminent).tint(Theme.accent)
                    } else if model.canStartRecall, !model.rendering {
                        Button { startRecall() } label: {
                            Label(model.recallIsTrace ? "たどる" : "覚える", systemImage: "brain.head.profile")
                                .font(.subheadline.weight(.semibold))
                        }.buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                    Button { model.labelsVisible.toggle() } label: {
                        Label("名前", systemImage: model.labelsVisible ? "character.textbox" : "textformat.slash")
                            .labelStyle(CompactBarLabelStyle(compact: sizeClass == .compact))
                    }.font(.caption.weight(.semibold))
                        .accessibilityLabel(model.labelsVisible ? "経穴名を隠す" : "経穴名を表示する")
                    Button {
                        if model.stillImage != nil { model.resumeRendering() }
                        else { model.freezeRequested = true }
                    } label: {
                        Label(model.stillImage == nil ? "静止して読む" : "3Dを再開", systemImage: model.stillImage == nil ? "pause.circle" : "play.circle")
                            .labelStyle(CompactBarLabelStyle(compact: sizeClass == .compact))
                    }.font(.caption.weight(.semibold)).disabled(model.rendering || model.freezeRequested)
                    if purchases.hasAccess {
                        Button {
                            model.resumeRendering()
                            model.layers.insert(.skin); model.interaction = model.interaction == .place ? .explore : .place
                        } label: {
                            Label("配置", systemImage: "plus.circle").font(.subheadline.weight(.semibold))
                                .labelStyle(CompactBarLabelStyle(compact: sizeClass == .compact))
                        }
                            .buttonStyle(.bordered).tint(Theme.accent)
                            .accessibilityLabel("全身に独自ポイントを配置")
                    }
                }.padding(10).background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(16)
        }
        .onChange(of: model.layers) { _, _ in model.resumeRendering() }
        .onChange(of: model.meridianID) { _, _ in model.resumeRendering() }
        .onChange(of: model.learningSide) { _, _ in model.resumeRendering() }
        .onChange(of: model.selection) { _, _ in model.resumeRendering() }
        .onChange(of: model.skinOpacity) { _, _ in model.resumeRendering() }
        .onChange(of: model.localDisplay) { _, _ in model.resumeRendering() }
        .tint(Theme.accent)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.accent.opacity(0.08)))
    }

    private func startRecall() {
        let title = learningRegionTitle ?? model.meridianID.map(meridianTitle) ?? ""
        model.startRecall(title: title)
    }

    private var specialMapTitle: String? {
        if let run = model.layerRun { return "重なりスルー · \(run.drill?.name ?? run.course.title)" }
        if let run = model.anatomyRun { return "筋の地図 · \(run.course.title)" }
        if let run = model.cunRun { return "取穴 · \(run.ruler?.title ?? run.course.title)" }
        guard let group = model.specialGroup else { return nil }
        return "要穴マップ · \(group.title)"
    }

    /// Replaces the range chips on the map: a range would leave the map, and the kinds are what is being compared.
    private var specialMapBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Picker("左右", selection: $model.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented).frame(width: 96)
                ForEach(SpecialPointGroup.all) { group in
                    Button { model.openSpecialMap(group) } label: {
                        regionChipLabel(group.title, selected: model.specialGroup == group)
                    }.buttonStyle(.plain)
                }
            }.padding(4)
        }
    }

    private var mapQuizPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run = model.mapQuiz {
                HStack {
                    Label("要穴マップ · \(run.title)", systemImage: "checklist").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.endMapQuiz() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .tint(Theme.secondaryText).accessibilityLabel("クイズを終わる")
                }
                if let question = run.current {
                    ProgressView(value: Double(run.index), total: Double(max(1, run.questions.count))).tint(Theme.accent)
                    Text("問題 \(run.index + 1) / \(run.questions.count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                    Text(stemText(question.stem)).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if run.pick != nil { mapExplanation(question, pick: run.pick) }
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                        Button { model.answerMapQuiz(index) } label: { quizChoice(index, choice, answerIndex: question.answerIndex, pick: run.pick) }
                            .buttonStyle(.plain)
                    }
                } else {
                    Text("\(run.correct) / \(run.answered)問 正解").font(.title2.weight(.bold)).foregroundStyle(Theme.accent)
                    HStack(spacing: 10) {
                        if !run.missed.isEmpty {
                            Button { model.retryMapMissed() } label: {
                                Text("\(run.missed.count)問をもう一度").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                        }
                        Button { model.endMapQuiz() } label: {
                            Text("マップに戻る").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .tint(Theme.accent)
    }

    private var cunPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run = model.cunRun {
                HStack {
                    Label("\(run.title) · \(run.course.title)", systemImage: run.mode == .ruler ? "ruler" : "checklist").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.endCunTraining() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .tint(Theme.secondaryText).accessibilityLabel("トレーニングを終わる")
                }
                if let drill = run.drill, let step = run.step {
                    ProgressView(value: Double(run.index), total: Double(max(1, run.drills.count))).tint(Theme.accent)
                    HStack {
                        Text("\(run.index + 1) / \(run.drills.count)穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Text("\(run.isRepeat ? "もう一度 · " : "")手順 \(run.stepIndex + 1) / \(drill.steps.count) · \(cunStepTitle(step.kind))").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Text(stemText(step.stem, cues: cunCues(run))).font(.headline).fixedSize(horizontal: false, vertical: true)
                    // Above the choices: on a phone the panel is short, and 次へ must not fall below the fold.
                    if run.pick != nil { cunExplanation(drill, step: step, pick: run.pick) }
                    if step.kind == .place {
                        if run.pick == nil { cunPlacementControl(run) }
                    } else {
                        ForEach(Array(step.choices.enumerated()), id: \.offset) { index, choice in
                            Button { model.answerCun(index) } label: { quizChoice(index, choice, answerIndex: step.answerIndex, pick: run.pick) }
                                .buttonStyle(.plain)
                        }
                    }
                } else {
                    Text("\(run.cleanCount) / \(run.finished)穴を一度で全手順正解").font(.title2.weight(.bold)).foregroundStyle(Theme.accent)
                    if !run.missed.isEmpty {
                        Text("間違えた経穴：\(run.missed.map(\.name).joined(separator: "、"))").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    HStack(spacing: 10) {
                        if !run.missed.isEmpty {
                            Button { model.retryCunMissed() } label: {
                                Text("\(run.missed.count)穴をもう一度").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                        }
                        Button { model.endCunTraining() } label: {
                            Text("終わる").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .tint(Theme.accent)
    }

    private var layerPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run = model.layerRun {
                HStack {
                    Label("重なりスルー · \(run.course.title)", systemImage: "square.3.layers.3d.down.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.endLayerRun(); model.showWholeBody() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .tint(Theme.secondaryText).accessibilityLabel("重なりスルーを終わる")
                }
                if let drill = run.drill, let step = run.step {
                    ProgressView(value: Double(run.index), total: Double(max(1, run.drills.count))).tint(Theme.accent)
                    HStack {
                        Text("\(run.index + 1) / \(run.drills.count)穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Text("手順 \(run.stepIndex + 1) / \(drill.steps.count) · \(step.layer.kind.title)").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Text(stemText(step.stem)).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if let pick = run.pick {
                        Label(pick == step.answerIndex ? "正解" : "不正解", systemImage: pick == step.answerIndex ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(pick == step.answerIndex ? .green : .red)
                        ForEach(run.revealedSteps, id: \.layer.kind) { shown in
                            Text("\(shown.layer.kind.title): \(shown.layer.terms.map(\.term).joined(separator: "、"))").font(.caption)
                        }
                        Button { model.nextLayerStep() } label: { Text("次へ").frame(maxWidth: .infinity, minHeight: 40) }
                            .buttonStyle(.borderedProminent)
                    }
                    ForEach(Array(step.choices.enumerated()), id: \.offset) { index, choice in
                        Button { model.answerLayer(index) } label: { quizChoice(index, choice, answerIndex: step.answerIndex, pick: run.pick) }
                            .buttonStyle(.plain)
                    }
                } else {
                    Text("\(run.cleanCount) / \(run.finished)穴を全手順正解").font(.title2.weight(.bold)).foregroundStyle(Theme.accent)
                    HStack(spacing: 10) {
                        if !run.missed.isEmpty {
                            Button { model.retryLayerMissed() } label: {
                                Text("\(run.missed.count)穴をもう一度").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                        }
                        Button { model.endLayerRun(); model.showWholeBody() } label: {
                            Text("終わる").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .tint(Theme.accent)
    }

    private var anatomyPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run = model.anatomyRun {
                HStack {
                    Label("筋の地図 · \(run.course.title)", systemImage: "figure.strengthtraining.traditional").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.endAnatomyMap(); model.showWholeBody() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .tint(Theme.secondaryText).accessibilityLabel("筋の地図を終わる")
                }
                if let drill = run.drill, let step = run.step {
                    ProgressView(value: Double(run.index), total: Double(max(1, run.drills.count))).tint(Theme.accent)
                    Text("\(run.index + 1) / \(run.drills.count)問").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                    Text(stemText(step.stem, cues: [.init(text: drill.entry.title, color: QuizStemStyle.structure),
                                                    .init(text: "光っている筋", color: QuizStemStyle.structure)]))
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                    if run.pick != nil { anatomyExplanation(drill, step: step, pick: run.pick) }
                    ForEach(Array(step.choices.enumerated()), id: \.offset) { index, choice in
                        Button { model.answerAnatomy(index) } label: { quizChoice(index, choice, answerIndex: step.answerIndex, pick: run.pick) }
                            .buttonStyle(.plain)
                    }
                } else {
                    Text("\(run.cleanCount) / \(run.finished)問 全手順正解").font(.title2.weight(.bold)).foregroundStyle(Theme.accent)
                    HStack(spacing: 10) {
                        if !run.missed.isEmpty {
                            Button { model.retryAnatomyMissed() } label: {
                                Text("\(run.missed.count)問をもう一度").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                        }
                        Button { model.endAnatomyMap(); model.showWholeBody() } label: {
                            Text("終わる").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .tint(Theme.accent)
    }

    @ViewBuilder
    private func anatomyExplanation(_ drill: AnatomyDrill, step: AnatomyDrill.Step, pick: Int?) -> some View {
        Label(pick == step.answerIndex ? "正解" : "不正解", systemImage: pick == step.answerIndex ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(pick == step.answerIndex ? .green : .red)
        if step.kind == .point, let point = model.recallFocus?.point {
            Text("\(point.displayName)（\(meridianTitle(point.meridianID))）").font(.subheadline.weight(.semibold))
                .foregroundStyle(AtlasPalette.meridian(point.meridianID))
            if !point.locationDescription.isEmpty { Text(point.locationDescription).font(.caption) }
            Text("\(drill.entry.title)の経穴: \(model.anatomyAnswerLocations.map(\.point.displayName).joined(separator: "、"))")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
        Button { model.nextAnatomyStep() } label: { Text("次へ").frame(maxWidth: .infinity, minHeight: 40) }
            .buttonStyle(.borderedProminent)
    }

    /// A question with its point names and 3D cues coloured, so the eye knows where to look.
    private func stemText(_ stem: String, cues: [QuizStemStyle.Cue] = []) -> AttributedString {
        QuizStemStyle.attributed(stem, pointNames: model.quiz.points.map(\.name), cues: cues)
    }

    /// The scale's start and end are blue on the body, so they are blue in the question too.
    private func cunCues(_ run: HumanAtlasSession.CunRun) -> [QuizStemStyle.Cue] {
        guard let ruler = run.ruler else { return [] }
        return ([ruler.reference] + (ruler.endTitle.map { [$0] } ?? []) + ["物差し"]).map { .init(text: $0, color: CunMarkStyle.scale) }
    }

    private func cunStepTitle(_ kind: CunDrill.Step.Kind) -> String {
        switch kind {
        case .landmark: "基準"
        case .span: "骨度"
        case .distance: "寸"
        case .place: "位置"
        }
    }

    /// A choice in a quiz panel, marked once answered.
    private func quizChoice(_ index: Int, _ text: String, answerIndex: Int, pick: Int?) -> some View {
        let isAnswer = pick != nil && index == answerIndex
        let isWrongPick = pick == index && index != answerIndex
        return HStack {
            Text(text).font(.body.weight(.semibold)).foregroundStyle(.primary)
            Spacer()
            if isAnswer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            if isWrongPick { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("\(text)\(isAnswer ? "、正解" : isWrongPick ? "、選んだ答え、不正解" : "")")
    }

    /// Moves the pink mark along the scale, read off a ruler marked in 寸 from the reference.
    @ViewBuilder
    private func cunPlacementControl(_ run: HumanAtlasSession.CunRun) -> some View {
        if let range = model.cunPlacementRange, let shown = model.shownPlacementTenths {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("基準からの距離（寸）").font(.caption2).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text(CunText.format(tenths: shown)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(CunMarkStyle.placed)
                }
                CunRulerSlider(top: range.upperBound, value: Binding(get: { shown }, set: { model.cunPlacementTenths = $0 }))
                Text("目盛りは1寸ごと（短い線は5分）。つまみを動かして、体の上の「ここ？」を経穴の位置に合わせます。").font(.caption2).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    Button { nudgePlacement(-5) } label: { Image(systemName: "minus").frame(width: 36, height: 36) }
                        .buttonStyle(.bordered).accessibilityLabel("基準へ5分寄せる")
                    Button { nudgePlacement(5) } label: { Image(systemName: "plus").frame(width: 36, height: 36) }
                        .buttonStyle(.bordered).accessibilityLabel("基準から5分離す")
                    Button { model.answerCunPlacement() } label: { Text("ここに置く").frame(maxWidth: .infinity, minHeight: 36) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func nudgePlacement(_ delta: Int) {
        guard let range = model.cunPlacementRange, let shown = model.shownPlacementTenths else { return }
        model.cunPlacementTenths = min(max(shown + delta, range.lowerBound), range.upperBound)
    }

    @ViewBuilder
    private func cunExplanation(_ drill: CunDrill, step: CunDrill.Step, pick: Int?) -> some View {
        Label(pick == step.answerIndex ? "正解" : "不正解", systemImage: pick == step.answerIndex ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(pick == step.answerIndex ? .green : .red)
        if step.kind == .place, let placed = model.cunRun?.placedTenths {
            Text(CunTraining.miss(placed, drill: drill).map { "ずれ：\($0)" } ?? "ぴったり").font(.caption.weight(.semibold))
        }
        if step.kind == .place, let point = model.recallFocus?.point {
            Text("\(point.displayName)（\(meridianTitle(point.meridianID))）").font(.subheadline.weight(.semibold))
                .foregroundStyle(AtlasPalette.meridian(point.meridianID))
            if !point.locationDescription.isEmpty { Text(point.locationDescription).font(.caption) }
            if !point.locatingDescription.isEmpty { Text("取り方: \(point.locatingDescription)").font(.caption).foregroundStyle(Theme.secondaryText) }
        } else if !step.explanation.isEmpty {
            Text(step.explanation).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        if pick != step.answerIndex, model.cunRun?.isRepeat == false {
            Text("この経穴は少しあとでもう一度出ます。").font(.caption2).foregroundStyle(Theme.secondaryText)
        }
        Button { model.nextCunStep() } label: { Text("次へ").frame(maxWidth: .infinity, minHeight: 40) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private func mapExplanation(_ question: QuizQuestion, pick: Int?) -> some View {
        Label(pick == question.answerIndex ? "正解" : "不正解", systemImage: pick == question.answerIndex ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(pick == question.answerIndex ? .green : .red)
        if let focus = model.recallFocus {
            let roles = SpecialPointTable.roles(of: focus.point.code).map { entry in
                SpecialPointTable.element(role: entry.role, meridianID: focus.point.meridianID).map { "\(entry.role)（\($0)）" } ?? "\(entry.role)（\(entry.owner)）"
            }
            Text("\(focus.point.displayName)（\(meridianTitle(focus.point.meridianID))）").font(.subheadline.weight(.semibold))
                .foregroundStyle(AtlasPalette.meridian(focus.point.meridianID))
            Text(roles.joined(separator: "、")).font(.caption)
            if !focus.point.locationDescription.isEmpty { Text(focus.point.locationDescription).font(.caption).foregroundStyle(Theme.secondaryText) }
        }
        ForEach(model.recallLabelLocations.filter { $0.id != model.recallFocus?.id }) { other in
            Text("\(other.point.displayName): \(other.point.locationDescription)").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        Button { model.nextMapQuestion() } label: { Text("次へ").frame(maxWidth: .infinity, minHeight: 40) }
            .buttonStyle(.borderedProminent)
    }

    private var recallPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let run = model.recall {
                HStack {
                    Label(run.title, systemImage: "brain.head.profile").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.endRecall() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .tint(Theme.secondaryText).accessibilityLabel("覚えるモードを終わる")
                }
                ProgressView(value: Double(run.session.completedCount), total: Double(max(1, run.session.total))).tint(Theme.accent)
                Text("\(run.session.completedCount) / \(run.session.total)点").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                if let focus = model.recallFocus, let choices = run.choices {
                    Text(stemText("「？」の経穴はどれか。")).font(.headline)
                    let answer = focus.point.displayName
                    ForEach(choices, id: \.self) { name in
                        Button { model.pickChoice(name) } label: {
                            HStack {
                                Text(name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Spacer()
                                if run.picked != nil, name == answer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                if run.picked == name, name != answer { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                            }
                            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    if run.picked != nil {
                        let color = AtlasPalette.meridian(focus.point.meridianID)
                        Text("\(answer)（\(meridianTitle(focus.point.meridianID))）").font(.subheadline.weight(.semibold)).foregroundStyle(color)
                        if !focus.point.locationDescription.isEmpty { Text(focus.point.locationDescription).font(.caption).foregroundStyle(Theme.secondaryText) }
                        Button { model.nextChoice() } label: {
                            Text("次へ").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                } else if let focus = model.recallFocus {
                    Text(stemText(run.session.keepsOrder ? "次の経穴の名前は？" : "「？」の経穴の名前は？")).font(.headline)
                    if run.isRevealed {
                        let color = AtlasPalette.meridian(focus.point.meridianID)
                        Text(focus.point.displayName).font(.title.weight(.bold)).foregroundStyle(color)
                        Text([focus.point.reading, focus.point.code, focus.sideTitle].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                        Text(meridianTitle(focus.point.meridianID)).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                        HStack(spacing: 10) {
                            Button { model.answerRecall(remembered: false) } label: {
                                Text("もう一度").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                            Button { model.answerRecall(remembered: true) } label: {
                                Text("覚えた").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button { model.revealRecall() } label: {
                            Text("答えを見る").frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.borderedProminent)
                    }
                } else {
                    let total = run.session.total, remembered = run.session.remembered.count, missed = run.session.missed.count
                    Label(total == 0 ? "この範囲に出題できる経穴はありません" : run.choices != nil ? "\(remembered)点を答えました" : "\(remembered)点を覚えました", systemImage: "checkmark.seal.fill")
                        .font(.headline).foregroundStyle(Theme.accent)
                    if missed > 0 { Text(run.choices != nil ? "途中で間違えた点は\(missed)点でした。" : "途中で「もう一度」にした点は\(missed)点でした。").font(.subheadline).foregroundStyle(Theme.secondaryText) }
                    HStack(spacing: 10) {
                        if missed > 0 {
                            Button { model.retryMissedRecall() } label: {
                                Text("\(missed)点を復習").frame(maxWidth: .infinity, minHeight: 40)
                            }.buttonStyle(.bordered)
                        }
                        Button { model.endRecall() } label: {
                            Text("終わる").frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.borderedProminent)
                    }
                }
                if let error = model.progress.error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .tint(Theme.accent)
    }

    private var labelStatus: String {
        let state = model.labelState
        guard model.labelsVisible, model.layers.contains(.points) else { return "経穴名は非表示" }
        if state.isTooDense { return "部位か経絡を選ぶと名前を表示します" }
        if state.labels.isEmpty, state.hiddenCount == 0 { return "この向きに表示する経穴はありません" }
        return state.hiddenCount > 0 ? "\(state.labels.count)点を表示 · 拡大で他\(state.hiddenCount)点" : "\(state.labels.count)点を表示"
    }

    /// Doubles as the color key and the meridian filter for the current scope.
    private var meridianLegend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.legendMeridianIDs(order: meridianIDs), id: \.self) { id in
                    let selected = model.meridianID == id
                    let color = AtlasPalette.meridian(id)
                    Button { model.meridianID = selected ? nil : id } label: {
                        Text(AtlasPalette.meridianShortName(id)).font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .foregroundStyle(selected ? .white : color)
                            .background(selected ? color : .white.opacity(0.92), in: Capsule())
                            .overlay(Capsule().stroke(color.opacity(0.6), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(meridianTitle(id))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if purchases.hasAccess {
                Picker("パネル", selection: $sidebarTab) {
                    Text("探す").tag("探す"); Text("レイヤー").tag("レイヤー")
                }.pickerStyle(.segmented).padding(.horizontal, 12).padding(.top, 12)
            }
            if sidebarTab == "レイヤー" { layers } else { browser }
        }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private var layers: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("重ねて見る").font(.headline)
                Toggle("選択部位だけ表示", isOn: $model.localDisplay).tint(Theme.accent)
                Text("手足・部位・経穴を選ぶと、その周囲の皮膚と構造に絞ります。全身へ戻ると解除します。")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Toggle("省電力表示", isOn: $model.economicalRendering).tint(Theme.accent)
                Text("表示解像度を抑えます。")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Divider()
                ForEach(AtlasLayer.allCases) { layer in
                    Toggle(isOn: Binding(get: { model.layers.contains(layer) }, set: { enabled in
                        if enabled {
                            model.layers.insert(layer)
                            if ![AtlasLayer.skin, .points, .meridians, .custom].contains(layer) { model.skinOpacity = min(model.skinOpacity, 0.2) }
                        } else { model.layers.remove(layer) }
                    })) {
                        Label(layer.title, systemImage: layer.symbol)
                            .foregroundStyle(AtlasPalette.layer(layer)).font(.subheadline)
                    }.tint(Theme.accent).padding(.vertical, 5)
                    if layer == .skin, model.layers.contains(.skin) {
                        HStack {
                            Text("不透明度").font(.caption).foregroundStyle(Theme.secondaryText)
                            Slider(value: $model.skinOpacity, in: 0.05...0.95).tint(Theme.accent)
                            Text("\(Int(model.skinOpacity * 100))%").font(.caption.monospacedDigit()).frame(width: 34)
                        }
                    }
                    Divider()
                }
                Button("はじめの表示に戻す") { model.layers = HumanAtlasSession.defaultLayers; model.skinOpacity = HumanAtlasSession.defaultSkinOpacity }
                    .font(.subheadline).tint(Theme.accent).padding(.vertical, 8)
            }.padding(14)
        }
    }

    private var browser: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                TextField("名前・読み・コードで検索", text: $model.query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !model.query.isEmpty { Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("検索を消去") }
            }.font(.subheadline).padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12).padding(.top, 12)
            if purchases.hasAccess {
                Picker("検索対象", selection: $searchKind) {
                    Text("経穴").tag("経穴"); Text("解剖").tag("解剖"); Text("独自点").tag("独自点")
                }.pickerStyle(.segmented).padding(.horizontal, 12)
            }
            HStack {
                Text(searchKind == "経穴" ? "\(points.count) 経穴" : searchKind == "解剖" ? "\(structures.count) 構造" : "\(scan.treatmentPoints.count) ポイント")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Spacer()
                if searchKind == "経穴", purchases.hasAccess {
                    Menu {
                        Button("すべての経") { model.meridianID = nil }
                        ForEach(meridianIDs, id: \.self) { id in
                            Button(meridianTitle(id)) { model.meridianID = id }
                        }
                    } label: { Label(model.meridianID.map(meridianTitle) ?? "すべての経", systemImage: "line.3.horizontal.decrease") }
                        .font(.caption).tint(Theme.accent)
                }
            }.padding(.horizontal, 14)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if searchKind == "経穴" {
                        ForEach(points) { point in
                            Button { model.select(point: point); showControls = false } label: {
                                resultRow(title: point.displayName, subtitle: point.code,
                                    caption: point.meridianDisplayName, color: AtlasPalette.meridian(point.meridianID),
                                    selected: { if case .point(point.id, _) = model.selection { return true }; return false }())
                            }.buttonStyle(.plain)
                        }
                        if points.isEmpty { emptyResults }
                        if !purchases.hasAccess, let locked = lockedPointCount, locked > 0 {
                            Button { showPlans = true } label: {
                                Label("他\(locked)点は買い切りで解放", systemImage: "lock.fill")
                                    .font(.subheadline.weight(.medium)).padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                        }
                    } else if searchKind == "解剖" {
                        ForEach(structures) { structure in
                            Button { model.select(structure: structure); showControls = false } label: {
                                resultRow(title: structure.name, subtitle: structure.primary.structure.tissueJA,
                                    caption: "BodyParts3D",
                                    color: AtlasPalette.layer(.layer(for: structure.tissue)), selected: model.selection == .structure(structure.id))
                            }.buttonStyle(.plain)
                        }
                        if structures.isEmpty { emptyResults }
                    } else {
                        ForEach(scan.treatmentPoints.filter { model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query) }) { point in
                            Button { model.select(user: point); showControls = false } label: {
                                resultRow(title: point.name, subtitle: point.category,
                                    caption: model.userPosition(point) == nil ? "この人体では未配置" : "配置済み",
                                    color: Theme.accent, selected: model.selection == .custom(point.id))
                            }.buttonStyle(.plain)
                        }
                        if scan.treatmentPoints.isEmpty { Text("「配置」から人体にポイントを追加できます。").font(.subheadline).foregroundStyle(Theme.secondaryText).padding(20) }
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.bottom, 8)
    }

    private var emptyResults: some View { ContentUnavailableView.search(text: model.query).font(.subheadline) }
    private func resultRow(title: String, subtitle: String, caption: String, color: Color, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(color).frame(width: 7, height: 7).padding(.top, 7)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(Theme.secondaryText)
                Text(caption).font(.caption2).foregroundStyle(Theme.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.accent.opacity(0.08) : .clear)
            .contentShape(Rectangle())
    }

    private var learningRegionTitle: String? {
        model.learningRegion.map { resolved in
            [resolved.side.map { $0 == "left" ? "左" : "右" }, resolved.region.title].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Points in the current range that the free tier does not include.
    private var lockedPointCount: Int? {
        guard let region = model.learningRegion, let access = model.pointAccess else { return nil }
        return region.codes.subtracting(access).count
    }

    private var regionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Picker("左右", selection: Binding(get: { model.learningSide }, set: { side in
                    model.learningSide = side
                    if let current = model.learningRegion?.region, current.isLateral { model.focus(learningRegion: current, side: side) }
                })) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented).frame(width: 96)
                if purchases.hasAccess {
                    Button { model.focus(region: nil) } label: {
                        regionChipLabel("全身", selected: model.learningRegion == nil && model.regionID == nil && model.handFocusSide == nil && model.footFocusSide == nil)
                    }.buttonStyle(.plain)
                    ForEach(LearningRegion.Group.allCases, id: \.self) { group in regionMenu(group) }
                }
            }.padding(4)
        }
    }
    private func regionMenu(_ group: LearningRegion.Group) -> some View {
        let current = model.learningRegion?.region.group == group ? model.learningRegion?.region : nil
        return Menu {
            ForEach(LearningRegion.all.filter { $0.group == group }) { region in
                let resolved = model.learningRegion(region, side: model.learningSide)
                Button("\(region.title)（\(resolved?.codes.count ?? 0)穴）") { model.focus(learningRegion: region, side: model.learningSide) }
                    .disabled(resolved == nil)
            }
        } label: {
            regionChipLabel(current?.title ?? group.rawValue, selected: current != nil, showsMenu: true)
        }
    }
    private func regionChipLabel(_ title: String, selected: Bool, showsMenu: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title)
            if showsMenu { Image(systemName: "chevron.down").font(.caption2) }
        }
        .font(.caption.weight(.medium)).padding(.horizontal, 13).padding(.vertical, 10)
        .background(selected ? Theme.accent : Theme.panel, in: Capsule())
        .foregroundStyle(selected ? .white : Theme.accent)
    }

    private var detail: some View {
        VStack(spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("選択中", systemImage: "scope").font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button { model.selection = nil } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("選択を解除")
                }
                switch model.selection {
                case let .point(id, locationID):
                    if let point = scan.standardAcupointCatalog?.points.first(where: { $0.id == id }) {
                        Text("\(point.code)  \(point.displayName)").font(.title3.weight(.semibold))
                        Text([point.reading, point.meridianDisplayName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                        let locations = model.locations.filter { $0.point.id == id }
                        if !locations.isEmpty {
                            HStack {
                                ForEach(locations) { location in
                                    Button(location.sideTitle) { model.select(point: point, locationID: location.id) }
                                        .buttonStyle(.bordered).tint(location.id == locationID ? Theme.accent : .gray)
                                }
                            }
                        } else { Text(point.surfaceUnavailable ? "外皮膚の体表点はありません。" : "この皮膚へ投影できる位置がありません。")
                                .font(.caption).foregroundStyle(.orange) }
                    }
                case .structure:
                    if let structure = model.selectedStructure {
                        Text(structure.name).font(.title3.weight(.semibold))
                        Text(structure.primary.structure.nameEN).font(.caption).foregroundStyle(Theme.secondaryText)
                        Text("\(structure.primary.structure.tissueJA) · \(structure.primary.structure.laterality)").font(.subheadline)
                    }
                case let .custom(id):
                    if let point = scan.treatmentPoints.first(where: { $0.id == id }) {
                        Text(point.name).font(.title3.weight(.semibold))
                        Text(model.userPosition(point) == nil ? "この人体では未配置・結合不一致" : "独自ポイント")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                        if !point.notes.isEmpty { Text(point.notes).font(.subheadline) }
                        Button("ポイントを削除", role: .destructive) { Task { await scan.deleteAcupoint(point); model.selection = nil } }.font(.subheadline)
                    }
                case nil: EmptyView()
                }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            sectionShortcut.padding(.horizontal, 12).padding(.bottom, 12)
        }.background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var sectionShortcut: some View {
        switch model.selection {
        case let .point(id, locationID):
            if let point = scan.standardAcupointCatalog?.points.first(where: { $0.id == id }) {
                Button { scan.startLesson(point: point, locationID: locationID) } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "book.closed.fill").font(.title2).frame(width: 44, height: 44)
                            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("学ぶ").font(.title3.weight(.bold))
                            Text("位置・解剖・3D").font(.subheadline.weight(.medium))
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right").font(.headline.weight(.bold))
                    }
                    .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 72)
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(Theme.accent)
                    .accessibilityLabel("この経穴を学ぶ")
            }
        case .structure:
            if let structure = model.selectedStructure,
               let entry = scan.structureIndex.first(where: { $0.structureID == structure.id && $0.packID == structure.primary.packID }) {
                Button { Task { await scan.open(structure: entry) } } label: { Label("断面で見る", systemImage: "viewfinder") }
                    .font(.caption.weight(.medium)).buttonStyle(.bordered).tint(Theme.accent)
                    .accessibilityLabel("この構造を断面で見る")
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func roleChips(_ roles: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)], alignment: .leading, spacing: 7) {
            ForEach(roles, id: \.self) { role in
                Text(role).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 7)
                    .foregroundStyle(Theme.accent).background(Theme.accent.opacity(0.10), in: Capsule())
            }
        }
    }

    /// Only says something when there is something to say, such as a saved point.
    @ViewBuilder private var footer: some View {
        if let message = model.message {
            Text(message).font(.caption2).foregroundStyle(Theme.secondaryText).lineLimit(2)
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
    private var meridianIDs: [String] { scan.standardAcupointCatalog?.meridianIDs ?? [] }
    private func meridianTitle(_ id: String) -> String { scan.standardAcupointCatalog?.meridianTitle(id) ?? id }
}


/// A slider drawn as a ruler: long ticks and numbers every 寸, short ticks every 5分.
/// Built by hand so the ticks line up exactly with the thumb.
private struct CunRulerSlider: View {
    let top: Int
    @Binding var value: Int
    private let inset: CGFloat = 14
    private let lineY: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - inset * 2, 1)
            let x = { (tenths: Int) in inset + width * CGFloat(tenths) / CGFloat(max(top, 1)) }
            // Numbers every 寸 while they fit; every 2寸 on long scales.
            let labelEvery = width / CGFloat(max(top, 1)) * 10 < 18 ? 20 : 10
            ZStack {
                Canvas { context, _ in
                    var base = Path()
                    base.move(to: CGPoint(x: inset, y: lineY)); base.addLine(to: CGPoint(x: inset + width, y: lineY))
                    context.stroke(base, with: .color(.gray.opacity(0.5)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    for tenths in stride(from: 0, through: top, by: 5) {
                        let major = tenths % 10 == 0
                        var tick = Path()
                        tick.move(to: CGPoint(x: x(tenths), y: lineY + 3))
                        tick.addLine(to: CGPoint(x: x(tenths), y: lineY + (major ? 14 : 9)))
                        context.stroke(tick, with: .color(major ? .primary : .gray), lineWidth: major ? 1.5 : 1)
                        if major, tenths % labelEvery == 0 {
                            context.draw(Text("\(tenths / 10)").font(.caption2.weight(.semibold).monospacedDigit()),
                                         at: CGPoint(x: x(tenths), y: lineY + 24))
                        }
                    }
                }
                Circle().fill(CunMarkStyle.placed)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .frame(width: 26, height: 26)
                    .position(x: x(value), y: lineY)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let raw = Double((drag.location.x - inset) / width) * Double(top)
                value = min(max(Int((raw / 5).rounded()) * 5, 0), top)
            })
        }
        .frame(height: 50)
        .accessibilityElement()
        .accessibilityLabel("物差しの上の位置")
        .accessibilityValue("基準から\(CunText.format(tenths: value))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + 5, top)
            case .decrement: value = max(value - 5, 0)
            @unknown default: break
            }
        }
    }
}
