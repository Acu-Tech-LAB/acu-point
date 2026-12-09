import SwiftUI
import UIKit

/// Learning regions shown on Home. Packs are loading units behind them (D-7).
struct BodyRegion: Identifiable, Hashable {
    let id: String
    let title: String
    let packIDs: [String]
    let scope: String

    /// Pastel fill (map and buttons) and a deeper shade of the same hue (text, selection outline).
    var pastel: Color { Self.palette[id]?.0 ?? .gray }
    var deep: Color { Self.palette[id]?.1 ?? .gray }
    private static let palette: [String: (Color, Color)] = [
        "head_neck": (Color(red: 1.00, green: 0.84, blue: 0.62), Color(red: 0.72, green: 0.45, blue: 0.10)),      // apricot
        "thorax_back": (Color(red: 0.66, green: 0.82, blue: 1.00), Color(red: 0.18, green: 0.42, blue: 0.78)),    // sky
        "abdomen_pelvis": (Color(red: 0.80, green: 0.72, blue: 1.00), Color(red: 0.44, green: 0.30, blue: 0.80)), // lavender
        "upper_right": (Color(red: 0.62, green: 0.90, blue: 0.78), Color(red: 0.10, green: 0.52, blue: 0.38)),    // mint
        "upper_left": (Color(red: 0.78, green: 0.92, blue: 0.62), Color(red: 0.32, green: 0.55, blue: 0.10)),     // lime
        "lower_right": (Color(red: 1.00, green: 0.72, blue: 0.78), Color(red: 0.78, green: 0.25, blue: 0.38)),    // rose
        "lower_left": (Color(red: 0.98, green: 0.76, blue: 0.94), Color(red: 0.66, green: 0.24, blue: 0.62)),     // pink lilac
    ]

    static let all: [BodyRegion] = [
        .init(id: "head_neck", title: "頭頸部", packIDs: ["head_neck"], scope: "頭蓋〜第3肋骨・鎖骨・頸椎"),
        .init(id: "thorax_back", title: "胸部・背部", packIDs: ["thorax_back"], scope: "胸郭・胸椎・背部〜横隔膜"),
        .init(id: "abdomen_pelvis", title: "腹部・骨盤", packIDs: ["abdomen_pelvis"], scope: "剣状突起〜骨盤底・腰椎・仙骨"),
        .init(id: "upper_right", title: "右上肢", packIDs: ["right_upper_limb"], scope: "肩〜手指"),
        .init(id: "upper_left", title: "左上肢", packIDs: ["left_upper_limb"], scope: "肩〜手指"),
        .init(id: "lower_right", title: "右下肢", packIDs: ["right_lower_leg"], scope: "骨盤〜趾骨（現在は下腿〜足）"),
        .init(id: "lower_left", title: "左下肢", packIDs: ["left_lower_leg"], scope: "骨盤〜趾骨（現在は下腿〜足）"),
    ]
}

private enum Purpose: String, CaseIterable, Identifiable {
    case nerve = "神経", vessel = "血管", muscle = "筋", bone = "骨・関節", organ = "臓器"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .nerve: return "bolt.horizontal"
        case .vessel: return "drop"
        case .muscle: return "figure.strengthtraining.traditional"
        case .bone: return "circle.grid.cross"
        case .organ: return "lungs"
        }
    }
    func matches(_ tissueJA: String) -> Bool {
        switch self {
        case .nerve: return tissueJA == "神経"
        case .vessel: return tissueJA == "動脈" || tissueJA == "静脈"
        case .muscle: return tissueJA == "筋" || tissueJA == "腱・靭帯"
        case .bone: return tissueJA == "骨" || tissueJA == "軟骨"
        case .organ: return tissueJA == "臓器" || tissueJA == "含気（肺・気道）" || tissueJA == "液体"
        }
    }
}

struct HomeView: View {
    let session: ScanSession
    @Environment(PurchaseManager.self) private var purchases
    @State private var selectedRegion: BodyRegion? = BodyRegion.all.first { $0.id == "upper_right" }
    @State private var query = ""
    @State private var purpose: Purpose?
    @State private var showAbout = false
    @State private var showAcupoints = false
    @State private var showPlans = false

    private func entries(for region: BodyRegion) -> [ScanSession.PackEntry] {
        // In the region's own order (proximal to distal: upper limb before hand).
        region.packIDs.compactMap { id in session.catalog.first { $0.id == id } }
    }

    private func isAvailable(_ region: BodyRegion) -> Bool { !entries(for: region).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in
                let landscape = proxy.size.width > 700 // iPad portrait and landscape both fit side-by-side
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        searchField
                        if !query.trimmingCharacters(in: .whitespaces).isEmpty || purpose != nil {
                            results
                        } else {
                            let layout = landscape ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
                            layout {
                                bodyMapCard
                                    .frame(maxWidth: landscape ? proxy.size.width * 0.42 : .infinity)
                                VStack(spacing: 16) {
                                    if let visit = session.lastVisit { resumeCard(visit) }
                                    regionCard
                                    purposeCard
                                }
                            }
                        }
                        footer
                    }
                    .padding(16)
                }
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $showAbout) { AboutView() }
        .sheet(isPresented: $showAcupoints) { AcupointLibraryView(session: session) }
        .sheet(isPresented: $showPlans) { NavigationStack { PremiumOfferView() } }
        .onChange(of: purchases.hasAccess) { _, hasAccess in
            if hasAccess { showPlans = false }
        }
    }

    // MARK: header & search

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Acu-Points").font(.title2.weight(.semibold))
            Text("経穴から学ぶ3D解剖").font(.subheadline).foregroundStyle(Theme.secondaryText)
            Spacer()
            if !purchases.hasAccess {
                Button { showPlans = true } label: { Label("買い切り", systemImage: "lock.open") }
                    .font(.subheadline.weight(.medium)).tint(Theme.accent)
            }
            Button { showAcupoints = true } label: { Label("経穴・ポイント", systemImage: "mappin.and.ellipse") }
                .font(.subheadline.weight(.medium)).tint(Theme.accent)
                .accessibilityLabel("経穴・ポイントを開く")
            Button { showAbout = true } label: { Image(systemName: "info.circle").font(.title3) }
                .tint(Theme.accent)
                .accessibilityLabel("このアプリについて")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.panel)
        .sheet(isPresented: $showPlans) { NavigationStack { PremiumOfferView() } }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
            TextField("構造名で探す（例：前脛骨筋、上腕動脈、脛骨）", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty || purpose != nil {
                Button { query = ""; purpose = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .tint(Theme.secondaryText)
                    .accessibilityLabel("検索を消去")
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var results: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let matches = session.structureIndex.filter { e in
            (q.isEmpty || e.name.localizedCaseInsensitiveContains(q)) && (purpose?.matches(e.tissueJA) ?? true)
        }
        let shown = Array(matches.sorted { $0.name < $1.name }.prefix(300))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(purpose.map { "\($0.rawValue)の一覧" } ?? "検索結果").font(.headline)
                Text("\(matches.count)件").font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            if shown.isEmpty {
                Text("見つかりませんでした。別の名前でお試しください。").foregroundStyle(Theme.secondaryText).padding(.vertical, 24)
            }
            LazyVStack(spacing: 0) {
                ForEach(shown) { e in
                    Button { Task { await session.open(structure: e) } } label: {
                        HStack(spacing: 12) {
                            TissueDot(tissueJA: e.tissueJA)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).foregroundStyle(.primary)
                                Text("\(e.tissueJA) · \(e.packTitle)").font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Text("ここに当てる").font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        .padding(.vertical, 10).padding(.horizontal, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 40)
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    // MARK: cards

    private var bodyMapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("部位から探す").font(.headline)
            Text("図は正面から見た向きです（図の左側が体の右側）。").font(.caption).foregroundStyle(Theme.secondaryText)
            BodyMap(regions: BodyRegion.all, selected: selectedRegion?.id, available: { isAvailable($0) }) { selectedRegion = $0 }
                .frame(maxWidth: .infinity)
                .frame(height: 640)
            Text("色は右のボタンと対応しています。くすんだ色の部位は準備中です。").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 14); Text(text).foregroundStyle(Theme.secondaryText) }
    }

    private func resumeCard(_ visit: ScanSession.LastVisit) -> some View {
        Button { Task { await session.resumeLastVisit() } } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("続きから").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                    Text(visit.title).font(.headline).foregroundStyle(.primary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
            }
            .padding(16)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    /// Direct region buttons (easier than tapping the thin limbs on the body map).
    private var regionPicker: some View {
        let groups: [(String, [String])] = [("上肢", ["upper_right", "upper_left"]), ("下肢", ["lower_right", "lower_left"]),
                                             ("体幹・頭頸部", ["head_neck", "thorax_back", "abdomen_pelvis"])]
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(groups, id: \.0) { group in
                HStack(spacing: 8) {
                    Text(group.0).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText).frame(width: 84, alignment: .leading)
                    ForEach(group.1, id: \.self) { id in
                        let region = BodyRegion.all.first { $0.id == id }!
                        let isSelected = selectedRegion?.id == id
                        let isOn = isAvailable(region)
                        Button { selectedRegion = region } label: {
                            HStack(spacing: 4) {
                                Text(region.title)
                                if !isOn { Text("準備中").font(.caption2).foregroundStyle(isSelected ? .white.opacity(0.8) : region.deep.opacity(0.7)) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(isSelected ? .white : region.deep.opacity(isOn ? 1 : 0.6))
                            .background(isSelected ? region.deep : region.pastel.opacity(isOn ? 0.55 : 0.25),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(region.deep.opacity(isSelected ? 0 : 0.35), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var regionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            regionPicker
            Divider().padding(.vertical, 4)
            if let region = selectedRegion {
                HStack(alignment: .firstTextBaseline) {
                    Circle().fill(region.pastel).overlay(Circle().stroke(region.deep, lineWidth: 1.5)).frame(width: 14, height: 14)
                    Text(region.title).font(.title3.weight(.semibold)).foregroundStyle(region.deep)
                    Text(region.scope).font(.caption).foregroundStyle(Theme.secondaryText)
                    Spacer()
                }
                let packs = entries(for: region)
                if packs.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "hammer").foregroundStyle(.orange)
                        Text("この部位のデータは構築中です。完成すると、ここから走査を始められます。")
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.vertical, 8)
                } else {
                    Button { if let first = packs.first { Task { await session.openOverview(packID: first.id) } } } label: {
                        Label("\(region.title)の全体を見る", systemImage: "figure.arms.open")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(region.deep)
                    Text("\(packs.reduce(0) { $0 + $1.presets.count })件の走査位置").font(.caption).foregroundStyle(Theme.secondaryText)
                    ForEach(packs) { pack in
                        if packs.count > 1 {
                            Text(pack.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText).padding(.top, 4)
                        }
                        ForEach(pack.presets) { preset in
                            Button { Task { await session.open(packID: pack.id, preset: preset) } } label: {
                                HStack {
                                    Text(preset.title).foregroundStyle(.primary)
                                    Spacer()
                                    Text(preset.orientation == "long" ? "長軸" : "短軸")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(region.pastel.opacity(0.55), in: Capsule())
                                        .foregroundStyle(region.deep)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            } else {
                Text("全身図から部位を選んでください。").foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private var purposeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("目的から探す").font(.headline)
            Text("全部位から、組織の種類で構造を一覧します。選ぶとその構造の上の体表にプローブを当てます。")
                .font(.caption).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 10) {
                ForEach(Purpose.allCases) { p in
                    Button { purpose = p } label: {
                        Label(p.rawValue, systemImage: p.symbol)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
            }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private var footer: some View {
        Text("教材用・診断不可 · 画像は3D人体モデルの断面から作成したエコー風の表示で、実際の超音波画像ではありません。")
            .font(.caption2).foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 8)
    }
}

struct TissueDot: View {
    let tissueJA: String
    var body: some View {
        let color: Color = {
            switch tissueJA {
            case "神経": return Color(red: 0.98, green: 0.85, blue: 0.15)
            case "動脈": return Color(red: 0.92, green: 0.16, blue: 0.18)
            case "静脈": return Color(red: 0.20, green: 0.36, blue: 0.92)
            case "筋", "腱・靭帯": return Color(red: 1.0, green: 0.55, blue: 0.15)
            case "骨", "軟骨": return Color(white: 0.85)
            case "臓器": return Color(red: 0.84, green: 0.63, blue: 0.51)
            case "含気（肺・気道）": return Color(red: 0.69, green: 0.82, blue: 0.93)
            case "液体": return Color(red: 0.59, green: 0.84, blue: 0.91)
            default: return Color.gray
            }
        }()
        Circle().fill(color).overlay(Circle().stroke(.black.opacity(0.15))).frame(width: 14, height: 14)
    }
}

/// Front-view body map rendered offline from the BodyParts3D skin (Scripts/build_body_map.py).
/// Regions are masks derived from the nearest bone; taps are resolved with the label grid.
struct BodyMap: View {
    let regions: [BodyRegion]
    let selected: String?
    let available: (BodyRegion) -> Bool
    let onSelect: (BodyRegion) -> Void

    private static let assets = BodyMapAssets.load()

    var body: some View {
        if let a = Self.assets {
            GeometryReader { proxy in
                let scale = min(proxy.size.width / a.size.width, proxy.size.height / a.size.height)
                let size = CGSize(width: a.size.width * scale, height: a.size.height * scale)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: a.base).resizable().frame(width: size.width, height: size.height)
                    ForEach(regions) { region in
                        if let mask = a.masks[region.id] {
                            let isSelected = selected == region.id
                            let isOn = available(region)
                            Image(uiImage: mask).renderingMode(.template).resizable()
                                .frame(width: size.width, height: size.height)
                                .foregroundStyle(region.pastel.opacity(isSelected ? 1.0 : 0.78))
                                .saturation(isOn ? 1 : 0.55)
                                .allowsHitTesting(false)
                        }
                    }
                    if let sel = selected, let region = regions.first(where: { $0.id == sel }), let mask = a.masks[sel] {
                        Image(uiImage: mask).renderingMode(.template).resizable()
                            .frame(width: size.width, height: size.height)
                            .foregroundStyle(region.deep.opacity(0.35))
                            .blendMode(.multiply)
                            .allowsHitTesting(false)
                    }
                    ForEach(regions) { region in
                        if let c = a.centroids[region.id] {
                            Text(region.title)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(selected == region.id ? region.deep : Color.white.opacity(0.88), in: Capsule())
                                .overlay(Capsule().stroke(region.deep.opacity(selected == region.id ? 0 : 0.5), lineWidth: 1))
                                .foregroundStyle(selected == region.id ? .white : region.deep)
                                .position(x: c.x * scale, y: c.y * scale)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .onTapGesture { p in
                    if let id = a.region(at: CGPoint(x: p.x / scale, y: p.y / scale)), let region = regions.first(where: { $0.id == id }) {
                        onSelect(region)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("全身図。部位をタップして選びます")
        } else {
            ContentUnavailableView("全身図を読み込めません", systemImage: "figure.stand")
        }
    }
}

struct BodyMapAssets {
    let base: UIImage
    let masks: [String: UIImage]
    let size: CGSize
    let gridStep: Int
    let gridWidth: Int
    let gridHeight: Int
    let regionIDs: [String]
    let grid: [Int]
    let centroids: [String: CGPoint]

    func region(at p: CGPoint) -> String? {
        let gx = Int(p.x) / gridStep, gy = Int(p.y) / gridStep
        // Accept taps a few cells off the silhouette edge.
        var best: (Int, Int)?
        for r in 0...3 {
            for dy in -r...r { for dx in -r...r {
                let x = gx + dx, y = gy + dy
                guard (0..<gridWidth).contains(x), (0..<gridHeight).contains(y) else { continue }
                let v = grid[y * gridWidth + x]
                if v >= 0, best == nil { best = (v, r) }
            } }
            if best != nil { break }
        }
        return best.map { regionIDs[$0.0] }
    }

    private static func url(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext) ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "BodyMap")
    }

    static func load() -> BodyMapAssets? {
        struct Meta: Decodable { let width: Int; let height: Int; let gridStep: Int; let gridWidth: Int; let gridHeight: Int; let regions: [String]; let grid: [Int] }
        guard let baseURL = url("body_front", "png"), let base = UIImage(contentsOfFile: baseURL.path),
              let metaURL = url("body_map", "json"), let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return nil }
        var masks: [String: UIImage] = [:]
        for id in meta.regions {
            if let u = url("region_\(id)", "png"), let img = UIImage(contentsOfFile: u.path) { masks[id] = img }
        }
        var sums: [Int: (Double, Double, Int)] = [:]
        for y in 0..<meta.gridHeight {
            for x in 0..<meta.gridWidth {
                let v = meta.grid[y * meta.gridWidth + x]
                guard v >= 0 else { continue }
                let s = sums[v] ?? (0, 0, 0)
                sums[v] = (s.0 + Double(x), s.1 + Double(y), s.2 + 1)
            }
        }
        var centroids: [String: CGPoint] = [:]
        for (k, s) in sums where s.2 > 0 {
            centroids[meta.regions[k]] = CGPoint(x: s.0 / Double(s.2) * Double(meta.gridStep), y: s.1 / Double(s.2) * Double(meta.gridStep))
        }
        return BodyMapAssets(base: base, masks: masks, size: CGSize(width: meta.width, height: meta.height), gridStep: meta.gridStep,
                             gridWidth: meta.gridWidth, gridHeight: meta.gridHeight, regionIDs: meta.regions, grid: meta.grid, centroids: centroids)
    }
}

/// Everything about sources, rights and the state of the data lives here, so the learning screens carry none of it.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image("CompanyLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Acu-Tech LAB Co., Ltd.").font(.headline)
                            Text("はじめてを、創る場所。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Text("経穴の位置を、骨・筋・血管との関係で学ぶ教材アプリです。")
                }
                Section("ご利用にあたって") {
                    Text("学習用の教材です。診断・治療・施術・刺鍼深度の判断には使えません。")
                    Text("経穴の位置と解剖は計算と自動抽出による教材データで、医学監修前です。実際の取穴の基準にはなりません。")
                    Text("レッスンに出る深さや距離はモデル上の値で、刺入の深さではありません。")
                    Text("レッスンの断面は3Dモデルから作ったエコー風の表示で、実際の超音波画像ではありません。")
                    Text("クイズは国家試験の公表問題の形式を参考に自動で作った問題で、過去問そのものではありません。合否を保証しません。")
                    Text("自己評価と正答率は学習の記録で、技能の認定ではありません。")
                }
                Section("出典") {
                    Text("人体モデル・経穴の位置・経絡線：Acu361 v1.0.1（Z-Anatomy・BodyParts3D がもと）")
                    Text("経穴の一覧と順序：JICio/tcm-3d")
                    Text("参考文献：『新版 経絡経穴概論 第2版 第13刷』医道の日本社")
                    NavigationLink("ライセンスとクレジット") { AboutLicenseView() }
                    NavigationLink("データの作り方") { AboutDataView() }
                }
            }
            .navigationTitle("このアプリについて")
            .toolbar { Button("閉じる") { dismiss() } }
        }
    }
}

private struct AboutLicenseView: View {
    private var jicNotices: String {
        ["JIC-LICENSE", "JIC-NOTICE"].compactMap { name in
            let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Resources/Acupoints")
                ?? Bundle.main.url(forResource: name, withExtension: "txt")
            return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }.joined(separator: "\n\n")
    }

    var body: some View {
        List {
            Section("出典と利用許諾") {
                AnatomyLicenseDisclosure(includeJIC: true)
                NavigationLink("JIC のライセンスと NOTICE 原文") {
                    ScrollView { Text(jicNotices).font(.caption.monospaced()).textSelection(.enabled).padding(20) }
                        .navigationTitle("ライセンス原文")
                }
            }
            Section("権利の確認状況") {
                Text("人体モデルは Acu361 v1.0.1 を CC BY-SA 4.0 の条件で使い、クレジットと変更内容を表示しています。条件に従い、変更した人体データとアプリのソースコードを同じライセンスで公開しています。")
                Text("Z-Anatomy のうち、非営利限定または利用条件が不明な腎臓・内耳・肺葉・脳のモデルは使っていません。")
                Text("経穴CSVは株式会社Acu-Tech LABが独自に制作し、同社が権利を保有しています。")
            }
        }
        .font(.subheadline)
        .navigationTitle("ライセンスとクレジット")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutDataView: View {
    var body: some View {
        List {
            Section("人体モデル") {
                Text("Acu361 v1.0.1 の人体を7部位に分けたパック（単位 mm）")
                Text("腎臓・内耳・肺葉・脳は、利用条件の都合でモデルから除いています。構造の日本語名の多くはAIによる訳で、未確認です。")
                Text("部位ごとに形状の候補がある構造は、\(WholeBodyAtlas.selectionPolicy)")
                Text("皮膚の内側でモデルに構造がない部分は「皮下・未分類の軟部組織」としてエコーに描きます。モデルにない組織や、重なりで隠れる構造があります。")
            }
            Section("経穴と経絡") {
                Text("3D上の経穴の位置と経絡線は Acu361 のもので、WHO標準の361穴について専門家の合意で決めた位置です。本アプリによる医学監修は受けていません。")
            }
            Section("教材") {
                Text("問題・解説を含む教材にはAIを用いて生成・編集した内容が含まれます。主にローカル実行のGemma 4 26Bを使用し、Perplexityは参考情報として一部で利用しました。教科書本文は直接転載せず、参考文献を表示しています。アプリの実行時に外部AIサービスへ接続しません。")
                Text("要穴の表と骨度は手で作成し、未審査です。")
                Text("「同じ高さ」や距離を問う問題の正解は、部位文の基準と寸で判定しています。人体モデルは学習用の観察表示です。")
            }
        }
        .font(.subheadline)
        .navigationTitle("データの作り方")
        .navigationBarTitleDisplayMode(.inline)
    }
}
