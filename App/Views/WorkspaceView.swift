import SwiftUI

enum Theme {
    static let background = Color(red: 0.95, green: 0.96, blue: 0.96)
    static let panel = Color.white
    static let accent = Color(red: 0.10, green: 0.33, blue: 0.33)
    static let accentLight = Color(red: 0.25, green: 0.85, blue: 0.80)
    static let secondaryText = Color(red: 0.38, green: 0.42, blue: 0.44)
}

struct WorkspaceView: View {
    @Bindable var session: ScanSession
    @State private var showInfo = false
    @State private var sectionFullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if case let .failed(message) = session.load {
                ContentUnavailableView("読み込めませんでした", systemImage: "exclamationmark.triangle", description: Text(message))
            } else if session.pack == nil {
                PackLoadingCard().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let landscape = proxy.size.width > proxy.size.height
                    let layout = landscape ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                    VStack(spacing: 10) {
                        layout {
                            BodyPanel(session: session)
                            SectionPanel(session: session, onFullScreen: { sectionFullScreen = true })
                        }
                        SelectionBar(session: session)
                    }
                    .padding(10)
                }
                .overlay {
                    if session.load == .loading {
                        ZStack { Color.black.opacity(0.25).ignoresSafeArea(); PackLoadingCard() }
                    }
                }
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $showInfo) { DataInfoView(session: session) }
        .fullScreenCover(isPresented: $sectionFullScreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                SectionPanel(session: session, onFullScreen: nil).padding()
                Button { sectionFullScreen = false } label: { Image(systemName: "xmark.circle.fill").font(.title) }
                    .padding().tint(.white)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { session.goBack() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                    Text("戻る")
                }
                .font(.subheadline.weight(.medium))
            }
                .tint(Theme.accent)
                .accessibilityLabel("戻る")
            HStack(spacing: 8) {
                Image("HeaderIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Acu-Points")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                }
            }
            Spacer()
            if !session.catalog.isEmpty {
                Menu {
                    ForEach(session.catalog) { entry in
                        Section(entry.title) {
                            ForEach(entry.presets) { preset in
                                Button(preset.title) { Task { await session.open(packID: entry.id, preset: preset) } }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(session.preset?.title ?? session.pack.map { "\($0.manifest.title)・自由走査" } ?? "部位を選択").font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityLabel("走査部位のプリセット")
            }
            Button { showInfo = true } label: { Image(systemName: "info.circle").font(.title3) }
                .tint(Theme.accent)
                .accessibilityLabel("データ情報")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.panel)
    }
}

// MARK: - 3D panel

struct BodyPanel: View {
    @Bindable var session: ScanSession

    var body: some View {
        ZStack {
            Body3DView(session: session, revision: session.revision, selection: session.selectedIndex,
                       skinVisible: session.skinVisible, resetToken: session.cameraResetToken, zoomLevel: session.zoomLevel,
                       overviewToken: session.overviewToken, acupointRevision: session.acupointRevision)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            VStack {
                HStack(spacing: 14) {
                    Picker("操作", selection: $session.interaction) {
                        ForEach(ScanSession.Interaction.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(width: 235)
                    Spacer()
                    Button { session.zoomLevel -= 1 } label: { Image(systemName: "minus") }
                    Button { session.zoomLevel += 1 } label: { Image(systemName: "plus") }
                    Button { session.skinVisible.toggle() } label: { Image(systemName: session.skinVisible ? "eye" : "eye.slash") }
                        .accessibilityLabel(session.skinVisible ? "皮膚を隠す" : "皮膚を表示")
                    Button { session.showWholeRegion() } label: { Image(systemName: "figure.arms.open") }
                        .accessibilityLabel("部位の全体を表示")
                    Button { session.resetCamera() } label: { Image(systemName: "scope") }
                        .accessibilityLabel("プローブへ視点を戻す")
                }
                .font(.body.weight(.medium)).tint(Theme.accent)
                .padding(10)
                .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
                if session.interaction == .acupoint {
                    HStack(spacing: 8) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(.red)
                        TextField("経穴名・ポイント名を入力", text: $session.acupointName)
                            .textFieldStyle(.roundedBorder)
                        Text("入力後、人体をタップ").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
                }
                HStack(alignment: .top) {
                    Spacer()
                    VStack(spacing: 10) {
                        RotationDial(degrees: session.state?.rotationDegrees ?? 0) { session.setRotation($0) }
                        TiltControl(degrees: session.state?.tiltDegrees ?? 0) { session.setTilt($0) }
                    }
                }
                .padding(.top, 6)
                Spacer()
                StepBar(session: session)
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.black.opacity(0.06)))
    }
}

struct StepBar: View {
    let session: ScanSession
    var body: some View {
        HStack(spacing: 0) {
            // trunk / head & neck packs speak in patient directions; limbs keep proximal/distal and medial/lateral
            let bilateral = session.pack?.isBilateral ?? false
            step(bilateral ? "頭側へ" : "近位へ", .proximal)
            step(bilateral ? "尾側へ" : "遠位へ", .distal)
            step(bilateral ? "左へ" : "内側へ", .medial)
            step(bilateral ? "右へ" : "外側へ", .lateral)
            Button { session.resetToPreset() } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                .accessibilityLabel("初期位置へ戻す")
        }
        .font(.subheadline.weight(.medium))
        .tint(Theme.accent)
        .padding(.horizontal, 6)
        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14))
    }

    private func step(_ title: String, _ direction: ScanSession.Direction) -> some View {
        Button { session.step(direction) } label: { Text(title).frame(maxWidth: .infinity, minHeight: 44) }
    }
}

struct RotationDial: View {
    let degrees: Double
    let onChange: (Double) -> Void

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.88))
            Circle().stroke(Theme.accent.opacity(0.25), lineWidth: 2).padding(10)
            ForEach([0, 90, 180, 270], id: \.self) { mark in
                Text("\(mark)").font(.system(size: 8)).foregroundStyle(Theme.secondaryText)
                    .offset(y: -40).rotationEffect(.degrees(Double(mark)))
            }
            Circle().fill(Theme.accent).frame(width: 10, height: 10)
                .offset(y: -34).rotationEffect(.degrees(degrees))
            VStack(spacing: 0) {
                Text("\(Int(degrees.rounded()))°").font(.title3.weight(.semibold)).monospacedDigit()
                Text("回転").font(.caption2).foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(width: 100, height: 100)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let v = CGVector(dx: value.location.x - 50, dy: value.location.y - 50)
            guard hypot(v.dx, v.dy) > 12 else { return }
            var angle = atan2(v.dx, -v.dy) * 180 / .pi
            if angle < 0 { angle += 360 }
            onChange((angle / 5).rounded() * 5)
        })
        .accessibilityElement()
        .accessibilityLabel("回転 \(Int(degrees))度")
        .accessibilityAdjustableAction { direction in
            onChange(degrees + (direction == .increment ? 15 : -15))
        }
    }
}

struct TiltControl: View {
    let degrees: Double
    let onChange: (Double) -> Void
    @State private var local: Double = 0

    var body: some View {
        VStack(spacing: 4) {
            Text("傾き \(Int(local.rounded()))°").font(.caption.weight(.medium)).monospacedDigit()
            Slider(value: $local, in: -30...30, step: 1)
                .frame(width: 110)
                .tint(Theme.accent)
                .onChange(of: local) { _, v in onChange(v) }
        }
        .padding(8)
        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { local = degrees }
        .onChange(of: degrees) { _, v in if abs(v - local) > 0.5 { local = v } }
    }
}

// MARK: - selection bar

struct SelectionBar: View {
    @Bindable var session: ScanSession

    var body: some View {
        HStack(spacing: 12) {
            if session.interaction == .acupoint {
                let visible = session.treatmentPoints.filter { $0.customAttributes["packID"] == session.pack?.id }
                Image(systemName: "mappin.and.ellipse").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("この部位の配置ポイント · \(visible.count)").font(.headline)
                    Text(visible.prefix(3).map(\.name).joined(separator: "、").isEmpty ? "まだありません" : visible.prefix(3).map(\.name).joined(separator: "、"))
                        .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
                Spacer()
                Text("未校正").font(.caption.weight(.medium)).foregroundStyle(.orange)
            } else if let pack = session.pack, let index = session.selectedIndex {
                let s = pack.structures[index]
                let stat = session.frame?.stats.first { $0.index == index }
                Circle().fill(Theme.accentLight).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.displayName).font(.headline)
                    Text(details(s, stat)).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button { session.selectedIndex = nil } label: { Image(systemName: "xmark") }
                    .tint(Theme.accent).accessibilityLabel("選択を解除")
            } else if let notice = session.notice {
                Image(systemName: "info.circle").foregroundStyle(.orange)
                Text(notice).font(.subheadline)
                Spacer()
            } else {
                Text("断面をタップすると組織を選択できます。3Dをタップ／ドラッグするとプローブが体表に沿って動きます。")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
                Spacer()
            }
            if session.isComputing { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14).frame(minHeight: 52)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private func details(_ s: PackStructure, _ stat: SectionStructureStat?) -> String {
        var parts = [s.tissueJA]
        if s.laterality == "right" { parts.append("右") } else if s.laterality == "left" { parts.append("左") }
        if let stat { parts.append(String(format: "モデル内深さ %.1f–%.1f cm", stat.minDepthMM / 10, stat.maxDepthMM / 10)) }
        else { parts.append("この断面には無い") }
        if s.positionIsReference { parts.append("位置は参考") }
        if s.nameJA == nil { parts.append("日本語名未収録") }
        return parts.joined(separator: " · ")
    }
}

/// Shown while a regional pack (3D model + section data) is being read.
struct PackLoadingCard: View {
    var body: some View {
        VStack(spacing: 14) {
            Image("HeaderIcon").resizable().scaledToFit().frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text("部位データを読み込んでいます").font(.headline)
            Text("3Dモデルと断面計算用のデータを準備中…").font(.caption).foregroundStyle(Theme.secondaryText)
            ProgressView().tint(Theme.accent)
        }
        .padding(28)
        .background(Color(red: 0.06, green: 0.14, blue: 0.22), in: RoundedRectangle(cornerRadius: 20))
        .foregroundStyle(.white)
        .shadow(radius: 12)
    }
}
