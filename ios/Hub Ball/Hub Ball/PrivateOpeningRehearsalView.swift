import SwiftUI

/// Explicit private QA only; normal acknowledgements and real update snoozes are untouched.
struct PrivateOpeningRehearsalView: View {
    let item: FeaturedStoryItem
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var flow = PostseasonLaunchFlow(allowsRehearsal: true)
    @State private var instructions = false
    var body: some View {
        Group {
            switch flow.phase {
            case .notice:
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Private opening test").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            Text("This update notice is a demo. Dismiss it to test the story card. Your usual story choices and update reminders stay saved.")
                                .accessibilityIdentifier("qa.opening.explanation")
                            BetaUpdateNotice(update: openTestFlight, later: { flow.dismissNotice(updates: model.updates) }, rehearsal: true)
                        }.padding(24).frame(maxWidth: 700).frame(maxWidth: .infinity)
                    }.background(AppColor.cream)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", action: close) } }
                }
            case .ready, .story:
                FeaturedStoryCardView(item: item, acknowledge: {}, close: close)
            default:
                ProgressView("Returning to the story test…")
            }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
        .task { flow.setActive(scenePhase == .active); flow.beginRehearsal() }
        .onChange(of: scenePhase) { _, phase in flow.setActive(phase == .active) }
        .onChange(of: flow.phase) { _, phase in
            if phase == .ready { flow.didPresentStory() }
            if phase == .instructions { instructions = true }
        }
        .sheet(isPresented: $instructions, onDismiss: { flow.instructionsDismissed() }) {
            BetaUpdateInstructions { instructions = false }
        }
    }
    private func openTestFlight() {
        flow.beginHandoff(updates: model.updates)
        Task { flow.handoffFinished(opened: await TestFlightHandoff.open()) }
    }
}
