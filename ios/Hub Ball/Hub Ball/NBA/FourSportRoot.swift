import SwiftUI

struct FourSportRoot: View {
    @AppStorage(FourSportPreferences.onboardingKey) private var completedOnboarding = false

    var body: some View {
        Group {
            if Bundle.main.bundleIdentifier != "com.sfrancoe.HubBall" {
                ContentUnavailableView("Statistics unavailable", systemImage: "sportscourt")
            } else if !completedOnboarding {
                FourSportWelcome { team in
                    FourSportPreferences.choose(team, defaults: .standard)
                    completedOnboarding = true
                }
            } else if HubStatsConfiguration.enabled, HubStatsConfiguration.origin != nil {
                NBALabLegacyRoot().task { await HubScreenFiles.prefetchFavorites() }
            } else {
                ContentUnavailableView("Statistics unavailable", systemImage: "sportscourt",
                    description: Text("Sports updates are temporarily unavailable. Please try again later."))
            }
        }
        .background(AppColor.night).foregroundStyle(AppColor.bone)
        .preferredColorScheme(.dark)
    }
}

private struct FourSportWelcome: View {
    let choose: (NBATeam) -> Void
    @State private var sport = LabSport.mlb
    @State private var selected: NBATeam?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var sportPicker: some View {
        Picker("Sport", selection: $sport) {
            ForEach(LabSport.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }
    }

    var body: some View {
        List {
            Section {
            VStack(spacing: 8) {
                Text("Hub Ball").font(.largeTitle.bold())
                Text("Choose your team").font(.title2.bold())
                Text("Start with a favorite. You can switch teams and sports anytime.")
                    .font(.body).multilineTextAlignment(.center)
                    .foregroundStyle(AppColor.boneMuted)
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
            Group {
                if typeSize.isAccessibilitySize {
                    sportPicker.pickerStyle(.menu)
                } else { sportPicker.pickerStyle(.segmented) }
            }.frame(minHeight: 44).accessibilityIdentifier("hub.onboarding.sport")
            }
            ForEach(sport.teams.sorted { $0.fullName < $1.fullName }) { team in
                Button { selected = team } label: {
                    HStack(spacing: 12) {
                        LabTeamLogo(teamID: team.id, sport: sport)
                        Text(team.fullName).foregroundStyle(AppColor.bone)
                        Spacer()
                        if selected?.id == team.id { Image(systemName: "checkmark.circle.fill") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("hub.onboarding.team.\(sport.key).\(team.id)")
                    .accessibilityAddTraits(selected?.id == team.id ? .isSelected : [])
            }
        }.scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button("Continue") { if let selected { choose(selected) } }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.borderedProminent).disabled(selected == nil)
                .accessibilityIdentifier("hub.onboarding.continue")
                .padding().background(AppColor.night)
        }
        .onChange(of: sport) { _, _ in selected = nil }
        .tint(AppColor.amber)
    }
}
