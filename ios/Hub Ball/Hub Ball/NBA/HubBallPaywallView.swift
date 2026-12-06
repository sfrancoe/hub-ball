import StoreKit
import SwiftUI

struct HubBallPaywallView: View {
    var store: HubBallSubscriptionStore = .shared
    @State private var selectedPlan: HubBallProductID = .yearly
    @Environment(\.dismiss) private var dismiss

    private let features: [(icon: String, title: String, subtitle: String)] = [
        ("star.fill", "My Teams Multi-Sport Dashboard", "Follow all your MLB, NHL, NBA & NFL favorites in one unified live view."),
        ("rectangle.3.group.fill", "Home Screen Widgets & Live Activities", "Live scores right on your Lock Screen, Dynamic Island, and Home Screen."),
        ("chart.bar.xaxis", "Full League Stats & NFL Fantasy", "Sortable league-wide leaderboards, career splits, and live Fantasy scoring."),
        ("sparkles", "100% Ad-Free & Gambling-Free", "Clean, fast, distraction-free daily sports coverage on iPhone and iPad.")
    ]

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

                        Text("Start with a 7-day free trial. Cancel anytime in Apple Settings.")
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

                    VStack(spacing: 10) {
                        planCard(
                            id: .yearly,
                            title: "Annual Pro",
                            price: store.yearlyProduct?.displayPrice ?? "$14.99",
                            cadence: "/ year · 7-day free trial",
                            badge: store.savingsBadge ?? "Best Value"
                        )
                        planCard(
                            id: .monthly,
                            title: "Monthly Pro",
                            price: store.monthlyProduct?.displayPrice ?? "$1.99",
                            cadence: "/ month · 7-day free trial",
                            badge: nil
                        )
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
                            let target = selectedPlan == .yearly ? store.yearlyProduct : store.monthlyProduct
                            if let target {
                                if await store.purchase(target) { dismiss() }
                            } else {
                                await store.loadProducts()
                            }
                        }
                    } label: {
                        HStack {
                            if store.isPurchasing { ProgressView().tint(.white) }
                            Text(store.isPro ? "Hub Ball Pro Active" : "Start 7-Day Free Trial")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isPurchasing || store.isPro)
                    .accessibilityIdentifier("hub.paywall.subscribe")

                    VStack(spacing: 8) {
                        Button("Restore Purchases") {
                            Task { await store.restorePurchases() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(HubBallTheme.accentBlue)
                        .disabled(store.isPurchasing)
                        .accessibilityIdentifier("hub.paywall.restore")

                        Text("Payment will be charged to your Apple Account at confirmation of purchase or after the 7-day free trial ends. Subscription automatically renews unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in App Store Account Settings.")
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
