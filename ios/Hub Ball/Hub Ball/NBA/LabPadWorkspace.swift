import SwiftUI

/// The tablet presentation. Session ownership and refresh scheduling
/// remain in NBALabRoot; the iPhone presentation never enters this view.
struct LabPadWorkspace: View {
    let session: NBASession
    @Binding var sport: String
    @Binding var teamID: String
    @Binding var page: String
    @Binding var showingMyTeams: Bool
    let myTeamsStore: MyTeamsStore
    let showSettings: () -> Void
    let selectFavorite: (NBATeam) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @State private var columns = NavigationSplitViewVisibility.detailOnly
    @State private var compactColumn = NavigationSplitViewColumn.detail
    @State private var isLandscape = false
    @State private var selectedGame: NBAGame?
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var reportedSession: NBASession?
    @State private var reportedPage: String?
    private var subscriptions: HubBallSubscriptionStore { .shared }
    private var palette: LabPadPalette { LabPadPalette() }
    private var title: String { page == "games" ? "Calendar" : NBAPage(rawValue: page)?.title ?? "Home" }
    private var usesSectionBar: Bool { !isLandscape || columns == .detailOnly }
    private var savedTeams: [NBATeam] {
        LabSport.allCases.flatMap(\.teams).filter { LabFavorites.contains($0, stored: favorites) }
            .sorted { $0.fullName < $1.fullName }
    }
    private var observed: Date? {
        switch page {
        case "stats": session.teamLeaders.updated
        case "fantasy": session.fantasy.updated
        case "standings": session.standings.updated
        case "news": session.news.updated
        case "social": session.social.updated
        default: session.schedule.updated
        }
    }

    var body: some View {
        GeometryReader { window in
            VStack(spacing: 0) {
                leagueBar(width: window.size.width)
                if showingMyTeams {
                    MyTeamsView(store: myTeamsStore) { choice in
                        showingMyTeams = false
                        selectFavorite(choice)
                    }
                } else {
                    navigation(viewport: window.size)
                }
            }
            .background { TeamAmbientBackground(team: session.team, viewport: window.size) }
            .coordinateSpace(name: "hubPadWindow")
            .tint(palette.accent)
            .foregroundStyle(palette.ink)
            .font(.body)
            .background { LabPadSceneOrientation(isLandscape: $isLandscape) }
            .onChange(of: isLandscape && window.size.width >= 1170 && !typeSize.usesExpandedReadingLayout,
                      initial: true) { _, prefersSidebar in
                columns = prefersSidebar ? .all : .detailOnly
            }
            .onAppear { reportVisibility() }
            .onChange(of: page) { _, _ in
                selectedPlayer = nil
                selectedGame = nil
                reportVisibility()
            }
            .onChange(of: session.team) { _, _ in
                selectedPlayer = nil; selectedGame = nil
                reportVisibility()
            }
            .onChange(of: subscriptions.isPro) { _, _ in
                reportVisibility()
            }
            .onDisappear { clearVisibility() }
            .sheet(item: $selectedGame) { game in
                NBABoxView(session: session, game: game)
                    .environment(\.labSelectTeam, selectTeam)
                    .presentationDetents([.large])
            }
            .environment(\.labSelectTeam, selectTeam)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.workspace")
    }

    @ViewBuilder private func navigation(viewport: CGSize) -> some View {
        if isLandscape {
            NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
                sidebar.navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
            } detail: {
                detail(viewport: viewport)
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            detail(viewport: viewport)
        }
    }

    private func detail(viewport: CGSize) -> some View {
        NavigationStack {
            GeometryReader { geometry in
                let standardInset: CGFloat = geometry.size.width < 540 ? 14 : geometry.size.width < 760 ? 22 : 32
                let inset = page == "today" && geometry.size.width >= 760
                    ? min(standardInset, max(16, (geometry.size.width - 760) / 6)) : standardInset
                let width = max(0, min(1120, geometry.size.width - inset * 2))
                VStack(spacing: 0) {
                    if usesSectionBar {
                        sectionBar(width: geometry.size.width, canShowSidebar: isLandscape && viewport.width >= 1170)
                    }
                    let picker = LabPadTeamPicker(team: session.team, teamID: $teamID, availableSize: geometry.size)
                    if page == "social" {
                        if subscriptions.isPro {
                            LabPadSocial(session: session, width: width, teamPicker: picker)
                                .id(session.team.logoAssetName)
                                .frame(maxWidth: width)
                                .padding(.horizontal, inset)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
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
                                .padding(.horizontal, inset)
                                .padding(.top, 24)
                            }
                        }
                    } else if page == "news" {
                        if subscriptions.isPro {
                            LabPadNews(session: session, width: width, teamPicker: picker)
                                .id(session.team.logoAssetName)
                                .frame(maxWidth: width)
                                .padding(.horizontal, inset)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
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
                                .padding(.horizontal, inset)
                                .padding(.top, 24)
                            }
                        }
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if page != "today" && page != "standings" && page != "fantasy" { picker }
                                pageContent(width: width, height: geometry.size.height, teamPicker: picker)
                            }
                                .id(session.team.logoAssetName)
                                .frame(maxWidth: width, alignment: .leading)
                                .padding(.horizontal, inset)
                                .padding(.top, ["today", "standings"].contains(page) ? 10 : (geometry.size.width < 540 ? 14 : 22))
                                .padding(.bottom, 30)
                                .frame(maxWidth: .infinity, alignment: .top)
                        }
                        .refreshable { await refreshPage() }
                        .id(page)
                        .accessibilityIdentifier("lab.pad.content")
                    }
                }
                .background { TeamAmbientBackground(team: session.team, viewport: viewport) }
                .monospacedDigit()
                .environment(\.hubContentWidth, width)
            }
            .navigationTitle(usesSectionBar || page == "today" ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(usesSectionBar || page == "today" ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(palette.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .inspector(isPresented: Binding(get: { selectedPlayer != nil }, set: { if !$0 { selectedPlayer = nil } })) {
            if let selectedPlayer {
                LabPlayerProfileView(selection: selectedPlayer, session: session)
                    .inspectorColumnWidth(min: 320, ideal: 400, max: 520)
            }
        }
    }

    private func leagueBar(width: CGFloat) -> some View {
        let compactBar = width < 820
        let layout = width < 560 || typeSize.usesExpandedReadingLayout
            ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: compactBar ? 6 : 10))
        return HStack(spacing: width < 560 ? 6 : (compactBar ? 8 : 10)) {
            Button {
                showingMyTeams.toggle()
            } label: {
                layout {
                    Image(systemName: showingMyTeams ? "star.fill" : "star")
                        .font(.system(size: compactBar ? 18 : 22, weight: .bold))
                        .foregroundStyle(showingMyTeams ? HubBallTheme.accentBlue : palette.secondary)
                        .frame(width: compactBar ? 24 : 34, height: compactBar ? 24 : 34)
                    Text("My Teams")
                        .font(.subheadline.bold())
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(showingMyTeams ? palette.ink : palette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, compactBar ? 6 : 10)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(.white.opacity(showingMyTeams ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(showingMyTeams ? HubBallTheme.accentBlue.opacity(0.65) : .white.opacity(0.10))
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My Teams")
            .accessibilityAddTraits(showingMyTeams ? .isSelected : [])
            .accessibilityIdentifier("hub.pad.sport.myTeams")

            ForEach(LabSport.leagueBarOrder, id: \.self) { league in
                let selected = !showingMyTeams && session.sport == league
                let isAllowed = HubBallSubscriptionPolicy.canAccessLeague(league, activeLeague: session.sport, isPro: subscriptions.isPro)
                Button {
                    if !isAllowed {
                        subscriptions.presentingPaywall = true
                        return
                    }
                    showingMyTeams = false
                    guard sport != league.rawValue else { return }
                    page = "today"
                    sport = league.rawValue
                } label: {
                    layout {
                        Group {
                            if league == .nhl { LabHockeyPuck() }
                            else { Text(league.emoji).font(.system(size: 32)) }
                        }
                        .frame(width: 38, height: 38)
                        .accessibilityHidden(true)

                        HStack(spacing: 4) {
                            Text(league.rawValue)
                                .font(.subheadline.bold())
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(selected ? palette.ink : palette.secondary)
                            if !isAllowed {
                                Image(systemName: "lock.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(HubBallTheme.textTertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .opacity(isAllowed ? 1 : 0.72)
                    .background(.white.opacity(selected ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.white.opacity(selected ? 0.22 : 0.10))
                            .allowsHitTesting(false)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isAllowed ? league.rawValue : "\(league.rawValue), Hub Ball Pro")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("lab.pad.sport.\(league.key)")
            }

            if showingMyTeams {
                Button(action: showSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .frame(width: 48, height: 54)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.white.opacity(0.10))
                                .allowsHitTesting(false)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("hub.pad.myTeams.settings")
            }
        }
        .padding(.horizontal, barInset(width))
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true) }
    }

    private func barInset(_ width: CGFloat) -> CGFloat { width < 560 ? 14 : 24 }

    private var sidebar: some View {
        List {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("HUB")
                Text("BALL").foregroundStyle(palette.accent)
            }
            .font(.custom("BarlowCondensed-SemiBold", size: 36, relativeTo: .largeTitle))
            .padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hub Ball")
            .listRowBackground(Color.clear)

            Section("\(session.team.name) · \(session.sport.rawValue)") {
                ForEach(NBAPage.available(for: session.sport)) { item in
                    Button {
                        page = item.rawValue
                        compactColumn = .detail
                    } label: {
                        Label(item == .games ? "Calendar" : item.title, systemImage: item == .stats ? "chart.bar.fill" : item.icon)
                            .fontWeight(page == item.rawValue ? .semibold : .regular)
                            .foregroundStyle(page == item.rawValue ? palette.accent : palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(page == item.rawValue ? palette.accent.opacity(0.13) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
                    .accessibilityAddTraits(page == item.rawValue ? .isSelected : [])
                    .accessibilityIdentifier("\(session.sport.key).pad.tab.\(item.rawValue)")
                }
            }
            if subscriptions.isPro && !savedTeams.isEmpty {
                Section("My teams") {
                    ForEach(savedTeams, id: \.logoAssetName) { choice in
                        Button { selectFavorite(choice) } label: {
                            HStack {
                                Image(choice.logoAssetName).resizable().scaledToFit().frame(width: 26, height: 26)
                                Text(choice.name)
                                Spacer(minLength: 0)
                                Text(choice.sport.rawValue).font(.caption).foregroundStyle(palette.secondary)
                            }.padding(.vertical, 5)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("lab.pad.sidebar")
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(palette.sidebar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !usesSectionBar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    workspaceActions(usesCustomBar: false)
                }
            }
        }
    }

    private func sectionBar(width: CGFloat, canShowSidebar: Bool) -> some View {
        HStack(spacing: width < 560 ? 6 : 12) {
            compactNavigation.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                if canShowSidebar {
                    Button {
                        columns = .all
                    } label: {
                        Image(systemName: "sidebar.left").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Show Sidebar")
                }
                workspaceActions(usesCustomBar: true)
            }
            .fixedSize(horizontal: true, vertical: false)
            .buttonStyle(.plain)
            .background(palette.panel, in: Capsule())
        }
        .padding(.horizontal, barInset(width))
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true) }
    }

    @ViewBuilder private var compactNavigation: some View {
        if typeSize.usesExpandedReadingLayout {
            sectionMenu
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(NBAPage.available(for: session.sport)) { item in
                        sectionButton(item)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                sectionMenu
            }
        }
    }
    private var sectionMenu: some View {
        Menu {
            ForEach(NBAPage.available(for: session.sport)) { item in
                Button(item == .games ? "Calendar" : item.title, systemImage: item == .stats ? "chart.bar.fill" : item.icon) { page = item.rawValue }
                    .accessibilityAddTraits(page == item.rawValue ? .isSelected : [])
            }
        } label: {
            HStack { Text(title); Spacer(); Image(systemName: "chevron.up.chevron.down") }
                .font(.headline).padding(.horizontal, 14).frame(minHeight: 44)
                .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
        }
            .accessibilityIdentifier("lab.pad.sectionMenu")
    }
    private func sectionButton(_ item: NBAPage) -> some View {
        Button { page = item.rawValue } label: {
            Label(item == .games ? "Calendar" : item.title, systemImage: item == .stats ? "chart.bar.fill" : item.icon)
                .font(.subheadline.weight(page == item.rawValue ? .semibold : .regular))
                .symbolRenderingMode(.hierarchical)
                .fixedSize().padding(.horizontal, session.sport == .nfl ? 7 : 12).frame(minHeight: 44)
                .foregroundStyle(page == item.rawValue ? palette.ink : palette.secondary)
                .background(page == item.rawValue ? Color.white.opacity(0.14) : .clear, in: Capsule())
        }.buttonStyle(.plain)
            .accessibilityLabel(item == .games ? "Calendar" : item.title)
            .accessibilityAddTraits(page == item.rawValue ? .isSelected : [])
            .accessibilityIdentifier("\(session.sport.key).pad.tab.\(item.rawValue)")
    }

    @ViewBuilder private func workspaceActions(usesCustomBar: Bool) -> some View {
        let minimum: CGFloat? = usesCustomBar ? 44 : nil
        Button { Task { await refreshPage() } } label: {
            Image(systemName: "arrow.clockwise").frame(minWidth: minimum, minHeight: minimum).contentShape(Rectangle())
        }.accessibilityLabel("Refresh")
            .accessibilityIdentifier("lab.pad.refresh")
            .accessibilityValue(observed.map { "Last available update \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
            .keyboardShortcut("r", modifiers: .command)
        Button(action: showSettings) {
            Image(systemName: "gearshape").frame(minWidth: minimum, minHeight: minimum).contentShape(Rectangle())
        }.accessibilityLabel("Settings").accessibilityIdentifier("\(session.sport.key).pad.settings")
    }

    @ViewBuilder private func pageContent(width: CGFloat, height: CGFloat, teamPicker: LabPadTeamPicker) -> some View {
        switch page {
        case "today": LabPadHome(session: session, width: width, teamPicker: teamPicker,
                                 openGame: { selectedGame = $0 }, openPlayer: { selectedPlayer = $0 }, navigate: { page = $0 })
        case "stats": LabPadStats(session: session, width: width, openPlayer: { selectedPlayer = $0 })
        case "fantasy":
            if subscriptions.isPro {
                NFLFantasyView(session: session, teamID: $teamID, tabletSize: CGSize(width: width, height: height))
            } else {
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
            }
        case "standings": LabPadStandings(session: session, width: width, teamPicker: teamPicker)
        case "games": LabPadCalendar(session: session, width: width, height: height, open: { selectedGame = $0 })
        case "news": LabPadNews(session: session, width: width, teamPicker: teamPicker)
        default: TeamXLink(team: session.team)
        }
    }
    private func selectTeam(_ sport: LabSport, _ id: String) {
        guard sport == session.sport, sport.team(id) != nil else { return }
        if !subscriptions.isPro && id != session.team.id {
            subscriptions.presentingPaywall = true
            return
        }
        selectedGame = nil; selectedPlayer = nil
        page = "today"; teamID = id
    }
    private func clearVisibility() {
        if let reportedPage { reportedSession?.visible(reportedPage, false) }
        if reportedPage == "today" { reportedSession?.visible("home-reading", false) }
        reportedPage = nil; reportedSession = nil
    }
    private func reportVisibility() {
        let gated = HubBallSubscriptionPolicy.isPageProOnly(rawValue: page) && !subscriptions.isPro
        if gated {
            clearVisibility()
            return
        }
        guard reportedSession !== session || reportedPage != page else { return }
        clearVisibility()
        reportedSession = session; reportedPage = page
        session.visible(page, true)
        if page == "today" && subscriptions.isPro { session.visible("home-reading", true) }
    }

    private func refreshPage() async {
        let page = page
        async let current: Void = session.refresh(page)
        if page == "today" { await session.refresh("home-reading") }
        await current
    }
}

// Use the hosting scene's orientation even when the keyboard or a resized window
// makes the available content wider than it is tall.
private struct LabPadSceneOrientation: UIViewRepresentable {
    @Binding var isLandscape: Bool

    func makeUIView(context: Context) -> OrientationView {
        let view = OrientationView()
        view.isUserInteractionEnabled = false
        view.onChange = { isLandscape = $0 }
        return view
    }

    func updateUIView(_ view: OrientationView, context: Context) {}

    final class OrientationView: UIView {
        var onChange: ((Bool) -> Void)?
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observation = window?.windowScene?.observe(\.effectiveGeometry, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, let scene = self.window?.windowScene else { return }
                    self.onChange?(scene.effectiveGeometry.interfaceOrientation.isLandscape)
                }
            }
        }
    }
}

struct LabPadPalette {
    let background = HubBallTheme.canvasBackground
    let sidebar = HubBallTheme.canvasBackground
    let panel = HubBallTheme.cardTint
    let raised = HubBallTheme.elevatedSurface
    let ink = HubBallTheme.textPrimary
    let secondary = HubBallTheme.textSecondary
    let line = HubBallTheme.subtleDivider
    let accent = HubBallTheme.accentBlue
}

extension View {
    func labPadPanel(padding: CGFloat = 20) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).hubBallGlassCard()
    }

    func labPadHomeHeader() -> some View {
        font(.headline.weight(.semibold))
            .foregroundStyle(HubBallTheme.textPrimary)
            .padding(.horizontal, HubBallTheme.cardPaddingH)
            .padding(.top, HubBallTheme.cardPaddingV)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LabPadSectionStatus<T: Codable & Sendable>: View {
    let section: NBASection<T>
    var body: some View {
        let palette = LabPadPalette()
        if section.loading && section.value == nil { ProgressView("Getting the latest…").padding(.vertical, 12) }
        if let error = section.error { Label(error, systemImage: "arrow.clockwise.circle").font(.callout).foregroundStyle(palette.accent) }
    }
}
