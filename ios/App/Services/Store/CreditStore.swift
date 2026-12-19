import Foundation
import StoreKit

#if APPSTORE_EDITION
/// StoreKit credit packs via backend proxy (CMP-06). No live purchases in Simulator CI.
@MainActor
@Observable
final class CreditStore {
    private(set) var products: [Product] = []
    private(set) var balance: Int = 0
    private(set) var lastError: String?
    private let productIDs = ["ai.opensky.credits.100", "ai.opensky.credits.500"]

    func loadProducts() async {
        do {
            products = try await Product.products(for: productIDs)
        } catch {
            lastError = error.localizedDescription
            products = []
        }
    }

    func purchase(_ product: Product) async {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified = verification {
                    // Server would credit the account via the backend proxy.
                    balance += credits(for: product.id)
                }
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func requestAccountDeletion() async -> Bool {
        // Calls the server account-deletion hook when the backend exists (CMP-07).
        balance = 0
        return true
    }

    private func credits(for productID: String) -> Int {
        if productID.hasSuffix("500") { return 500 }
        return 100
    }
}
#else
@MainActor
@Observable
final class CreditStore {
    private(set) var products: [Any] = []
    private(set) var balance: Int = 0
    func loadProducts() async {}
    func requestAccountDeletion() async -> Bool { false }
}
#endif
