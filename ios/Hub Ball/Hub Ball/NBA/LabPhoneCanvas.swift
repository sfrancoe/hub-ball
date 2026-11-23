import SwiftUI

nonisolated enum LabPhoneSize: String, CaseIterable, Identifiable, Sendable {
    case standard, larger, largest
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: "Standard"
        case .larger: "Larger"
        case .largest: "Largest"
        }
    }
    var scale: CGFloat {
        switch self {
        case .standard: 1
        case .larger: 1.25
        case .largest: 1.5
        }
    }
}

/// A phone-sized layout proposal, enlarged uniformly. Shorter windows shorten
/// the viewport so the existing phone scroll views remain reachable.
nonisolated struct LabPhoneCanvasMetrics: Equatable, Sendable {
    static let referenceSize = CGSize(width: 402, height: 778)
    let logicalSize: CGSize
    let scale: CGFloat
    var displayedSize: CGSize { CGSize(width: logicalSize.width * scale, height: logicalSize.height * scale) }

    init(available: CGSize, size: LabPhoneSize) {
        guard available.width.isFinite, available.height.isFinite,
              available.width > 0, available.height > 0 else {
            logicalSize = .zero; scale = 1
            return
        }
        let width = min(Self.referenceSize.width, available.width)
        scale = min(size.scale, available.width / width)
        logicalSize = CGSize(width: width, height: min(Self.referenceSize.height, available.height / scale))
    }
}

/// iPad hosts the same phone views. The wrapper owns only the saved size choice;
/// sessions, navigation, refresh and product surfaces stay in the shared root.
struct LabPhoneCanvas<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @AppStorage("lab.pad.phoneSize") private var storedSize = LabPhoneSize.larger.rawValue
    private var size: LabPhoneSize { LabPhoneSize(rawValue: storedSize) ?? .larger }

    var body: some View {
        GeometryReader { window in
            VStack(spacing: 12) {
                HStack {
                    Spacer(minLength: 0)
                    sizeMenu
                }.frame(minHeight: 44)
                GeometryReader { viewport in
                    let metrics = LabPhoneCanvasMetrics(available: viewport.size, size: size)
                    if metrics.logicalSize.width > 0, metrics.logicalSize.height > 0 {
                        content()
                            .environment(\.horizontalSizeClass, .compact)
                            .frame(width: metrics.logicalSize.width, height: metrics.logicalSize.height)
                            .background(AppColor.night)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("lab.pad.phoneViewport")
                            .scaleEffect(metrics.scale)
                            .frame(width: metrics.displayedSize.width, height: metrics.displayedSize.height)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(AppColor.rule, lineWidth: 1) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .padding(window.size.width < 500 ? 12 : 24)
        }
        .background(AppColor.night.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.phoneCanvas")
    }

    private var sizeMenu: some View {
        Menu {
            ForEach(LabPhoneSize.allCases) { choice in
                Button {
                    storedSize = choice.rawValue
                } label: {
                    if choice == size { Label(choice.title, systemImage: "checkmark") }
                    else { Text(choice.title) }
                }
                .accessibilityIdentifier("lab.pad.phoneSize.\(choice.rawValue)")
            }
        } label: {
            Label("View Size", systemImage: "textformat.size")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(AppColor.nightRaised, in: Capsule())
        }
        .tint(AppColor.amber)
        .accessibilityLabel("View size")
        .accessibilityValue(size.title)
        .accessibilityIdentifier("lab.pad.phoneSize")
    }
}
