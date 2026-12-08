import SwiftUI

nonisolated enum HubBallAdaptiveLayout {
    /// Uses the multi-panel workspace on iPad and on unfolded foldable displays (such as iPhone Duo's
    /// 7.6-inch inner canvas), while keeping standard iPhones (portrait or landscape) and folded outer
    /// screens in the compact single-column phone layout.
    static func usesExpandedWorkspace(size: CGSize, idiom: UIUserInterfaceIdiom) -> Bool {
        if idiom == .pad { return true }
        return size.width >= 580 && size.height >= 580
    }

    @MainActor static func usesExpandedWorkspace(size: CGSize) -> Bool {
        usesExpandedWorkspace(size: size, idiom: UIDevice.current.userInterfaceIdiom)
    }
}

struct NBALabRoot: View {
    var body: some View {
        if LabStatsConfiguration.enabled { LabStatsPilotRoot() }
        else { NBALabLegacyRoot() }
    }
}

struct NBALabLegacyRoot: View {
    @AppStorage("lab.sport") private var sport = "NBA"
    @AppStorage("lab.nba.team") private var teamID = "2"
    @AppStorage("lab.nfl.team") private var nflTeamID = "17"
    @AppStorage("lab.nhl.team") private var nhlTeamID = "1"
    @State private var mlbSession = NBASession(team: LabSport.mlb.defaultTeam)
    @State private var nflSession = NBASession(team: LabSport.nfl.defaultTeam)
    @State private var nhlSession = NBASession(team: LabSport.nhl.defaultTeam)
    @Environment(\.scenePhase) private var phase
    @State private var session = NBASession(team: .boston)
    @State private var showingNBASettings = false
    @State private var showingMyTeams = false
    @State private var myTeamsStore = MyTeamsStore()
    // Navigation survives replacement of the selected team's session.
    @State private var page = "today"
    @AppStorage("lab.mlb.team") private var mlbTeamID = ""
    private var subscriptions: HubBallSubscriptionStore { .shared }
    private var team: NBATeam { NBATeam.find(teamID) ?? .boston }
    private var activeSport: LabSport { LabSport(rawValue: sport) ?? .nba }
    private var activeSession: NBASession { activeSport == .mlb ? mlbSession : activeSport == .nfl ? nflSession : activeSport == .nhl ? nhlSession : session }
    private var activeTeamID: Binding<String> {
        activeSport == .mlb ? $mlbTeamID : activeSport == .nfl ? $nflTeamID : activeSport == .nhl ? $nhlTeamID : $teamID
    }
    private func updateSchedulers() {
        for item in [session, nflSession, nhlSession, mlbSession] {
            item.scheduler.setBackground(item.sport != activeSport || phase == .background)
        }
    }
    var body: some View {
        GeometryReader { window in
            let expanded = HubBallAdaptiveLayout.usesExpandedWorkspace(size: window.size)
            Group {
                if expanded {
                    LabPadWorkspace(session: activeSession, sport: $sport, teamID: activeTeamID, page: $page,
                                    showingMyTeams: $showingMyTeams, myTeamsStore: myTeamsStore,
                                    showSettings: { showingNBASettings = true }, selectFavorite: selectFavorite)
                } else {
                    phoneContent
                        .tint(HubBallTheme.accentBlue)
                        .background { TeamAmbientBackground(team: activeSession.team, viewport: window.size) }
                        .coordinateSpace(name: "hubPadWindow")
                }
            }
        }
        .background(AppColor.cream).foregroundStyle(AppColor.ink).font(AppFont.body)
        .preferredColorScheme(.dark)
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            let env = ProcessInfo.processInfo.environment
            if let favs = env["HUB_SCREENSHOT_FAVORITES"] {
                UserDefaults.standard.set(favs, forKey: "lab.favoriteTeams")
            }
            if let envSport = env["HUB_SCREENSHOT_SPORT"], let parsedSport = LabSport(rawValue: envSport.uppercased()) {
                sport = parsedSport.rawValue
                if let envTeam = env["HUB_SCREENSHOT_TEAM"], parsedSport.team(envTeam) != nil {
                    switch parsedSport {
                    case .nba: teamID = envTeam
                    case .mlb: mlbTeamID = envTeam
                    case .nfl: nflTeamID = envTeam
                    case .nhl: nhlTeamID = envTeam
                    }
                }
            }
            if let route = env["HUB_SCREENSHOT_ROUTE"] {
                Task { @MainActor in
                    if route == "my-teams" {
                        showingMyTeams = true
                    } else {
                        showingMyTeams = false
                        page = route
                    }
                }
            }
            #endif
            if session.team.id != teamID { session = NBASession(team: team) }
            if nflSession.team.id != nflTeamID { nflSession = NBASession(team: LabSport.nfl.team(nflTeamID) ?? LabSport.nfl.defaultTeam) }
            if nhlSession.team.id != nhlTeamID { nhlSession = NBASession(team: LabSport.nhl.team(nhlTeamID) ?? LabSport.nhl.defaultTeam) }
            restoreMLBHome()
            updateSchedulers()
        }
        .onChange(of: mlbTeamID) { _, _ in
            if showingNBASettings { page = "today" }
            showingNBASettings = false
            restoreMLBHome(); updateSchedulers()
        }
        .onChange(of: teamID) { _, _ in
            if showingNBASettings { page = "today" }
            showingNBASettings = false
            session.scheduler.stop()
            session = NBASession(team: team)
            updateSchedulers()
        }
        .onChange(of: nflTeamID) { _, id in
            if showingNBASettings { page = "today" }
            showingNBASettings = false
            nflSession.scheduler.stop()
            nflSession = NBASession(team: LabSport.nfl.team(id) ?? LabSport.nfl.defaultTeam)
            updateSchedulers()
        }
        .onChange(of: nhlTeamID) { _, id in
            if showingNBASettings { page = "today" }
            showingNBASettings = false
            nhlSession.scheduler.stop()
            nhlSession = NBASession(team: LabSport.nhl.team(id) ?? LabSport.nhl.defaultTeam)
            updateSchedulers()
        }
        .onChange(of: sport) { _, value in
            page = "today"; updateSchedulers()
            if value != "NBA" { Task { await BDLProvider.shared.cancelPending() } }
            if value != "NHL" { Task { await BDLNHLProvider.shared.cancelPending() } }
            if value != "MLB" { Task { await BDLMLBProvider.shared.cancelPending() } }
            if value != "NFL" { Task { await BDLNFLProvider.shared.cancelPending() } }
        }
        .onChange(of: phase) { _, value in
            if value != .inactive { updateSchedulers() }
            if value == .background { Task { await BDLProvider.shared.cancelPending(); await BDLNFLProvider.shared.cancelPending(); await BDLMLBProvider.shared.cancelPending(); await BDLNHLProvider.shared.cancelPending() } }
        }
        .sheet(isPresented: $showingNBASettings) {
            NBAPageOrderSettings(teamID: activeTeamID, sport: activeSport, selectFavorite: selectFavorite)
        }
        .sheet(isPresented: Binding(
            get: { subscriptions.presentingPaywall },
            set: { subscriptions.presentingPaywall = $0 }
        )) {
            HubBallPaywallView()
        }
        .onOpenURL { url in
            handleDeepLink(url)
        }
    }

    private var phoneContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    showingMyTeams.toggle()
                } label: {
                    Image(systemName: showingMyTeams ? "star.fill" : "star")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(showingMyTeams ? HubBallTheme.accentBlue : HubBallTheme.textSecondary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                        .background(showingMyTeams ? AppColor.nightCell : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(alignment: .bottom) {
                            if showingMyTeams { Capsule().fill(HubBallTheme.accentBlue).frame(height: 2).padding(.horizontal, 8) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("My Teams")
                .accessibilityAddTraits(showingMyTeams ? .isSelected : [])
                .accessibilityIdentifier("hub.sport.myTeams")

                ForEach([LabSport.mlb, .nhl, .nba, .nfl], id: \.self) { item in
                    let isSelected = !showingMyTeams && activeSport == item
                    let isAllowed = HubBallSubscriptionPolicy.canAccessLeague(item, activeLeague: activeSport, isPro: subscriptions.isPro)
                    Button {
                        if !isAllowed {
                            subscriptions.presentingPaywall = true
                            return
                        }
                        showingMyTeams = false
                        if sport != item.rawValue { page = "today"; sport = item.rawValue }
                    } label: {
                        HStack(spacing: 4) {
                            Group {
                                if item == .nhl { LabHockeyPuck() }
                                else { Text(item.emoji).font(.system(size: 19)) }
                            }
                            .frame(width: 22, height: 22)
                            .accessibilityHidden(true)
                            Text(item.rawValue).font(.system(size: 12, weight: .bold))
                                .foregroundStyle(isSelected ? HubBallTheme.textPrimary : HubBallTheme.textSecondary)
                            if !isAllowed {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(HubBallTheme.textTertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .opacity(isAllowed ? 1 : 0.72)
                        .contentShape(Rectangle())
                        .background(isSelected ? AppColor.nightCell : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(alignment: .bottom) {
                            if isSelected { Capsule().fill(AppColor.amber).frame(height: 2).padding(.horizontal, 10) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isAllowed ? item.rawValue : "\(item.rawValue), Hub Ball Pro")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("lab.sport.\(item.key)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            Rectangle().fill(AppColor.rule).frame(height: 1)
            Group {
                if showingMyTeams {
                    MyTeamsView(store: myTeamsStore) { choice in
                        showingMyTeams = false
                        selectFavorite(choice)
                    }
                } else {
                    NBAHomeShell(session: activeSession, teamID: activeTeamID, page: $page)
                        .id("\(sport)-\(activeSession.team.id)")
                }
                LabFooter {
                    Button { showingNBASettings = true } label: {
                        LabSettingsIcon()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(activeSport.rawValue) settings")
                    .accessibilityHint("Manage favorite teams and view app information")
                    .accessibilityIdentifier("\(activeSport.key).settings")
                }
            }
        }
    }

    private func restoreMLBHome() {
        if mlbTeamID.isEmpty {
            let oldID = UserDefaults.standard.string(forKey: HubPreferences.selectedTeamKey) ?? HubTeam.boston.id
            mlbTeamID = LabSport.mlb.teams.first { $0.hubTeamID == oldID }?.id ?? LabSport.mlb.defaultTeamID
        }
        let selected = LabSport.mlb.team(mlbTeamID) ?? LabSport.mlb.defaultTeam
        guard mlbSession.team.id != selected.id else { return }
        mlbSession.scheduler.stop()
        mlbSession = NBASession(team: selected)
    }

    private func selectFavorite(_ choice: NBATeam) {
        showingMyTeams = false
        switch choice.sport {
        case .nba: teamID = choice.id
        case .mlb: mlbTeamID = choice.id
        case .nfl: nflTeamID = choice.id
        case .nhl: nhlTeamID = choice.id
        }
        sport = choice.sport.rawValue
        page = "today"
    }

    private func handleDeepLink(_ url: URL) {
        guard let link = HubBallDeepLink.parse(url) else { return }
        switch link {
        case .myTeams:
            showingMyTeams = true
        case .team(let linkedSport, let linkedID):
            guard let choice = linkedSport.team(linkedID) else { return }
            if HubBallSubscriptionPolicy.canAccessTeam(
                sport: linkedSport,
                teamID: linkedID,
                activeSport: activeSport,
                activeTeamID: activeTeamID.wrappedValue,
                isPro: subscriptions.isPro
            ) {
                selectFavorite(choice)
            } else {
                subscriptions.presentingPaywall = true
            }
        }
    }

}

struct LabFooter<Settings: View>: View {
    @ViewBuilder var settings: Settings

    var body: some View {
        HStack(spacing: 4) {
            Text("HUB")
            Text("BALL").foregroundStyle(HubBallTheme.accentBlue)
        }
        .font(.custom("BarlowCondensed-SemiBold", size: 25, relativeTo: .title2))
        .dynamicTypeSize(...DynamicTypeSize.large)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        #if HUB_FOUR_SPORTS
        .accessibilityLabel("Hub Ball")
        #else
        .accessibilityLabel("Hub Ball Lab")
        #endif
        .accessibilityIdentifier("lab.title")
        .frame(maxWidth: .infinity, minHeight: 44)
        .overlay(alignment: .trailing) { settings.padding(.trailing, 12) }
    }
}

struct LabSettingsIcon: View {
    var body: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 20))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

struct NBALabAboutView: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    var body: some View {
        List {
            Section("Hub Ball · \(version)\(build.isEmpty ? "" : " (\(build))")") {
                Text("Four sports. One daily ritual.").font(.title2.bold())
                Text("Follow your teams across MLB, NBA, NFL and NHL — fast, focused, and free of ads or betting clutter.")
            }
            Section("Data & Sources") {
                Text("MLB, NBA, NFL and NHL statistics are delivered by Hub Ball via BALLDONTLIE. Updates can be delayed; saved data retains its observed timestamp when offline.")
                Link("BALLDONTLIE", destination: URL(string: "https://www.balldontlie.io/")!)
            }
            Section("Legal & Disclaimer") {
                Text("Published by Autumn Lane LLC. Hub Ball is an independent, unofficial sports companion. It is not affiliated with, endorsed by, or sponsored by MLB, NBA, NFL, NHL, or any member club.")
                    .font(.footnote)
                    .foregroundStyle(HubBallTheme.textSecondary)
                Link("Autumn Lane", destination: URL(string: "https://autumnlane.io/")!)
                Link("Privacy Policy", destination: HubBallSubscriptionPolicy.privacyURL)
            }
        }
        .navigationTitle("About Hub Ball")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NBATeamPicker: View {
    var sport: LabSport = .nba
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    var body: some View {
        NavigationStack {
            List {
                let matches = sport.teams.filter { search.isEmpty || $0.fullName.localizedCaseInsensitiveContains(search) }
                let saved = matches.filter { LabFavorites.contains($0, stored: favorites) }
                if !saved.isEmpty {
                    Section("Favorites") {
                        ForEach(saved.sorted { $0.fullName < $1.fullName }) { team in teamRow(team) }
                        Rectangle().fill(AppColor.boneMuted).frame(height: 3).listRowInsets(EdgeInsets())
                            .accessibilityHidden(true)
                    }
                }
                ForEach(sport.conferences, id: \.self) { conference in
                    Section(conference == "East" || conference == "West" ? "\(conference)ern Conference" : conference) {
                        ForEach(matches.filter { $0.conference == conference && !LabFavorites.contains($0, stored: favorites) }) { team in teamRow(team) }
                    }
                }
            }.scrollContentBackground(.hidden).background(AppColor.night)
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find your team")
                .navigationTitle("Your \(sport.rawValue) team").toolbar { Button("Done") { dismiss() } }
        }.tint(AppColor.amber).preferredColorScheme(.dark)
    }
    private func teamRow(_ team: NBATeam) -> some View {
        HStack {
            Button { selected = team.id; dismiss() } label: {
                HStack(spacing: 12) {
                    LabTeamLogo(teamID: team.id, size: 40, sport: sport)
                    Text(team.fullName).font(AppFont.body).foregroundStyle(AppColor.bone)
                    Spacer()
                    if selected == team.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppColor.amber) }
                }.padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("\(sport.key).team.\(team.id)")
            LabFavoriteButton(team: team)
        }
    }

}

/// Cross-sport single-team switcher for Free users inside Settings so they can replace
/// their 1 active team across MLB, NHL, NBA, or NFL without ever feeling trapped.
struct HubFreeTeamSwitcher: View {
    let currentSport: LabSport
    let currentTeamID: String
    let onChoose: (NBATeam) -> Void
    @State private var sport: LabSport
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    init(currentSport: LabSport, currentTeamID: String, onChoose: @escaping (NBATeam) -> Void) {
        self.currentSport = currentSport
        self.currentTeamID = currentTeamID
        self.onChoose = onChoose
        _sport = State(initialValue: currentSport)
    }

    private var filtered: [NBATeam] {
        let all = sport.teams.sorted { $0.fullName < $1.fullName }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.fullName.localizedCaseInsensitiveContains(q)
                || $0.abbreviation.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("League", selection: $sport) {
                    ForEach(LabSport.leagueBarOrder, id: \.self) { league in
                        Text(league.rawValue).tag(league)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    Section {
                        ForEach(filtered) { team in
                            let isCurrent = team.sport == currentSport && team.id == currentTeamID
                            Button {
                                onChoose(team)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    LabTeamLogo(teamID: team.id, size: 36, sport: sport)
                                    Text(team.fullName)
                                        .font(AppFont.body)
                                        .foregroundStyle(HubBallTheme.textPrimary)
                                    Spacer()
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(HubBallTheme.accentBlue)
                                    }
                                }
                                .frame(minHeight: 42)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hub.freeSwitch.\(sport.key).\(team.id)")
                        }
                    } footer: {
                        Text("Your Free plan includes 1 team at a time across all four leagues. Upgrade to Hub Ball Pro to follow unlimited teams.")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(HubBallTheme.canvasBackground)
            .searchable(text: $search, prompt: "Find your team")
            .navigationTitle("Change My Team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(HubBallTheme.accentBlue)
        .preferredColorScheme(.dark)
    }
}

struct LabTeamLogo: View {
    let teamID: String
    var size: CGFloat = 44
    var sport: LabSport = .nba
    var body: some View {
        Group {
            if let team = sport.team(teamID) {
                Image(team.logoAssetName)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(sport.rawValue)
                    .font(.system(size: size * 0.27, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color(hubHex: "#334155").gradient, in: RoundedRectangle(cornerRadius: size * 0.3))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.3).stroke(.white.opacity(0.22), lineWidth: 1))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

nonisolated enum NBAPage: String, CaseIterable, Identifiable {
    case today, stats, standings, fantasy, news, social, games
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "Home"
        case .games: "Games"
        case .standings: "Standings"
        case .stats: "Stats"
        case .fantasy: "Fantasy"
        case .news: "News"
        case .social: "Social"
        }
    }
    var icon: String {
        switch self {
        case .today: "house.fill"
        case .games: "calendar"
        case .standings: "list.number"
        case .stats: "chart.bar.xaxis"
        case .fantasy: "trophy"
        case .news: "newspaper"
        case .social: "bubble.left.and.bubble.right"
        }
    }
    static let preferenceKey = "lab.nba.pageOrder"
    static var defaultOrder: String { allCases.map(\.rawValue).joined(separator: ",") }
    static func available(for sport: LabSport) -> [NBAPage] {
        sport == .nfl ? [.today, .standings, .stats, .fantasy, .news, .social, .games] : allCases.filter { $0 != .fantasy }
    }
    static func ordered(from stored: String, sport: LabSport = .nba) -> [NBAPage] {
        available(for: sport)
    }
}

struct NBAPageOrderSettings: View {
    let sport: LabSport
    @Binding var teamID: String
    var selectFavorite: ((NBATeam) -> Void)? = nil
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @Environment(\.dismiss) private var dismiss
    @State private var showingAbout = false
    @State private var showingTeams = false
    @State private var showingPaywall = false
    private var subscriptions: HubBallSubscriptionStore { .shared }
    private var moderation: HubBallSocialModeration { .shared }
    init(teamID: Binding<String>, sport: LabSport = .nba, selectFavorite: ((NBATeam) -> Void)? = nil) {
        self._teamID = teamID
        self.sport = sport
        self.selectFavorite = selectFavorite
    }

    private var favoriteTeams: [NBATeam] {
        LabSport.leagueBarOrder.flatMap { league in
            league.teams
                .filter { LabFavorites.contains($0, stored: favorites) }
                .sorted { $0.fullName < $1.fullName }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section(subscriptions.isPro ? "Current Team" : "My Team (Free)") {
                    Button { showingTeams = true } label: {
                        HStack(spacing: 12) {
                            LabTeamLogo(teamID: teamID, size: 32, sport: sport)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(subscriptions.isPro ? "Switch \(sport.rawValue) team" : "Change My Team")
                                    .foregroundStyle(HubBallTheme.textPrimary)
                                Text(sport.team(teamID)?.fullName ?? sport.rawValue)
                                    .font(.caption)
                                    .foregroundStyle(HubBallTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HubBallTheme.textTertiary)
                        }
                    }.accessibilityIdentifier("\(sport.key).settingsTeam")
                }

                if subscriptions.isPro && !favoriteTeams.isEmpty {
                    Section("My Favorite Teams") {
                        ForEach(favoriteTeams, id: \.logoAssetName) { fav in
                            HStack(spacing: 12) {
                                Button {
                                    selectFavorite?(fav)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        LabTeamLogo(teamID: fav.id, size: 28, sport: fav.sport)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(fav.fullName)
                                                .foregroundStyle(HubBallTheme.textPrimary)
                                            Text(fav.sport.rawValue)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(HubBallTheme.textTertiary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                LabFavoriteButton(team: fav)
                            }
                        }
                    }
                }

                Section("Hub Ball Pro") {
                    Button { showingPaywall = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: subscriptions.isPro ? "checkmark.seal.fill" : "sparkles")
                                .font(.title3)
                                .foregroundStyle(subscriptions.isPro ? HubBallTheme.winText : HubBallTheme.accentBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(subscriptions.isPro ? "Hub Ball Pro Active" : "Upgrade to Hub Ball Pro")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(HubBallTheme.textPrimary)
                                Text(subscriptions.isPro
                                     ? "All 4 leagues, league stats, news, social & Fantasy unlocked"
                                     : "All 4 leagues, league stats, news, social & Fantasy")
                                    .font(.caption)
                                    .foregroundStyle(HubBallTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HubBallTheme.textTertiary)
                        }
                    }
                    .accessibilityIdentifier("hub.settings.pro")

                    Button {
                        Task { await subscriptions.restorePurchases() }
                    } label: {
                        HStack {
                            Text("Restore Purchases")
                            Spacer()
                            if subscriptions.isPurchasing {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(subscriptions.isPurchasing)
                    .accessibilityIdentifier("hub.settings.restorePurchases")

                    if let status = subscriptions.statusMessage {
                        Text(status)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(HubBallTheme.winText)
                            .accessibilityIdentifier("hub.settings.subscriptionStatus")
                    }
                    if let error = subscriptions.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(AppColor.amber)
                            .accessibilityIdentifier("hub.settings.subscriptionError")
                    }

                    if subscriptions.isPro {
                        Link(destination: HubBallSubscriptionPolicy.manageSubscriptionsURL) {
                            Label("Manage Subscription", systemImage: "creditcard")
                        }
                    }
                }

                if moderation.moderatedCount > 0 {
                    Section("Social Moderation") {
                        Button("Reset Hidden Posts & Muted Authors (\(moderation.moderatedCount))") {
                            moderation.clearAll()
                        }
                        .foregroundStyle(HubBallTheme.accentBlue)
                    }
                }

                Section("Hub Ball") {
                    Button { showingAbout = true } label: {
                        Label("About Hub Ball", systemImage: "info.circle")
                    }.accessibilityIdentifier("lab.about")
                    Link(destination: HubBallSubscriptionPolicy.privacyURL) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    Link(destination: HubBallSubscriptionPolicy.termsURL) {
                        Label("Terms of Use (EULA)", systemImage: "doc.text")
                    }
                    Link(destination: HubBallSubscriptionPolicy.supportURL) {
                        Label("Support & Feedback", systemImage: "envelope")
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(HubBallTheme.accentBlue)
            .sheet(isPresented: $showingTeams) {
                if subscriptions.isPro {
                    NBATeamPicker(sport: sport, selected: $teamID)
                } else {
                    HubFreeTeamSwitcher(currentSport: sport, currentTeamID: teamID) { choice in
                        selectFavorite?(choice)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingPaywall) { HubBallPaywallView() }
            .sheet(isPresented: $showingAbout) {
                NavigationStack {
                    NBALabAboutView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingAbout = false }
                            }
                        }
                }.tint(HubBallTheme.accentBlue)
            }
    }
}

struct LabTopFiveFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}

struct NBAHomeShell: View {
    let session: NBASession
    @Binding var teamID: String
    @Binding var page: String
    @State private var reportedPage: String?
    @State private var selectedGame: NBAGame?
    @State private var topFiveFrame: CGRect = .null
    @AppStorage(NBAPage.preferenceKey) private var storedPageOrder = NBAPage.defaultOrder
    @Environment(\.dynamicTypeSize) private var typeSize
    private var subscriptions: HubBallSubscriptionStore { .shared }
    init(session: NBASession, teamID: Binding<String>, page: Binding<String>) {
        self.session = session
        self._teamID = teamID
        self._page = page
        self._storedPageOrder = AppStorage(wrappedValue: NBAPage.defaultOrder, "lab.\(session.sport.key).pageOrder")
    }
    private var pages: [NBAPage] { NBAPage.ordered(from: storedPageOrder, sport: session.sport) }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                Menu {
                    ForEach(pages) { item in
                        Button(item.title, systemImage: item.icon) { page = item.rawValue }
                            .accessibilityIdentifier("\(session.sport.key).page.\(item.rawValue)")
                    }
                } label: {
                    HStack {
                        Text(pages.first { $0.rawValue == page }?.title ?? "Home").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 16))
                    }.padding(12).foregroundStyle(AppColor.amber)
                }.padding(.horizontal, 16).accessibilityIdentifier("\(session.sport.key).pageMenu")
                    .modifier(LabPageNavigationHeight())
            } else if session.sport == .nfl {
                HStack(spacing: 0) {
                    ForEach(pages) { item in phoneTab(item, inGrid: true) }
                }
                .padding(.horizontal, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("nfl.pages")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 22) {
                        ForEach(pages) { item in phoneTab(item, inGrid: false) }
                    }.padding(.horizontal, 16)
                }
                .modifier(LabPageNavigationHeight())
                .accessibilityIdentifier("\(session.sport.key).pages")
            }
            }
            GeometryReader { geometry in
            let topInset: CGFloat = page == "today" ? 12 : 8
            if page == "news" {
                if subscriptions.isPro {
                    NBANewsView(session: session, teamID: $teamID) { offset in
                        guard let index = pages.firstIndex(where: { $0.rawValue == page }),
                              pages.indices.contains(index + offset) else { return }
                        withAnimation(.easeOut(duration: 0.2)) { page = pages[index + offset].rawValue }
                    }
                        .padding(.horizontal, 16)
                        .padding(.top, topInset)
                        .padding(.bottom, 8)
                        .frame(maxWidth: 900).frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        HubBallProGateView(
                            icon: "newspaper.fill",
                            title: "Curated Local & National News",
                            subtitle: "Read beat writers and national coverage for every team without leaving Hub Ball.",
                            highlights: [
                                "Local beat newspapers & national headlines",
                                "All 124 teams across MLB, NHL, NBA & NFL",
                                "Live Bluesky social feeds, league stats & NFL Fantasy"
                            ]
                        )
                        .padding(.horizontal, 16)
                    }
                }
            } else if page == "social" {
                if subscriptions.isPro {
                    NBASocialView(session: session, teamID: $teamID)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: 900).frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        HubBallProGateView(
                            icon: "bubble.left.and.bubble.right.fill",
                            title: "Live Team Social Feeds",
                            subtitle: "Follow real-time Bluesky conversation (Recent & Most Liked) and curated team feeds on X.",
                            highlights: [
                                "Live Bluesky posts filtered for each team",
                                "One-tap access to curated Hub Ball feeds on X",
                                "All 4 leagues, league stats, news & NFL Fantasy"
                            ]
                        )
                        .padding(.horizontal, 16)
                    }
                }
            } else if page == "fantasy" && !subscriptions.isPro {
                ScrollView {
                    HubBallProGateView(
                        icon: "trophy.fill",
                        title: "NFL Fantasy Scoring",
                        subtitle: "Track live and season-long NFL Fantasy leaders with PPR, Half-PPR, and Standard scoring.",
                        highlights: [
                            "Live in-game Fantasy scoring estimates",
                            "Weekly & full-season position leaderboards",
                            "All 4 leagues, league stats, news & social"
                        ]
                    )
                    .padding(.horizontal, 16)
                }
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: page == "today" ? 8 : ["standings", "games", "stats"].contains(page) ? 10 : 22) {
                    switch page {
                    case "today": NBATodayView(session: session, teamID: $teamID, availableHeight: max(0, geometry.size.height - 28), open: { selectedGame = $0 }, navigate: { page = $0 })
                    case "games": NBAGamesView(session: session, teamID: $teamID, open: { selectedGame = $0 }, availableHeight: max(0, geometry.size.height - 24))
                    case "standings": NBAStandingsView(session: session, availableHeight: max(0, geometry.size.height - (session.sport == .nfl ? 8 : 24)))
                    case "stats":
                        LabLeadersView(session: session, teamID: $teamID)
                    case "fantasy": NFLFantasyView(session: session, teamID: $teamID)
                    default:
                        LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "social", showsScopes: false)
                        TeamXLink(team: session.team)
                    }
                    if !(page == "social" && NBASocial.opensTeamOnX) && page != "games" && !(page == "standings" && session.sport == .nfl) && (page != "today" || session.usesBDL) {
                        Text(["news", "social"].contains(page) ? "News and social · separate sources" : session.usesBDL ? "\(session.sport.rawValue) data · BALLDONTLIE" : "\(session.sport.rawValue) data · ESPN")
                            .font(.caption2).foregroundStyle(AppColor.boneMuted)
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 8)
                    }
                }
                .padding(.horizontal, page == "today" ? 12 : 16)
                .padding(.top, topInset)
                .padding(.bottom, page == "standings" && session.sport == .nfl ? 0 : 16)
                .frame(maxWidth: 900).frame(maxWidth: .infinity)
                .frame(minHeight: page == "today" ? geometry.size.height : 0, alignment: .top)
            }.refreshable { await session.refresh(page) }
                .accessibilityIdentifier("\(session.sport.key).pageScroll")
                .id("scroll-\(page)")
                .onPreferenceChange(LabTopFiveFrameKey.self) { topFiveFrame = $0 }

            }
            }
                .simultaneousGesture(DragGesture(minimumDistance: 20, coordinateSpace: .global).onEnded { value in
                    guard !(page == "today" && topFiveFrame.contains(value.startLocation)),
                          page != "stats", page != "fantasy",
                          page != "news",
                          !(page == "social" && typeSize.isAccessibilitySize),
                          !(page == "games" && typeSize.isAccessibilitySize),
                          abs(value.translation.width) >= 64,
                          abs(value.translation.width) > abs(value.translation.height) * 1.35,
                          let index = pages.firstIndex(where: { $0.rawValue == page }) else { return }
                    let next = index + (value.translation.width < 0 ? 1 : -1)
                    guard pages.indices.contains(next) else { return }
                    withAnimation(.easeOut(duration: 0.2)) { page = pages[next].rawValue }
                })
        }
        .onAppear { reportVisiblePage(page) }
        .onDisappear { reportVisiblePage(nil) }
        .onChange(of: page) { _, new in
            if reportedPage != nil || !subscriptions.isPro { reportVisiblePage(new) }
        }
        .onChange(of: subscriptions.isPro) { _, _ in
            reportVisiblePage(page)
        }
        .sheet(item: $selectedGame) { game in
            NBABoxView(session: session, game: game)
                .environment(\.labSelectTeam, selectTeam)
        }
        .environment(\.labSelectTeam, selectTeam)
    }
    private func phoneTab(_ item: NBAPage, inGrid: Bool) -> some View {
        let selected = page == item.rawValue
        return Button { page = item.rawValue } label: {
            Group {
                switch item {
                case .today: Image(systemName: "house.fill").font(.system(size: 24))
                case .games: Image(systemName: "calendar").font(.system(size: 24, weight: .semibold))
                case .social:
                    Image(systemName: selected ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                        .font(.system(size: 21, weight: .semibold))
                default: Text(inGrid && item == .standings ? "Stand." : item.title)
                    .lineLimit(1).minimumScaleFactor(inGrid ? 0.75 : 1)
                }
            }
            .font(inGrid ? .system(size: 13, weight: selected ? .bold : .medium)
                  : selected ? .headline.weight(.bold) : .subheadline.weight(.medium))
            .foregroundStyle(selected ? AppColor.bone : AppColor.boneMuted)
            .fixedSize(horizontal: !inGrid, vertical: false)
            .frame(minWidth: inGrid ? 0 : nil, maxWidth: inGrid ? .infinity : nil, minHeight: 44)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if selected { Rectangle().fill(AppColor.amber).frame(height: 2) }
            }
        }
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("\(session.sport.key).tab.\(item.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func selectTeam(_ sport: LabSport, _ id: String) {
        guard sport == session.sport, sport.team(id) != nil else { return }
        if !subscriptions.isPro && id != session.team.id {
            subscriptions.presentingPaywall = true
            return
        }
        selectedGame = nil
        page = "today"
        teamID = id
    }
    private func reportVisiblePage(_ new: String?) {
        let effective = (new.map { HubBallSubscriptionPolicy.isPageProOnly(rawValue: $0) } == true && !subscriptions.isPro) ? nil : new
        guard reportedPage != effective else { return }
        // The shared page can change before this team/sport shell disappears.
        // Clear the page this shell actually registered, not the new selection.
        if let old = reportedPage { session.visible(old, false) }
        reportedPage = effective
        if let effective { session.visible(effective, true) }
    }

}

struct NBASectionStatus<T: Codable & Sendable>: View {
    let section: NBASection<T>
    var body: some View {
        if section.loading && section.value == nil {
            HStack { ProgressView(); Text("Getting the latest…").font(.subheadline) }.padding(.vertical, 18)
        }
        if let error = section.error {
            Label(error, systemImage: "arrow.clockwise.circle").font(.caption).foregroundStyle(AppColor.amber)
        }
        if section.validity?.sport == nil, let message = section.validityMessage {
            Label(message, systemImage: "clock").font(.caption).foregroundStyle(AppColor.amber)
        }
    }
}

extension View {
    func nbaPanel() -> some View {
        self.cardStyle()
    }
}
struct NBAHeading: View {
    let eyebrow: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow.uppercased()).font(.caption.weight(.bold)).tracking(2).foregroundStyle(AppColor.amber)
            Text(title).font(AppFont.displayLarge)
        }
    }
}
