import SwiftUI

/// A static, dismiss-only card. It never creates a playback clock or another renderer.
struct FactCardStoryView: View {
    let story: FactCardStory
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize = 38.0
    @ScaledMetric(relativeTo: .title) private var subheadlineSize = 28.0
    @AccessibilityFocusState private var headingFocused: Bool

    private let gold = Color(hubHex: "#F6C873")
    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    VStack(alignment: .leading, spacing: 24) {
                        Text(story.kicker.uppercased()).font(.caption.weight(.bold)).tracking(1.8)
                            .foregroundStyle(gold).accessibilityIdentifier("fact-card.kicker")
                        Capsule().fill(gold).frame(width: 38, height: 3).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(story.headline).font(.system(size: headlineSize, weight: .bold))
                            Text(story.subheadline).font(.system(size: subheadlineSize, weight: .bold))
                        }.foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                            .accessibilityElement(children: .combine).accessibilityLabel(story.title).accessibilityAddTraits(.isHeader)
                            .accessibilityFocused($headingFocused).accessibilityIdentifier("fact-card.headline")
                        Text(story.body).font(.title3).foregroundStyle(gold)
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("fact-card.body")
                        Text(story.footnote).font(.footnote).foregroundStyle(Color(hubHex: "#A5B3C7"))
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("fact-card.footnote")
                        if !typeSize.isAccessibilitySize { dismissButton }
                    }.padding(26).background(Color(hubHex: "#182538"), in: RoundedRectangle(cornerRadius: 28))
                        .overlay { RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.15), lineWidth: 1) }
                        .padding(.horizontal, 20).frame(maxWidth: 740)
                    Spacer(minLength: 24)
                }.frame(maxWidth: .infinity, minHeight: window.size.height)
            }.accessibilityIdentifier("fact-card.scroll")
        }.background(Color(hubHex: "#07111F").ignoresSafeArea()).preferredColorScheme(.dark)
            .safeAreaInset(edge: .bottom) {
                if typeSize.isAccessibilitySize {
                    dismissButton.padding(20).background(Color(hubHex: "#07111F"))
                }
            }
            .presentationDetents([.large]).presentationDragIndicator(.visible)
            .task { headingFocused = true }
    }
    private var dismissButton: some View {
        Button {
            if let close { close() } else { dismiss() }
        } label: {
            Text("Dismiss").font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.white)
            .background(.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.25), lineWidth: 1) }
            .accessibilityIdentifier("fact-card.dismiss")
    }
}
