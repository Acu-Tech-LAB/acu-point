import StoreKit
import SwiftUI

struct PremiumOfferView: View {
    @Environment(PurchaseManager.self) private var purchases
    @Environment(\.dismiss) private var dismiss

    private var priceDescription: String {
        purchases.product(for: PurchaseManager.lifetimeProductID)?.displayPrice ?? "3,000円"
    }

    var body: some View {
        List {
            Section {
                Label("Liteは無料です。前腕の経穴教材を利用できます。有料教材は\(priceDescription)の買い切りで解放され、定期課金はありません。", systemImage: "sparkles")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if purchases.hasAccess {
                Section { Label("すべての機能を利用できます", systemImage: "checkmark.seal.fill").foregroundStyle(.green) }
            } else {
                Section("買い切り") {
                    offer(id: PurchaseManager.lifetimeProductID, title: "買い切り", detail: "一度の購入でAcu-Pointの有料教材を解放")
                }
            }
            Section {
                Button("購入を復元") { Task { await purchases.restorePurchases() } }.disabled(purchases.isLoading)
                Link("利用規約（Apple標準EULA）", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
            }
            if let message = purchases.message { Section { Text(message).font(.footnote).foregroundStyle(.secondary) } }
        }
        .navigationTitle("買い切り")
        .navigationBarTitleDisplayMode(.inline)
        .task { await purchases.loadProducts() }
        .onChange(of: purchases.hasAccess) { _, hasAccess in
            if hasAccess { dismiss() }
        }
    }

    @ViewBuilder
    private func offer(id: String, title: String, detail: String) -> some View {
        if let product = purchases.product(for: id) {
            Button { Task { await purchases.purchase(product) } } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline)
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(product.displayPrice).font(.headline).foregroundStyle(.tint)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(purchases.isLoading)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if purchases.isLoading { ProgressView() }
                else { Text("読み込み中").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}
