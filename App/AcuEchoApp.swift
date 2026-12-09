import SwiftUI

@main
struct AcuEchoApp: App {
    @State private var session = ScanSession()
    @State private var purchases = PurchaseManager.shared

    init() { LoadMetrics.markProcessStart() }

    var body: some Scene {
        WindowGroup {
            RootView(session: session)
                .environment(purchases)
                .task { await session.launch() }
                .task { await purchases.loadProducts() }
        }
    }
}

/// Splash -> first-launch disclaimer -> Home -> Workspace.
struct RootView: View {
    let session: ScanSession
    @Environment(PurchaseManager.self) private var purchases
    @State private var atlas = HumanAtlasSession()
    @State private var showPlans = false
    @State private var homePath: [LearningHomeView.Route] = []
    @AppStorage("AcuEcho.hasAcceptedDisclaimer.v1") private var hasAcceptedDisclaimer = false

    /// The app's surfaces and text colors are designed for a light palette, so system controls and
    /// inherited colors stay readable when the device is in Dark Mode. Only the top of Home asks for
    /// dark, for light status bar text over its dark header; the view itself keeps a light environment.
    private var showsDarkHeader: Bool {
        session.screen == .home && homePath.isEmpty && hasAcceptedDisclaimer && purchases.hasResolvedEntitlements && !showPlans
    }

    var body: some View {
        ZStack {
            if session.screen != .splash && !hasAcceptedDisclaimer {
                DisclaimerConsentView {
                    hasAcceptedDisclaimer = true
                }
                .transition(.opacity)
            } else if session.screen != .splash && !purchases.hasResolvedEntitlements {
                ProgressView("購入状態を確認しています…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch session.screen {
                case .splash:
                    SplashView(progress: session.launchProgress, step: session.launchStep, error: session.launchError)
                        .transition(.opacity)
                case .home:
                    LearningHomeView(scan: session, atlas: atlas, path: $homePath)
                        .transition(.opacity)
                case .atlas:
                    lockedSurface(feature: "全身アトラス・検索・走査", isLocked: !purchases.hasAccess && !atlas.isInFreeRange) {
                        UnifiedHumanView(scan: session, model: atlas)
                    }
                    .transition(.opacity)
                case .workspace:
                    lockedSurface(feature: "全身の3D走査", isLocked: !purchases.hasAccess) {
                        WorkspaceView(session: session)
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                case .lesson:
                    lockedSurface(
                        feature: "この経穴レッスン",
                        isLocked: !purchases.hasAccess && !(session.learningPoint.map(AcuPointsLiteAccess.includes) ?? false)
                    ) {
                        AcupointLessonView(scan: session)
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .preferredColorScheme(showsDarkHeader ? .dark : .light)
        .sheet(isPresented: $showPlans) {
            NavigationStack { PremiumOfferView() }
        }
        .onChange(of: session.homeTopToken) { _, _ in homePath = [] }
        .onChange(of: purchases.hasAccess) { _, hasAccess in
            if hasAccess { showPlans = false }
        }
        .task(id: purchases.hasAccess) { atlas.pointAccess = purchases.hasAccess ? nil : AcuPointsLiteAccess.freePointCodes }
        // Data only, so region counts and lesson coordinates are ready; no 3D is drawn on Home.
        .task(id: session.screen == .splash) { if session.screen != .splash { await atlas.prepare(scan: session) } }
        .animation(.easeInOut(duration: 0.35), value: session.screen)
        .animation(.easeInOut(duration: 0.25), value: hasAcceptedDisclaimer)
    }

    private func lockedSurface<Content: View>(
        feature: String,
        isLocked: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .allowsHitTesting(!isLocked)
            .accessibilityHidden(isLocked)
            .overlay {
                if isLocked {
                    AcuPointsPurchaseLockOverlay(
                        feature: feature,
                        onPreview: { session.goHome() },
                        onPlans: { showPlans = true }
                    )
                }
            }
    }
}

private struct AcuPointsPurchaseLockOverlay: View {
    let feature: String
    let onPreview: () -> Void
    let onPlans: () -> Void

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 12) {
                Label("購入後に利用できます", systemImage: "lock.fill")
                    .font(.headline.weight(.semibold))
                Text(feature)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                Button("無料で試す：前腕21点", action: onPreview)
                    .buttonStyle(.bordered)
                Button("買い切りを見る", action: onPlans)
                    .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .frame(maxWidth: 440)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.12).ignoresSafeArea())
    }
}

/// Required first-launch acknowledgment. The consent flag is stored on device.
struct DisclaimerConsentView: View {
    let onAgree: () -> Void
    @State private var hasReadDisclaimer = false

    private let ink = Color(red: 0.10, green: 0.16, blue: 0.22)
    private let accent = Color(red: 0.08, green: 0.47, blue: 0.48)

    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.97, blue: 0.97).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 8) {
                        Image("CompanyLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 76, height: 76)
                            .accessibilityLabel("Acu-Tech LAB ロゴ")
                        Text("ご利用の前に")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(ink)
                        Text("Acu-Points · Acu-Tech LAB Co., Ltd.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)

                    Group {
                        Text("本アプリは、経穴の位置と周囲の解剖構造を学ぶための教材です。診断、治療方針の決定、施術や刺鍼の安全判断には使用できません。")
                        Text("経穴の位置と人体モデルは学習用の表示で、医学監修前です。関連解剖データには教科書を参考に生成・編集した項目を含み、画面に出典を表示しています。レッスンの断面はエコー風の教材表示で、実際の超音波画像ではありません。")
                    }
                    .font(.body)
                    .foregroundStyle(ink)
                    .lineSpacing(5)

                    datasetCard

                    Toggle(isOn: $hasReadDisclaimer) {
                        Text("免責事項とデータの状態を確認しました")
                            .font(.subheadline.weight(.semibold))
                    }
                    .tint(accent)
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))

                    Button(action: onAgree) {
                        Text("同意して始める")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(hasReadDisclaimer ? accent : Color.gray.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.white)
                    }
                    .disabled(!hasReadDisclaimer)
                    .accessibilityHint(hasReadDisclaimer ? "ホーム画面を開きます" : "先に免責事項とデータの状態を確認してください")

                    Text("同意状態はこの端末内に保存され、次回起動時からこの画面を省略します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var datasetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("人体モデルと経穴の位置は Acu361（Z-Anatomy・BodyParts3D がもと）を使っています。")
                .font(.subheadline)
            Text("出典とライセンスは、ホームのインフォからいつでも確認できます。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }
}
