import Foundation
import Observation
import StoreKit

@MainActor
@Observable
final class PurchaseManager {
    static let shared = PurchaseManager()

    static let lifetimeProductID = "miyamotonao.acupoints.single.lifetime"
    static let productIDs = [lifetimeProductID]

    private(set) var products: [Product] = []
    private(set) var hasAccess = false
    private(set) var hasResolvedEntitlements = false
    private(set) var isLoading = false
    var message: String?

    private var updatesTask: Task<Void, Never>?

    #if DEBUG
    private let simulatePaidAccess = ProcessInfo.processInfo.arguments.contains("--simulate-paid")
    #else
    private let simulatePaidAccess = false
    #endif

    private init() {
        hasAccess = simulatePaidAccess
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result { await transaction.finish() }
                await self.refreshEntitlements()
            }
        }
    }

    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }

        // Existing lifetime access must be checked even if product metadata cannot be
        // fetched from the App Store. A catalog/network failure must not lock out buyers.
        await refreshEntitlements()

        do {
            products = try await Product.products(for: Self.productIDs)
                .sorted { Self.productIDs.firstIndex(of: $0.id) ?? .max < Self.productIDs.firstIndex(of: $1.id) ?? .max }
        } catch {
            message = "購入情報を読み込めませんでした。通信状況をご確認のうえ、再試行してください。"
        }
    }

    func product(for id: String) -> Product? { products.first { $0.id == id } }

    func purchase(_ product: Product) async {
        message = nil
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else {
                    message = "購入を確認できませんでした。時間をおいて「購入を復元」をお試しください。"
                    return
                }
                await transaction.finish()
                await refreshEntitlements()
            case .pending:
                message = "購入の承認待ちです。承認後に利用できるようになります。"
            case .userCancelled:
                break
            @unknown default:
                message = "購入を完了できませんでした。もう一度お試しください。"
            }
        } catch {
            message = "購入を完了できませんでした。通信状況をご確認のうえ、再試行してください。"
        }
    }

    func restorePurchases() async {
        message = nil
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if !hasAccess { message = "復元できる購入が見つかりませんでした。" }
        } catch {
            message = "購入を復元できませんでした。時間をおいて再試行してください。"
        }
    }

    func refreshEntitlements() async {
        var entitled = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.productID == Self.lifetimeProductID,
                  transaction.revocationDate == nil else { continue }
            if let expirationDate = transaction.expirationDate, expirationDate <= Date() { continue }
            entitled = true
            break
        }
        hasAccess = entitled || simulatePaidAccess
        hasResolvedEntitlements = true
    }
}
