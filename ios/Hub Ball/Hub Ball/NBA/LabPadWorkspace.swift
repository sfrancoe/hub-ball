import SwiftUI

/// The tablet presentation. Session ownership and refresh scheduling
/// remain in NBALabRoot; the iPhone presentation never enters this view.
struct LabPadWorkspace: View {
    let session: NBASession
    @Binding var sport: String
    @Binding var teamID: String
    @Binding var page: String
    let showSettings: () -> Void
    let selectFavorite: (NBATeam) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @State private var columns = NavigationSplitViewVisibility.detailOnly
    @State private var compactColumn = NavigationSplitViewColumn.detail
    @State private var expandedWindow = false
    @State private var showingTeams = false
    @State private var selectedGame: NBAGame?
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var reportedSession: NBASession?
    @State private var reportedPage: String?
    private var palette: LabPadPalette { LabPadPalette() }
    private var title: String { page == "games" ? "Calendar" : NBAPage(rawValue: page)?.title ?? "Home" }
    private var usesSectionBar: Bool { columns == .detailOnly }
    private var savedTeams: [NBATeam] {
        LabSport.allCases.flatMap(\.teams).filter { LabFavorites.contains($0, stored: favorites) }
            .sorted { $0.fullName < $1.fullName }
    }
    private var observed: Date? {
        switch page {
        case "stats": session.teamLeaders.updated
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
                navigation
            }
            .allowsHitTesting(!showingTeams)
            .accessibilityHidden(showingTeams)
            .overlay {
                if showingTeams { teamMenu(in: window.size) }
            }
            .tint(palette.accent)
            .foregroundStyle(palette.ink)
            .font(.body)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1170 } action: { wide in
                guard expandedWindow != wide else { return }
                expandedWindow = wide
                columns = wide && !typeSize.usesExpandedReadingLayout ? .all : .detailOnly
            }
            .onAppear {
                expandedWindow = window.size.width >= 1170
                columns = expandedWindow && !typeSize.usesExpandedReadingLayout ? .all : .detailOnly
                reportVisibility()
            }
            .onChange(of: page) { _, _ in
                showingTeams = false
                selectedPlayer = nil
                selectedGame = nil
                reportVisibility()
            }
            .onChange(of: typeSize) { _, size in
                columns = expandedWindow && !size.usesExpandedReadingLayout ? .all : .detailOnly
            }
            .onChange(of: session.team) { _, _ in
                selectedPlayer = nil; selectedGame = nil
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

    private func teamMenu(in size: CGSize) -> some View {
        ZStack {
            Color.black.opacity(0.34).ignoresSafeArea()
                .onTapGesture { showingTeams = false }
                .accessibilityHidden(true)
            LabPadTeamMenu(sport: session.sport, teamID: session.team.id,
                           width: size.width - 28, availableHeight: size.height - 28,
                           close: { showingTeams = false }, select: { choice in
                showingTeams = false
                teamID = choice
            })
        }
    }

    private var navigation: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
        } detail: {
            NavigationStack {
                GeometryReader { geometry in
                    let standardInset: CGFloat = geometry.size.width < 540 ? 14 : geometry.size.width < 760 ? 22 : 32
                    let inset = page == "today" && geometry.size.width >= 760
                        ? min(standardInset, max(16, (geometry.size.width - 760) / 6)) : standardInset
                    let width = max(0, min(1120, geometry.size.width - inset * 2))
                    VStack(spacing: 0) {
                        if usesSectionBar {
                            sectionBar(width: geometry.size.width)
                        }
                        ScrollView {
                            pageContent(width: width, height: geometry.size.height)
                                .id(session.team.logoAssetName)
                                .frame(maxWidth: width, alignment: .leading)
                                .padding(.horizontal, inset)
                                .padding(.top, page == "today" ? 10 : (geometry.size.width < 540 ? 14 : 22))
                                .padding(.bottom, 30)
                                .frame(maxWidth: .infinity, alignment: .top)
                        }
                        .refreshable { await refreshPage() }
                        .id(page)
                        .accessibilityIdentifier("lab.pad.content")
                    }
                    .background(palette.background)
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
        .navigationSplitViewStyle(.balanced)
    }

    private func leagueBar(width: CGFloat) -> some View {
        let layout = width < 560 || typeSize.usesExpandedReadingLayout
            ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 10))
        return HStack(spacing: width < 560 ? 6 : 10) {
            ForEach(LabSport.leagueBarOrder, id: \.self) { league in
                let selected = session.sport == league
                Button {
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

                        Text(league.rawValue)
                            .font(.subheadline.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(selected ? palette.ink : palette.secondary)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(selected ? palette.raised : palette.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottom) {
                        if selected { Capsule().fill(palette.accent).frame(height: 2).padding(.horizontal, 12) }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(league.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("lab.pad.sport.\(league.key)")
            }
        }
        .padding(.horizontal, barInset(width))
        .padding(.vertical, 8)
        .background(palette.background)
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
                ForEach(NBAPage.allCases) { item in
                    Button {
                        page = item.rawValue
                        compactColumn = .detail
                    } label: {
                        Label(item == .games ? "Calendar" : item.title, systemImage: item.icon)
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
            if !savedTeams.isEmpty {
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

    private func sectionBar(width: CGFloat) -> some View {
        HStack(spacing: width < 560 ? 6 : 12) {
            compactNavigation.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                if expandedWindow {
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
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true) }
    }

    @ViewBuilder private var compactNavigation: some View {
        if typeSize.usesExpandedReadingLayout {
            sectionMenu
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(NBAPage.allCases) { item in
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
            ForEach(NBAPage.allCases) { item in
                Button(item == .games ? "Calendar" : item.title, systemImage: item.icon) { page = item.rawValue }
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
            Label(item == .games ? "Calendar" : item == .social ? "X" : item.title, systemImage: item.icon)
                .font(.subheadline.weight(page == item.rawValue ? .semibold : .regular))
                .fixedSize().padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(page == item.rawValue ? palette.accent : palette.secondary)
                .background(page == item.rawValue ? palette.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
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

    @ViewBuilder private func pageContent(width: CGFloat, height: CGFloat) -> some View {
        switch page {
        case "today": LabPadHome(session: session, width: width, chooseTeam: { showingTeams = true },
                                 openGame: { selectedGame = $0 }, openPlayer: { selectedPlayer = $0 }, navigate: { page = $0 })
        case "stats": LabPadStats(session: session, width: width, openPlayer: { selectedPlayer = $0 })
        case "standings": LabPadStandings(session: session, width: width)
        case "games": LabPadCalendar(session: session, width: width, height: height, open: { selectedGame = $0 })
        case "news": LabPadNews(session: session, width: width)
        default:
            if NBASocial.opensTeamOnX { TeamXLink(team: session.team) }
            else { LabPadSocial(session: session, width: width) }
        }
    }
    private func selectTeam(_ sport: LabSport, _ id: String) {
        guard sport == session.sport, sport.team(id) != nil else { return }
        selectedGame = nil; selectedPlayer = nil
        page = "today"; teamID = id
    }
    private func clearVisibility() {
        if let reportedPage { reportedSession?.visible(reportedPage, false) }
        if reportedPage == "today" { reportedSession?.visible("home-reading", false) }
        reportedPage = nil; reportedSession = nil
    }
    private func reportVisibility() {
        guard reportedSession !== session || reportedPage != page else { return }
        clearVisibility()
        reportedSession = session; reportedPage = page
        session.visible(page, true)
        if page == "today" { session.visible("home-reading", true) }
    }

    private func refreshPage() async {
        let page = page
        async let current: Void = session.refresh(page)
        if page == "today" { await session.refresh("home-reading") }
        await current
    }
}

struct LabPadHomePanelHeader: View {
    let title: String
    let identifier: String
    static let minimumHeight: CGFloat = 33

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .multilineTextAlignment(.center)
                .labPadHomeHeader()
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier)
            Rectangle().fill(LabPadPalette().line).frame(height: 1).accessibilityHidden(true)
        }
    }
}

struct LabPadPalette {
    let background = Color(hubHex: "#0D1723")
    let sidebar = Color(hubHex: "#101C2A")
    let panel = Color(hubHex: "#152333")
    let panelHeader = Color(hubHex: "#304961")
    let raised = Color(hubHex: "#1D3043")
    let ink = AppColor.bone
    let secondary = AppColor.boneDim
    let line = Color(hubHex: "#2B4055")
    let accent = Color(hubHex: "#F4BB6B")
}

private struct LabPadPanel: ViewModifier {
    var padding: CGFloat
    func body(content: Content) -> some View {
        let palette = LabPadPalette()
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.line, lineWidth: 1) }
    }
}
extension View {
    func labPadPanel(padding: CGFloat = 20) -> some View { modifier(LabPadPanel(padding: padding)) }

    func labPadHomeHeader() -> some View {
        let palette = LabPadPalette()
        return font(.headline).foregroundStyle(palette.ink)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: LabPadHomePanelHeader.minimumHeight - 1)
            .background(palette.panelHeader)
    }

    func labPadHomePanel() -> some View {
        let palette = LabPadPalette()
        let border = RoundedRectangle(cornerRadius: 10)
        return background(palette.panel)
            .clipShape(border)
            .overlay { border.strokeBorder(palette.line).allowsHitTesting(false) }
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
