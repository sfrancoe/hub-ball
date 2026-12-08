import SwiftUI

struct FourSportRoot: View {
    @AppStorage(FourSportPreferences.onboardingKey) private var completedOnboarding = false

    var body: some View {
        Group {
            if Bundle.main.bundleIdentifier != "com.sfrancoe.HubBall" {
                ContentUnavailableView("Statistics unavailable", systemImage: "sportscourt")
            } else if !completedOnboarding {
                FourSportWelcome { teams in
                    FourSportPreferences.chooseMany(teams, defaults: .standard)
                    completedOnboarding = true
                }
            } else if HubStatsConfiguration.enabled, HubStatsConfiguration.origin != nil {
                NBALabLegacyRoot().task { await HubScreenFiles.prefetchFavorites() }
            } else {
                ContentUnavailableView("Statistics unavailable", systemImage: "sportscourt",
                    description: Text("Sports updates are temporarily unavailable. Please try again later."))
            }
        }
        .background(HubBallTheme.canvasBackground).foregroundStyle(HubBallTheme.textPrimary)
        .preferredColorScheme(.dark)
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            if env["HUB_SCREENSHOT_ROUTE"] != nil {
                if let favs = env["HUB_SCREENSHOT_FAVORITES"] {
                    UserDefaults.standard.set(favs, forKey: "lab.favoriteTeams")
                }
                completedOnboarding = true
            }
        }
        #endif
    }
}

private struct FourSportWelcome: View {
    let choose: ([NBATeam]) -> Void
    @State private var sport = LabSport.mlb
    @State private var selectedTeams: [NBATeam] = []
    @State private var search = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    private var ambientTeam: NBATeam {
        selectedTeams.last ?? sport.defaultTeam
    }

    private var filteredTeams: [NBATeam] {
        let all = sport.teams.sorted { $0.fullName < $1.fullName }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.fullName.localizedCaseInsensitiveContains(query)
                || $0.abbreviation.localizedCaseInsensitiveContains(query)
        }
    }

    private func isSelected(_ team: NBATeam) -> Bool {
        selectedTeams.contains { $0.sport == team.sport && $0.id == team.id }
    }

    private var isPro: Bool { HubBallSubscriptionStore.shared.isPro }

    private func toggle(_ team: NBATeam) {
        if let idx = selectedTeams.firstIndex(where: { $0.sport == team.sport && $0.id == team.id }) {
            selectedTeams.remove(at: idx)
        } else if isPro {
            selectedTeams.append(team)
        } else {
            selectedTeams = [team]
        }
    }

    private var sportPicker: some View {
        Picker("Sport", selection: $sport) {
            ForEach(LabSport.leagueBarOrder, id: \.self) { item in
                Text(item.rawValue).tag(item)
            }
        }
    }

    var body: some View {
        GeometryReader { window in
            ZStack {
                TeamAmbientBackground(team: ambientTeam, viewport: window.size)
                List {
                    Section {
                        VStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Text("HUB")
                                Text("BALL").foregroundStyle(HubBallTheme.accentBlue)
                            }
                            .font(.custom("BarlowCondensed-SemiBold", size: 42, relativeTo: .largeTitle))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Hub Ball")

                            Text(isPro ? "Pick your favorite teams" : "Pick your favorite team")
                                .font(.title3.bold())
                                .foregroundStyle(HubBallTheme.textPrimary)

                            Text(isPro
                                 ? "Choose teams across MLB, NHL, NBA and NFL. You can add or switch anytime."
                                 : "Pick 1 team across MLB, NHL, NBA, or NFL to start free (includes Widgets & Live Activities). Switch anytime in Settings, or unlock all 4 leagues with Pro.")
                                .font(.subheadline)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(HubBallTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .listRowBackground(Color.clear)

                        Group {
                            if typeSize.isAccessibilitySize {
                                sportPicker.pickerStyle(.menu)
                            } else {
                                sportPicker.pickerStyle(.segmented)
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("hub.onboarding.sport")
                        .listRowBackground(Color.clear)

                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(HubBallTheme.textTertiary)
                            TextField("Search \(sport.rawValue) teams", text: $search)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !search.isEmpty {
                                Button { search = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(HubBallTheme.textTertiary)
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(HubBallTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .listRowBackground(Color.clear)
                    }

                    Section {
                        ForEach(filteredTeams) { team in
                            let picked = isSelected(team)
                            Button { toggle(team) } label: {
                                HStack(spacing: 12) {
                                    LabTeamLogo(teamID: team.id, size: 38, sport: sport)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(team.fullName)
                                            .font(.body.weight(picked ? .semibold : .regular))
                                            .foregroundStyle(HubBallTheme.textPrimary)
                                        Text((team.division ?? "").isEmpty ? team.conference : (team.division ?? ""))
                                            .font(.caption)
                                            .foregroundStyle(HubBallTheme.textTertiary)
                                    }
                                    Spacer()
                                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(picked ? HubBallTheme.accentBlue : HubBallTheme.textTertiary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(picked ? HubBallTheme.activeRowHighlight : HubBallTheme.cardTint)
                            .accessibilityIdentifier("hub.onboarding.team.\(sport.key).\(team.id)")
                            .accessibilityAddTraits(picked ? .isSelected : [])
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 10) {
                        if !selectedTeams.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(selectedTeams, id: \.logoAssetName) { team in
                                        HStack(spacing: 5) {
                                            LabTeamLogo(teamID: team.id, size: 20, sport: team.sport)
                                            Text(team.abbreviation)
                                                .font(.caption.bold())
                                                .foregroundStyle(HubBallTheme.textPrimary)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(HubBallTheme.elevatedSurface, in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }

                        Button {
                            if !selectedTeams.isEmpty { choose(selectedTeams) }
                        } label: {
                            Text(selectedTeams.count > 1
                                 ? "Continue with \(selectedTeams.count) teams"
                                 : selectedTeams.first.map { "Continue with \($0.name)" } ?? "Continue")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedTeams.isEmpty)
                        .accessibilityIdentifier("hub.onboarding.continue")
                        .padding(.horizontal, 16)
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) {
                        Rectangle().fill(HubBallTheme.cardBorder).frame(height: 1)
                    }
                }
            }
            .coordinateSpace(name: "hubPadWindow")
        }
        .onChange(of: sport) { _, _ in search = "" }
        .tint(HubBallTheme.accentBlue)
    }
}
