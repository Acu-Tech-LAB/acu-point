import AcuPointKit
import SwiftUI

/// The home screen's colors: the deep teal of the app icon with gold on warm ivory. All text pairs reach 4.5:1.
private enum HomePalette {
    static let indigo = Color(red: 0x04 / 255, green: 0x34 / 255, blue: 0x2C / 255)
    static let indigoLight = Color(red: 0x08 / 255, green: 0x50 / 255, blue: 0x41 / 255)
    static let mint = Color(red: 0x9F / 255, green: 0xE1 / 255, blue: 0xCB / 255)
    static let gold = Color(red: 0xBA / 255, green: 0x75 / 255, blue: 0x17 / 255)
    static let goldLight = Color(red: 0xFA / 255, green: 0xC7 / 255, blue: 0x75 / 255)
    static let goldDark = Color(red: 0x85 / 255, green: 0x4F / 255, blue: 0x0B / 255)
    static let bronze = Color(red: 0x63 / 255, green: 0x38 / 255, blue: 0x06 / 255)
    static let ivory = Color(red: 0xFA / 255, green: 0xEE / 255, blue: 0xDA / 255)
    static let page = Color(red: 0xF7 / 255, green: 0xF3 / 255, blue: 0xE8 / 255)
    static let teal = Color(red: 0x0F / 255, green: 0x6E / 255, blue: 0x56 / 255)
    static let paleMint = Color(red: 0xE1 / 255, green: 0xF5 / 255, blue: 0xEE / 255)
}

private extension View {
    /// Liquid Glass where the system has it, and a material with the same tint before iOS 26.
    @ViewBuilder
    func homeGlass(tint: Color, in shape: some Shape, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
        } else {
            background(tint, in: shape).background(.ultraThinMaterial, in: shape)
        }
    }
}

/// The first screen. It draws no 3D: every entry either opens the atlas on one chosen scope or a list.
struct LearningHomeView: View {
    enum Route: Hashable { case regions, meridians, quiz, quizRun, quiz3D, specialMap, cunTraining, cunChoice, anatomyMap, layerRun }

    let scan: ScanSession
    @Bindable var atlas: HumanAtlasSession
    @Environment(PurchaseManager.self) private var purchases
    /// Owned by the root, so returning from the atlas lands on the list it was opened from.
    @Binding var path: [Route]
    @State private var query = ""
    @State private var opening = false
    @State private var showLibrary = false
    @State private var showAbout = false
    @State private var showPlans = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 16) {
                        if trimmedQuery.isEmpty {
                            if !purchases.hasAccess { freeCard }
                            entries
                        } else {
                            results
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background { pageBackdrop.ignoresSafeArea() }
            .toolbar(.hidden, for: .navigationBar)
            .overlay { if opening { ProgressView().controlSize(.large).tint(Theme.accent) } }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .regions: RegionPickerView(atlas: atlas, onPlans: { showPlans = true }, onOpen: open)
                case .meridians: MeridianPickerView(scan: scan, atlas: atlas, onOpen: open)
                case .quiz: QuizHomeView(atlas: atlas, path: $path)
                case .quizRun: QuizRunView(atlas: atlas, onShow: openPoint)
                case .quiz3D: Quiz3DRegionView(atlas: atlas, onPlans: { showPlans = true }, onOpen: open)
                case .specialMap: SpecialMapPickerView(atlas: atlas, onOpen: open)
                case .cunTraining: CunCoursePickerView(atlas: atlas, onPlans: { showPlans = true }, onOpen: open)
                case .cunChoice: CunCoursePickerView(atlas: atlas, mode: .choice, onPlans: { showPlans = true }, onOpen: open)
                case .anatomyMap: AnatomyCoursePickerView(atlas: atlas, onOpen: open)
                case .layerRun: LayerCoursePickerView(atlas: atlas, onOpen: open)
                }
            }
        }
        .tint(Theme.accent)
        // The root asks for a dark scheme here only so the status bar text is light over the header.
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $showLibrary) { AcupointLibraryView(session: scan).preferredColorScheme(.light) }
        .sheet(isPresented: $showAbout) { AboutView().preferredColorScheme(.light) }
        .sheet(isPresented: $showPlans) { NavigationStack { PremiumOfferView() }.preferredColorScheme(.light) }
        .onChange(of: scan.screen) { _, _ in showLibrary = false }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Waits for the data, applies the scope, then shows the atlas, so its first frame is already the right one.
    private func open(_ action: @escaping (HumanAtlasSession) -> Void) {
        guard !opening else { return }
        opening = true
        Task {
            await atlas.prepare(scan: scan)
            atlas.closeSpecialMap()
            atlas.endCunTraining()
            atlas.endAnatomyMap()
            atlas.endLayerRun()
            action(atlas)
            opening = false
            scan.showAtlas()
        }
    }

    // MARK: header & search

    /// Runs edge to edge, and far enough above the top that pulling the page down shows no gap.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            searchField
            if trimmedQuery.isEmpty, let resume { resumeCard(resume) }
        }
        .padding(16)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            ZStack {
                HomePalette.indigo.padding(.bottom, 60)
                heroMesh.padding(.top, 1000 - 90).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
            }
            .padding(.top, -1000)
        }
        .environment(\.colorScheme, .dark)
    }

    /// Glass only reads over something that varies: a gold and teal glow in the header, kept to the side away from the title.
    private var heroMesh: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.62, 0.45], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1]
        ], colors: [
            HomePalette.indigo, HomePalette.indigo, HomePalette.indigoLight,
            HomePalette.indigo, HomePalette.indigoLight, HomePalette.teal,
            HomePalette.indigoLight, HomePalette.teal, HomePalette.goldDark
        ])
    }

    /// Pale, so section titles on it keep their contrast, and fixed, so the glass cards move over it.
    private var pageBackdrop: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.5, 0.5], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1]
        ], colors: [
            HomePalette.page, HomePalette.page, HomePalette.ivory,
            HomePalette.paleMint, HomePalette.page, HomePalette.ivory,
            HomePalette.page, HomePalette.paleMint, HomePalette.page
        ])
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image("HeaderIcon").resizable().scaledToFit().frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Acu-Points").font(.title2.weight(.bold)).foregroundStyle(HomePalette.ivory)
                Text("経穴を、部位と経絡で覚える").font(.caption).foregroundStyle(HomePalette.mint)
            }
            Spacer()
            Button { showAbout = true } label: { Image(systemName: "info.circle").font(.title3).frame(width: 44, height: 44) }
                .tint(HomePalette.goldLight)
                .homeGlass(tint: HomePalette.indigo.opacity(0.35), in: Circle(), interactive: true)
                .accessibilityLabel("このアプリについて")
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(HomePalette.mint)
            TextField("", text: $query, prompt: Text("経穴を名前・読み・コードで探す").foregroundStyle(HomePalette.mint))
                .foregroundStyle(HomePalette.ivory)
                .tint(HomePalette.goldLight)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .tint(HomePalette.mint).accessibilityLabel("検索を消去")
            }
        }
        .padding(12)
        .homeGlass(tint: HomePalette.indigo.opacity(0.35), in: Capsule())
    }

    private var results: some View {
        let points = (scan.standardAcupointCatalog?.points ?? [])
            .filter { (atlas.pointAccess?.contains($0.code) ?? true) && $0.matches(query: trimmedQuery) }
            .sorted { $0.meridianID == $1.meridianID ? ($0.pointOrder ?? 999) < ($1.pointOrder ?? 999) : $0.meridianID < $1.meridianID }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(points.count)件").font(.caption).foregroundStyle(Theme.secondaryText)
            if points.isEmpty {
                ContentUnavailableView.search(text: trimmedQuery)
                if !purchases.hasAccess {
                    Button("全362点は買い切りで検索できます") { showPlans = true }.font(.subheadline)
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(points.prefix(50)) { point in
                    Button { openPoint(point) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(AtlasPalette.meridian(point.meridianID)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(point.displayName).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text("\(point.code) · \(point.meridianDisplayName)").font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        .padding(.vertical, 10).padding(.horizontal, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    /// The free tier has no whole-body atlas, so a point goes straight to its lesson there.
    private func openPoint(_ point: StandardAcupointCatalogFile.Point) {
        if purchases.hasAccess {
            open { $0.select(point: point) }
        } else {
            Task {
                await atlas.prepare(scan: scan)
                scan.startLesson(point: point)
            }
        }
    }

    // MARK: cards

    private var resume: (region: LearningRegion, side: String)? {
        guard let last = atlas.lastRegion, let region = LearningRegion.all.first(where: { $0.id == last.id }),
              atlas.canOpen(region) else { return nil }
        return (region, last.side)
    }

    private func resumeCard(_ resume: (region: LearningRegion, side: String)) -> some View {
        Button { open { $0.focus(learningRegion: resume.region, side: resume.side) } } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundStyle(HomePalette.goldLight)
                VStack(alignment: .leading, spacing: 3) {
                    Text("続きから").font(.caption.weight(.semibold)).foregroundStyle(HomePalette.goldLight)
                    Text(resume.region.isLateral ? "\(resume.side == "left" ? "左" : "右") \(resume.region.title)" : resume.region.title)
                        .font(.headline).foregroundStyle(HomePalette.ivory)
                    if let resolved = atlas.learningRegion(resume.region, side: resume.side) {
                        let total = atlas.pointAccess.map { resolved.codes.intersection($0).count } ?? resolved.codes.count
                        Text("\(atlas.rememberedCount(in: resolved)) / \(total)穴を覚えた").font(.caption.monospacedDigit()).foregroundStyle(HomePalette.mint)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(HomePalette.goldLight)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .homeGlass(tint: HomePalette.indigo.opacity(0.45), in: RoundedRectangle(cornerRadius: 18), interactive: true)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomePalette.goldLight.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var freeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("無料で試す", systemImage: "sparkles").font(.headline).foregroundStyle(Theme.accent)
            Text("前腕（手首〜肘）の21点を、3Dと断面で学べます。全身と他の部位は買い切りで解放されます。")
                .font(.subheadline).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 10) {
                Button {
                    guard let region = LearningRegion.all.first(where: { $0.id == AcuPointsLiteAccess.freeRegionID }) else { return }
                    open { $0.focus(learningRegion: region, side: $0.learningSide) }
                } label: {
                    Label("手首〜肘を開く", systemImage: "hand.raised").frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.borderedProminent)
                Button { showPlans = true } label: {
                    Label("買い切り", systemImage: "lock.open").frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Grouped by what the learner comes to do: look something up, practise on the body, or test themselves.
    private var entries: some View {
        VStack(alignment: .leading, spacing: 20) {
            section("見て学ぶ", detail: "経穴と解剖を3Dで調べる") {
                entry("部位から学ぶ", detail: "範囲を選んで3Dで見る", symbol: "figure.arms.open", locked: false) { path.append(.regions) }
                entry("経絡から学ぶ", detail: "14経脈の経穴をたどる", symbol: "point.topleft.down.to.point.bottomright.curvepath", locked: !purchases.hasAccess) { path.append(.meridians) }
                entry("経穴から学ぶ", detail: purchases.hasAccess ? "一覧からレッスンを開く" : "前腕21点のレッスンを開く", symbol: "mappin.and.ellipse", locked: false) { showLibrary = true }
            }
            section("3Dで練習する", detail: "体の上で答えて身につける") {
                entry("要穴マップ", detail: "原穴・郄穴・募穴などを全身で見比べる", symbol: "sparkles", locked: !purchases.hasAccess) { path.append(.specialMap) }
                entry("物差しトレーニング", detail: "基準線→骨度法→物差しの上に経穴を置く", symbol: "ruler", locked: false) { path.append(.cunTraining) }
                entry("取穴位置 4択クイズ", detail: "基準と何寸かを4択で答える", symbol: "checklist", locked: false) { path.append(.cunChoice) }
                entry("筋の地図", detail: "筋と経穴の関係を3Dで見る", symbol: "figure.stand", locked: !purchases.hasAccess) { path.append(.anatomyMap) }
                entry("重なりスルー", detail: "経穴に重なる組織を層ごとに見る", symbol: "square.3.layers.3d", locked: !purchases.hasAccess) { path.append(.layerRun) }
            }
            section("国試対策", detail: "試験の形式で力を試す") {
                entry("国試クイズ", detail: "部位・解剖・要穴・寸法を4択で解く", symbol: "checklist", locked: false) { path.append(.quiz) }
            }
        }
    }

    private func section(_ title: String, detail: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(HomePalette.bronze).accessibilityAddTraits(.isHeader)
                Text(detail).font(.caption).foregroundStyle(HomePalette.goldDark)
                Rectangle().fill(HomePalette.gold).frame(height: 1).padding(.top, 4).accessibilityHidden(true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12, content: content)
        }
    }

    private func entry(_ title: String, detail: String, symbol: String, locked: Bool, action: @escaping () -> Void) -> some View {
        Button { if locked { showPlans = true } else { action() } } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).foregroundStyle(HomePalette.goldLight)
                    .frame(width: 44, height: 44)
                    .background(HomePalette.indigo, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(HomePalette.indigo)
                    Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: locked ? "lock.fill" : "chevron.right").font(.caption).foregroundStyle(HomePalette.goldDark)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .homeGlass(tint: .white.opacity(0.6), in: RoundedRectangle(cornerRadius: 18), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint(locked ? "買い切りで解放されます" : "")
    }
}

/// Counts come from the projected points, so a range is shown only when it can actually be opened.
private struct RegionPickerView: View {
    @Bindable var atlas: HumanAtlasSession
    let onPlans: () -> Void
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text("左右は上肢と下肢で切り替わります。")
            }
            ForEach(LearningRegion.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(LearningRegion.all.filter { $0.group == group }) { region in row(region) }
                }
            }
            if atlas.pointAccess == nil {
                Section {
                    Button { onOpen { $0.selection = nil; $0.meridianID = nil; $0.showWholeBody() } } label: {
                        HStack {
                            Text("全身").foregroundStyle(.primary)
                            Spacer()
                            Text("\(atlas.locations.count)体表点").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
        }
        .navigationTitle("部位を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ region: LearningRegion) -> some View {
        let resolved = atlas.learningRegion(region, side: atlas.learningSide)
        let allowed = atlas.canOpen(region)
        let count = resolved.map { item in atlas.pointAccess.map { item.codes.intersection($0).count } ?? item.codes.count }
        return Button {
            if allowed { onOpen { $0.focus(learningRegion: region, side: $0.learningSide) } } else { onPlans() }
        } label: {
            HStack {
                Text(region.title).foregroundStyle(allowed ? Color.primary : Theme.secondaryText)
                Spacer()
                if !allowed {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.secondaryText)
                } else if let count {
                    Text("\(resolved.map(atlas.rememberedCount) ?? 0) / \(count)穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .disabled(allowed && resolved == nil)
    }
}

private struct MeridianPickerView: View {
    let scan: ScanSession
    let atlas: HumanAtlasSession
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        let catalog = scan.standardAcupointCatalog
        List {
            ForEach(catalog?.meridianIDs ?? [], id: \.self) { id in
                Button {
                    onOpen { model in
                        model.selection = nil; model.meridianID = id
                        // These two run along the back of the body.
                        model.showWholeBody(back: ["BL", "GV"].contains(id))
                    }
                } label: {
                    HStack(spacing: 12) {
                        Circle().fill(AtlasPalette.meridian(id)).frame(width: 10, height: 10)
                        Text(catalog?.meridianTitle(id) ?? id).foregroundStyle(.primary)
                        Spacer()
                        let codes = Set(catalog?.points.filter { $0.meridianID == id }.map(\.code) ?? [])
                        Text("\(codes.intersection(atlas.progress.rememberedCodes(side: nil)).count) / \(codes.count)穴")
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .navigationTitle("経絡を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
    }
}
