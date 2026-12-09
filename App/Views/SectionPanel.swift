import SwiftUI

struct SectionPanel: View {
    @Bindable var session: ScanSession
    let onFullScreen: (() -> Void)?
    @State private var page = 0
    @State private var popoverIndex: Int?

    private let perPage = 12

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("モデル由来エコー", systemImage: "waveform.path")
                Spacer()
                Text("実画像ではありません")
            }.font(.caption2).foregroundStyle(Theme.secondaryText).padding(.horizontal, 12).padding(.top, 8)
            toolbar
            GeometryReader { proxy in
                content(in: proxy.size)
            }
            .background(Color.black)
            if session.mode == .labeled { pager }
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onChange(of: session.revision) { _, _ in popoverIndex = nil }
    }

    // MARK: toolbar

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 14) {
            Menu {
                Picker("表示", selection: $session.mode) {
                    ForEach(ScanSession.screenModes) { Text($0.rawValue).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(session.mode.rawValue).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.5)))
            }
            .tint(.primary)
            Picker("色", selection: $session.colorize) {
                Text("グレー").tag(false)
                Text("カラー").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 150)
            .accessibilityLabel("グレースケールとカラー分離の切り替え")
            Button { session.toggleFreeze() } label: {
                Label(session.frozen ? "Freeze中" : "Freeze", systemImage: session.frozen ? "snowflake.circle.fill" : "snowflake")
                    .font(.subheadline)
            }
            .tint(session.frozen ? .blue : Theme.accent)
            Spacer()
            if let onFullScreen {
                Button(action: onFullScreen) { Image(systemName: "viewfinder") }.tint(Theme.accent)
                    .accessibilityLabel("断面を全画面表示")
            }
            Menu {
                Picker("深さ", selection: Binding(get: { session.state?.depthMM ?? 40 }, set: { session.setDepth($0) })) {
                    ForEach(ScanSession.depthPresetsMM, id: \.self) { Text("深さ \(Int($0 / 10)) cm").tag($0) }
                }
                Section("ゲイン") {
                    Button("ゲイン +") { session.gain = min(2.0, session.gain + 0.15) }
                    Button("ゲイン −") { session.gain = max(0.4, session.gain - 0.15) }
                    Button("ゲインを戻す") { session.gain = 1.0 }
                }
                Picker("移動量", selection: $session.stepMM) {
                    ForEach([2.0, 5, 10, 20], id: \.self) { Text("移動量 \(Int($0)) mm").tag($0) }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
            .tint(Theme.accent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private var pager: some View {
        let total = max(1, Int(ceil(Double(labelStats.count) / Double(perPage))))
        return HStack(spacing: 24) {
            Button("前") { page = max(0, page - 1); popoverIndex = nil }.disabled(page == 0)
            Text("\(min(page + 1, total)) / \(total)").monospacedDigit()
            Button("次") { page = min(total - 1, page + 1); popoverIndex = nil }.disabled(page >= total - 1)
        }
        .font(.subheadline).tint(Theme.accent)
        .padding(.vertical, 8)
    }

    private var labelStats: [SectionStructureStat] { session.frame?.stats ?? [] }

    // MARK: content

    @ViewBuilder
    private func content(in size: CGSize) -> some View {
        if let image = session.image, let frame = session.frame, let pack = session.pack {
            let labeled = session.mode == .labeled
            let aspect = frame.widthMM / frame.depthMM
            // Labeled mode keeps up to ~170 pt on each side for number + name columns; the image shrinks
            // only as much as needed and never below ~55% of the panel height.
            let sideWanted: CGFloat = labeled ? min(170, size.width * 0.22) : 17
            let fitWithSides = (size.width - sideWanted * 2) / aspect
            let floorHeight = min(size.height - 8, size.height * 0.55)
            let h = min(max(min(size.height - 8, fitWithSides), floorHeight), (size.width - 8) / aspect)
            let w = h * aspect
            let origin = CGPoint(x: labeled ? (size.width - w) / 2 : (size.width - w) / 2 - 10, y: (size.height - h) / 2)
            let rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: w, height: h)
                    .offset(x: rect.minX, y: rect.minY)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { p in
                        let x = Int(p.x / w * Double(frame.columns)), y = Int(p.y / h * Double(frame.rows))
                        session.select(x: x, y: y)
                    }
                    .accessibilityLabel("断面画像")
                orientation(frame: frame, pack: pack, rect: rect)
                depthScale(frame: frame, rect: rect)
                Text("教材用・診断不可").font(.system(size: 10)).foregroundStyle(.white.opacity(0.75))
                    .offset(x: rect.maxX - 90, y: rect.maxY - 18)
                if session.frozen {
                    Label("FREEZE", systemImage: "snowflake").font(.caption.bold()).foregroundStyle(.cyan)
                        .offset(x: rect.minX + 8, y: rect.maxY - 22)
                }
                if session.mode == .labeled {
                    labels(frame: frame, pack: pack, rect: rect, panelWidth: size.width)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func orientation(frame: SectionFrame, pack: AnatomyPack, rect: CGRect) -> some View {
        let edges = ProbeKinematics.edgeLabels(pack: pack, axes: frame.axes, contactMM: frame.state.contactMM)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 4) {
                Circle().fill(Theme.accentLight).frame(width: 8, height: 8)
                Text(edges.left)
            }
            .offset(x: rect.minX + 6, y: rect.minY + 4)
            Text(edges.right).offset(x: rect.maxX - 34, y: rect.minY + 4)
        }
        .font(.caption.weight(.semibold)).foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("画像の左は\(edges.left)、右は\(edges.right)")
    }

    private func depthScale(frame: SectionFrame, rect: CGRect) -> some View {
        let cm = Int(frame.depthMM / 10)
        return ZStack(alignment: .topLeading) {
            ForEach(0...cm, id: \.self) { i in
                let y = rect.minY + rect.height * CGFloat(Double(i) * 10 / frame.depthMM)
                HStack(spacing: 2) {
                    Rectangle().fill(.white.opacity(0.8)).frame(width: 6, height: 1)
                    Text("\(i)").font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                }
                .offset(x: rect.maxX + 3, y: y - 6)
            }
        }
    }

    // MARK: labels

    private func labels(frame: SectionFrame, pack: AnatomyPack, rect: CGRect, panelWidth: CGFloat) -> some View {
        let all = labelStats
        let pageItems = Array(all.dropFirst(page * perPage).prefix(perPage))
        let numbered = pageItems.enumerated().map { (page * perPage + $0.offset + 1, $0.element) }
        let left = numbered.filter { Double($0.1.anchorX) < Double(frame.columns) / 2 }.sorted { $0.1.anchorY < $1.1.anchorY }
        let right = numbered.filter { Double($0.1.anchorX) >= Double(frame.columns) / 2 }.sorted { $0.1.anchorY < $1.1.anchorY }
        func anchor(_ s: SectionStructureStat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * (Double(s.anchorX) + 0.5) / Double(frame.columns),
                    y: rect.minY + rect.height * (Double(s.anchorY) + 0.5) / Double(frame.rows))
        }
        func slots(_ n: Int) -> [CGFloat] {
            guard n > 0 else { return [] }
            return (0..<n).map { rect.minY + 16 + (rect.height - 32) * CGFloat($0) / CGFloat(max(1, n - 1)) }
        }
        let leftSlots = slots(left.count), rightSlots = slots(right.count)
        // Badges hug the image (right side clears the cm scale); names fill the remaining black margin.
        let leftX = rect.minX - 18, rightX = rect.maxX + 40
        let leftNameWidth = leftX - 13 - 4 - 6, rightNameWidth = panelWidth - (rightX + 13 + 4) - 6
        let showNames = min(leftNameWidth, rightNameWidth) >= 56
        let nameSize: CGFloat = min(leftNameWidth, rightNameWidth) > 150 ? 12 : 10.5
        func nameText(_ index: Int, alignment: Alignment, width: CGFloat) -> some View {
            let selected = popoverIndex == index || session.selectedIndex == index
            return Text(pack.structures[index].displayName)
                .font(.system(size: nameSize, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Theme.accentLight : .white.opacity(0.92))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                .frame(width: max(0, width), alignment: alignment)
                .contentShape(Rectangle())
                .onTapGesture { popoverIndex = index; session.selectedIndex = index }
        }
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for (i, item) in left.enumerated() {
                    var path = Path(); path.move(to: CGPoint(x: leftX + 12, y: leftSlots[i])); path.addLine(to: anchor(item.1))
                    context.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 1)
                    context.fill(Path(ellipseIn: CGRect(x: anchor(item.1).x - 2.5, y: anchor(item.1).y - 2.5, width: 5, height: 5)), with: .color(.white))
                }
                for (i, item) in right.enumerated() {
                    var path = Path(); path.move(to: CGPoint(x: rightX - 12, y: rightSlots[i])); path.addLine(to: anchor(item.1))
                    context.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 1)
                    context.fill(Path(ellipseIn: CGRect(x: anchor(item.1).x - 2.5, y: anchor(item.1).y - 2.5, width: 5, height: 5)), with: .color(.white))
                }
            }
            .allowsHitTesting(false)
            ForEach(Array(left.enumerated()), id: \.element.0) { i, item in
                numberBadge(item.0, item.1.index, pack: pack).position(x: leftX, y: leftSlots[i])
                if showNames {
                    nameText(item.1.index, alignment: .trailing, width: leftNameWidth)
                        .position(x: 6 + leftNameWidth / 2, y: leftSlots[i])
                }
            }
            ForEach(Array(right.enumerated()), id: \.element.0) { i, item in
                numberBadge(item.0, item.1.index, pack: pack).position(x: rightX, y: rightSlots[i])
                if showNames {
                    nameText(item.1.index, alignment: .leading, width: rightNameWidth)
                        .position(x: rightX + 17 + rightNameWidth / 2, y: rightSlots[i])
                }
            }
            if let p = popoverIndex, let item = numbered.first(where: { $0.1.index == p }) {
                HStack(spacing: 8) {
                    Text("\(item.0)").font(.caption.bold()).frame(width: 22, height: 22).overlay(Circle().stroke())
                    Text(pack.structures[p].displayName).font(.subheadline.weight(.medium))
                    Button { popoverIndex = nil } label: { Image(systemName: "xmark") }.tint(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 4)
                .position(x: rect.midX, y: rect.maxY - 30)
            }
        }
    }

    private func numberBadge(_ number: Int, _ index: Int, pack: AnatomyPack) -> some View {
        let selected = popoverIndex == index || session.selectedIndex == index
        return Button {
            popoverIndex = popoverIndex == index ? nil : index
            session.selectedIndex = index
        } label: {
            Text("\(number)").font(.system(size: 13, weight: .bold)).monospacedDigit()
                .frame(width: 26, height: 26)
                .foregroundStyle(selected ? .black : .white)
                .background(Circle().fill(selected ? Theme.accentLight : .black))
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(number)番 \(pack.structures[index].displayName)")
    }
}

struct DataInfoView: View {
    let session: ScanSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("制作") {
                    HStack(spacing: 12) {
                        Image("CompanyLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Acu-Tech LAB Co., Ltd.")
                                .font(.headline)
                            Text("このアプリを制作しました")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("表示について") {
                    Text("エコー表示はモデル断面から計算した教材用の描画です。実際の超音波画像ではありません。")
                    Text("出典とライセンスはホームのインフォで確認できます。").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("データ情報")
            .toolbar { Button("閉じる") { dismiss() } }
        }
    }
}
