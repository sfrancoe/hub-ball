import StoreKit
import SwiftUI

struct HubBallPaywallView: View {
    var store: HubBallSubscriptionStore = .shared
    @State private var selectedPlan: HubBallProductID = .yearly
    @Environment(\.dismiss) private var dismiss

    private let features: [(icon: String, title: String, subtitle: String)] = [
        ("star.fill", "All 124 Teams & All 4 Leagues", "Follow unlimited teams across MLB, NHL, NBA & NFL in My Teams (Free includes 1 team, Widgets & Live Activities)."),
        ("chart.bar.xaxis", "League-Wide & Conference Stats", "Full sortable conference and league-wide player leaderboards across every sport."),
        ("newspaper.fill", "Local & National News + Live Social", "Curated beat writers, national headlines, live Bluesky feeds, and curated X links."),
        ("trophy.fill", "NFL Fantasy & Zero Ads", "Live and season NFL Fantasy scoring with zero banner ads or sportsbook clutter.")
    ]

    private var selectedProduct: Product? {
        selectedPlan == .yearly ? store.yearlyProduct : store.monthlyProduct
    }

    private var primaryButtonTitle: String {
        if store.isPro { return "Hub Ball Pro Active" }
        guard let product = selectedProduct else {
            return store.isLoading ? "Loading Plans…" : "Retry Loading Plans"
        }
        if store.isEligibleForIntroOffer {
            return "Start 7-Day Free Trial"
        }
        return "Subscribe · \(product.displayPrice)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Text("HUB")
                            Text("BALL").foregroundStyle(HubBallTheme.accentBlue)
                            Text("PRO")
                                .font(.caption.weight(.black))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(HubBallTheme.accentBlue, in: Capsule())
                        }
                        .font(.custom("BarlowCondensed-SemiBold", size: 40, relativeTo: .largeTitle))

                        Text("Four sports. One daily ritual.")
                            .font(.title3.bold())
                            .foregroundStyle(HubBallTheme.textPrimary)

                        Text(store.isEligibleForIntroOffer
                             ? "Start with a 7-day free trial. Cancel anytime in Apple Settings."
                             : "Unlock all 4 leagues, league stats, news, social, and NFL Fantasy.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(HubBallTheme.textSecondary)
                    }
                    .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(features, id: \.title) { feature in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: feature.icon)
                                    .font(.title3)
                                    .foregroundStyle(HubBallTheme.accentBlue)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(feature.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(HubBallTheme.textPrimary)
                                    Text(feature.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(HubBallTheme.textSecondary)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hubBallGlassCard(cornerRadius: 16)

                    if store.products.isEmpty {
                        VStack(spacing: 10) {
                            if store.isLoading {
                                ProgressView("Loading subscription plans…")
                                    .tint(HubBallTheme.accentBlue)
                                    .foregroundStyle(HubBallTheme.textSecondary)
                            } else {
                                Text("Subscription plans are temporarily unavailable.")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HubBallTheme.textPrimary)
                                    .multilineTextAlignment(.center)
                                Text("Check your connection and tap Retry to load App Store pricing.")
                                    .font(.caption)
                                    .foregroundStyle(HubBallTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity)
                        .hubBallGlassCard(cornerRadius: 14)
                    } else {
                        VStack(spacing: 10) {
                            if let yearly = store.yearlyProduct {
                                planCard(
                                    id: .yearly,
                                    title: "Annual Pro",
                                    price: yearly.displayPrice,
                                    cadence: store.isEligibleForIntroOffer ? "7-day free trial, then \(yearly.displayPrice)/year" : "Billed \(yearly.displayPrice) annually",
                                    badge: store.savingsBadge ?? "Best Value"
                                )
                            }
                            if let monthly = store.monthlyProduct {
                                planCard(
                                    id: .monthly,
                                    title: "Monthly Pro",
                                    price: monthly.displayPrice,
                                    cadence: store.isEligibleForIntroOffer ? "7-day free trial, then \(monthly.displayPrice)/month" : "Billed \(monthly.displayPrice) monthly",
                                    badge: nil
                                )
                            }
                        }
                    }

                    if let status = store.statusMessage {
                        Text(status)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(HubBallTheme.winText)
                            .multilineTextAlignment(.center)
                    }
                    if let error = store.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(AppColor.amber)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task {
                            if let target = selectedProduct {
                                if await store.purchase(target) { dismiss() }
                            } else {
                                await store.loadProducts()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if store.isPurchasing || store.isLoading { ProgressView().tint(.white) }
                            Text(primaryButtonTitle)
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isPurchasing || store.isLoading || store.isPro)
                    .accessibilityIdentifier("hub.paywall.subscribe")

                    VStack(spacing: 8) {
                        Button("Restore Purchases") {
                            Task { await store.restorePurchases() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(HubBallTheme.accentBlue)
                        .disabled(store.isPurchasing)
                        .accessibilityIdentifier("hub.paywall.restore")

                        Text(store.isEligibleForIntroOffer
                             ? "Payment will be charged to your Apple Account at confirmation of purchase or after the 7-day free trial ends. Subscription automatically renews unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in App Store Account Settings."
                             : "Payment will be charged to your Apple Account at confirmation of purchase. Subscription automatically renews unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in App Store Account Settings.")
                            .font(.caption2)
                            .foregroundStyle(HubBallTheme.textTertiary)
                            .multilineTextAlignment(.center)

                        HStack(spacing: 16) {
                            Link("Privacy Policy", destination: HubBallSubscriptionPolicy.privacyURL)
                            Text("·").foregroundStyle(HubBallTheme.textTertiary)
                            Link("Terms of Use (EULA)", destination: HubBallSubscriptionPolicy.termsURL)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(HubBallTheme.textSecondary)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background {
                ZStack {
                    HubBallTheme.canvasBackground
                    RadialGradient(colors: [HubBallTheme.accentBlue.opacity(0.28), .clear], center: .topLeading, startRadius: 10, endRadius: 420)
                    RadialGradient(colors: [HubBallTheme.winText.opacity(0.14), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 380)
                }
                .ignoresSafeArea()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .tint(HubBallTheme.accentBlue)
        .preferredColorScheme(.dark)
        .task {
            if store.products.isEmpty { await store.loadProducts() }
            else { await store.refreshIntroOfferEligibility() }
        }
    }

    private func planCard(id: HubBallProductID, title: String, price: String, cadence: String, badge: String?) -> some View {
        let isSelected = selectedPlan == id
        return Button { selectedPlan = id } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? HubBallTheme.accentBlue : HubBallTheme.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(HubBallTheme.textPrimary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(HubBallTheme.winText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(HubBallTheme.winBackground, in: Capsule())
                                .overlay(Capsule().strokeBorder(HubBallTheme.winBorder, lineWidth: 0.75))
                        }
                    }
                    Text(cadence)
                        .font(.caption)
                        .foregroundStyle(HubBallTheme.textSecondary)
                }
                Spacer()
                Text(price)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(HubBallTheme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(isSelected ? HubBallTheme.accentBlue.opacity(0.14) : HubBallTheme.cardTint,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? HubBallTheme.accentBlue : HubBallTheme.cardBorder, lineWidth: isSelected ? 1.8 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.paywall.plan.\(id.rawValue)")
    }
}

/// Reusable inline upgrade card shown when a Free user taps a Pro-only tab or scope.
struct HubBallProGateView: View {
    let icon: String
    let title: String
    let subtitle: String
    var highlights: [String] = []
    var compact: Bool = false
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    var onUpgrade: () -> Void = { HubBallSubscriptionStore.shared.presentingPaywall = true }

    var body: some View {
        VStack(spacing: compact ? 12 : 16) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(compact ? .title3 : .title2)
                    .foregroundStyle(HubBallTheme.accentBlue)
                Text("HUB BALL PRO")
                    .font(.caption2.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(HubBallTheme.accentBlue, in: Capsule())
            }

            VStack(spacing: 6) {
                Text(title)
                    .font(compact ? .headline : .title3.bold())
                    .foregroundStyle(HubBallTheme.textPrimary)
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(HubBallTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            if !highlights.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(highlights, id: \.self) { point in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(HubBallTheme.winText)
                                .padding(.top, 2)
                            Text(point)
                                .font(.caption)
                                .foregroundStyle(HubBallTheme.textSecondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }

            VStack(spacing: 8) {
                Button(action: onUpgrade) {
                    Text("Unlock with Hub Ball Pro")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: compact ? 40 : 46)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("hub.proGate.unlock")

                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(HubBallTheme.accentBlue)
                }
            }
        }
        .padding(compact ? 16 : 22)
        .frame(maxWidth: 460)
        .hubBallGlassCard(cornerRadius: 18)
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 4 : 16)
    }
}
