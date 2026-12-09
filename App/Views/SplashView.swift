import SwiftUI

/// Launch screen shown while the catalog and the first anatomy pack load.
struct SplashView: View {
    let progress: Double
    let step: String
    let error: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.14), Color(red: 0.06, green: 0.16, blue: 0.24)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                Image("HeaderIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 184, height: 184)
                    .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
                    .shadow(color: .black.opacity(0.24), radius: 22, y: 12)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Acu-Points")
                        .font(.system(size: 46, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("経穴と解剖の3D学習")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.7))
                }
                VStack(spacing: 10) {
                    ProgressTrack(value: progress)
                        .frame(width: 320, height: 6)
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                    } else {
                        Text(step)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: step)
                    }
                }
                .padding(.top, 8)
                Spacer()
                VStack(spacing: 4) {
                    Text("教材用・診断不可")
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                HStack(spacing: 8) {
                    Image("CompanyLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .padding(4)
                        .background(.white, in: Circle())
                    Text("Acu-Tech LAB Co., Ltd.")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.bottom, 24)
            }
            .padding()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Acu-Points を起動しています。\(step)")
    }
}

struct ProgressTrack: View {
    let value: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.85, blue: 0.8), .white], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, proxy.size.width * min(1, max(0, value))))
                    .animation(.easeOut(duration: 0.25), value: value)
            }
        }
        .accessibilityValue("\(Int(value * 100))パーセント")
    }
}
