import Foundation
import Observation
import StoreKit

nonisolated enum HubBallProductID: String, CaseIterable, Sendable {
    case monthly = "com.sfrancoe.HubBall.pro.monthly"
    case yearly = "com.sfrancoe.HubBall.pro.yearly"

    static var allIDs: [String] { allCases.map(\.rawValue) }
}

nonisolated enum HubBallTier: String, Codable, Sendable, Equatable {
    case free
    case pro
}

nonisolated enum HubBallSubscriptionPolicy {
    static let privacyURL = URL(string: "https://autumnlane.io/privacy/")!
    static let supportURL = URL(string: "https://autumnlane.io/support/")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let manageSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    static let freeMaxFavoriteTeams = 1

    static func tier(activeProductIDs: Set<String>) -> HubBallTier {
        activeProductIDs.contains(where: { HubBallProductID(rawValue: $0) != nil }) ? .pro : .free
    }

    static func savingsPercent(monthlyPrice: Decimal, yearlyPrice: Decimal) -> Int? {
        let annualAtMonthly = monthlyPrice * 12
        guard annualAtMonthly > 0, yearlyPrice < annualAtMonthly else { return nil }
        let ratio = NSDecimalNumber(decimal: (annualAtMonthly - yearlyPrice) / annualAtMonthly).doubleValue
        let pct = Int((ratio * 100).rounded())
        return pct > 0 ? pct : nil
    }
}

@MainActor @Observable final class HubBallSubscriptionStore {
    static let shared = HubBallSubscriptionStore()

    private(set) var products: [Product] = []
    private(set) var activeProductIDs: Set<String> = []
    private(set) var isLoading = false
    private(set) var isPurchasing = false
    private(set) var statusMessage: String?
    private(set) var errorMessage: String?

    private var updatesTask: Task<Void, Never>?

    var tier: HubBallTier {
        HubBallSubscriptionPolicy.tier(activeProductIDs: activeProductIDs)
    }

    var isPro: Bool { tier == .pro }

    var monthlyProduct: Product? {
        products.first { $0.id == HubBallProductID.monthly.rawValue }
    }

    var yearlyProduct: Product? {
        products.first { $0.id == HubBallProductID.yearly.rawValue }
    }

    var savingsBadge: String? {
        guard let monthly = monthlyProduct, let yearly = yearlyProduct,
              let pct = HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: monthly.price, yearlyPrice: yearly.price) else {
            return "Save 37%"
        }
        return "Save \(pct)%"
    }

    init() {}

    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { break }
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self.refreshEntitlements()
                }
            }
        }
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    func loadProducts() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loaded = try await Product.products(for: HubBallProductID.allIDs)
            products = loaded.sorted { $0.price < $1.price }
        } catch {
            errorMessage = "Subscriptions couldn’t be loaded right now. Check your connection and try again."
        }
    }

    func refreshEntitlements() async {
        var active: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil,
               (transaction.expirationDate ?? .distantFuture) > Date() {
                active.insert(transaction.productID)
            }
        }
        activeProductIDs = active
    }

    @discardableResult
    func purchase(_ product: Product) async -> Bool {
        isPurchasing = true
        errorMessage = nil
        statusMessage = nil
        defer { isPurchasing = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    await refreshEntitlements()
                    statusMessage = "Welcome to Hub Ball Pro!"
                    return true
                case .unverified:
                    errorMessage = "Purchase could not be verified by the App Store."
                    return false
                }
            case .userCancelled:
                return false
            case .pending:
                statusMessage = "Purchase is pending approval."
                return false
            @unknown default:
                return false
            }
        } catch {
            errorMessage = "Purchase failed. Please try again."
            return false
        }
    }

    func restorePurchases() async {
        isPurchasing = true
        errorMessage = nil
        statusMessage = nil
        defer { isPurchasing = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            statusMessage = isPro ? "Hub Ball Pro restored." : "No active Hub Ball Pro subscription found."
        } catch {
            errorMessage = "Couldn’t restore purchases. Please try again."
        }
    }
}
