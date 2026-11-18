import SwiftUI
import Observation

@MainActor @Observable final class LabStatsPilotModel {
    let teams = LabStatsConfiguration.pilotTeams
    private(set) var session: NBASession?

    init() {
        if let team = LabStatsConfiguration.pilotTeam { session = makeSession(team) }
    }
    func select(_ team: NBATeam) {
        guard teams.contains(where: { $0.id == team.id }), session?.team.id != team.id else { return }
        session?.scheduler.stop()
        session = makeSession(team)
    }
    private func makeSession(_ team: NBATeam) -> NBASession? {
        guard let origin = LabStatsConfiguration.origin,
              let providerID = BDLParse.teamIDs.first(where: { $0.value == team.id })?.key else { return nil }
        let transport = LabStatsTransport(origin: origin, teamID: providerID, scopedProfiles: teams.count > 1)
        let client = BDLClient(credential: { nil }, lab: transport)
        return NBASession(team: team, provider: BDLProvider(client: client),
                          playerProvider: BDLPlayers(client: client, sharedStats: transport), sharedStats: transport)
    }
}

/// A finite team preview, built as the separate Hub Stats Pilot app.
struct LabStatsPilotRoot: View {
    @State private var model: LabStatsPilotModel?
    @Environment(\.scenePhase) private var phase
    @State private var showingPreviewLimit = false
    var body: some View {
        Group {
        if let model, let session = model.session {
        VStack(spacing: 0) {
            if model.teams.count > 1 {
                Menu {
                    ForEach(model.teams) { team in
                        Button { model.select(team) } label: {
                            if team.id == session.team.id { Label(team.fullName, systemImage: "checkmark") }
                            else { Text(team.fullName) }
                        }
                        .accessibilityIdentifier("statsPilot.team.\(team.id)")
                    }
                } label: {
                    HStack {
                        Text("\(session.team.name.uppercased()) PREVIEW").lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down")
                    }.font(.caption.bold()).frame(minHeight: 44).padding(.horizontal, 12)
                }
                .accessibilityLabel("Choose team, \(session.team.fullName)")
                .accessibilityIdentifier("statsPilot.chooseTeam")
            } else {
                Text("\(session.team.name.uppercased()) PREVIEW").font(.caption.bold()).padding(10)
            }
            ScrollView {
                NBATodayView(session: session, teamID: .constant(session.team.id), open: { _ in showingPreviewLimit = true }, navigate: { _ in showingPreviewLimit = true })
                    .padding(12)
            }.refreshable {
                LabPilotMeasurements.begin("home.refresh")
                await session.refresh("today")
                LabPilotMeasurements.mark("home.refresh.modelCompleted", scope: "home.refresh", finish: true)
            }
            LabFooter { EmptyView() }
        }
        .background(AppColor.night).foregroundStyle(AppColor.bone).preferredColorScheme(.dark)
        .onAppear {
            session.visible("today", true); LabPilotMeasurements.begin("home")
            recordHomeReady(session)
        }
        .onChange(of: hasHomeContent(session)) { _, ready in if ready { recordHomeReady(session) } }
        .onChange(of: session.scoreboard.validity?.generation) { _, _ in
            if let v = session.scoreboard.validity {
                LabPilotMeasurements.record("score.displayModel", fields: ["generation":v.generation,"fetched":v.fetched.ISO8601Format(),"freshUntil":v.freshUntil.ISO8601Format(),"usableUntil":v.usableUntil.ISO8601Format()])
            }
        }
        .onDisappear { session.visible("today", false) }
        .onChange(of: phase) { _, value in if value != .inactive { session.scheduler.setBackground(value == .background) }
            if value == .active { LabPilotMeasurements.begin("home"); recordHomeReady(session) } }
        .alert("\(session.team.name) preview", isPresented: $showingPreviewLimit) {
            Button("OK", role: .cancel) {}
        } message: { Text("This preview includes Home and player profiles. More pages will follow.") }
        .id(session.team.id)
        } else { Text("Pilot is not configured. Statistics are unavailable.") }
        }
        .task { if model == nil { model = LabStatsPilotModel() } }
    }
    private func hasHomeContent(_ session: NBASession) -> Bool {
        session.schedule.value != nil && session.scoreboard.value != nil && session.standings.value != nil && session.teamLeaders.value != nil
    }
    private func recordHomeReady(_ session: NBASession) {
        guard hasHomeContent(session) else { return }
        LabPilotMeasurements.mark("home.contentObserved", scope: "home", finish: true,
                                  fields: ["fresh":String(session.schedule.isFresh && session.scoreboard.isFresh && session.standings.isFresh && session.teamLeaders.isFresh)])
    }
}
