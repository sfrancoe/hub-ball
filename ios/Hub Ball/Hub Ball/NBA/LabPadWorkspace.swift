import SwiftUI

/// The regular Lab's tablet presentation. Session ownership and refresh scheduling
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
    private var savedTeams: [NBATeam] {
        LabSport.allCases.flatMap(\.teams).filter { LabFavorites.contains($0, stored: favorites) }
            .sorted { $0.fullName < $1.fullName }
    }

    var body: some View {
        GeometryReader { window in
            NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
                sidebar
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
            } detail: {
                NavigationStack {
                    GeometryReader { geometry in
                        let inset: CGFloat = geometry.size.width < 600 ? 16 : 28
                        Group {
                            if page == "social" && !NBASocial.opensTeamOnX {
                                VStack(alignment: .leading, spacing: 16) {
                                    compactNavigation
                                    NBASocialView(session: session, teamID: $teamID)
                                }.padding(inset)
                            } else {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 24) {
                                        compactNavigation
                                        pageContent(width: max(0, geometry.size.width - inset * 2))
                                    }
                                    .padding(inset)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                }
                            }
                        }
                        .background(palette.background)
                        .refreshable { await session.refresh(page) }
                        .id(page)
                        .environment(\.hubContentWidth, geometry.size.width)
                        .accessibilityIdentifier("lab.pad.content")
                    }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar { toolbar }
                }
                .inspector(isPresented: Binding(get: { selectedPlayer != nil }, set: { if !$0 { selectedPlayer = nil } })) {
                    if let selectedPlayer {
                        LabPlayerProfileView(selection: selectedPlayer, session: session)
                            .inspectorColumnWidth(min: 320, ideal: 400, max: 520)
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
            .tint(palette.accent)
            .foregroundStyle(palette.ink)
            .font(.body)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1180 } action: { wide in
                guard expandedWindow != wide else { return }
                expandedWindow = wide
                columns = wide && !typeSize.usesExpandedReadingLayout ? .all : .detailOnly
            }
            .onAppear {
                expandedWindow = window.size.width >= 1180
                columns = expandedWindow && !typeSize.usesExpandedReadingLayout ? .all : .detailOnly
                reportVisibility()
            }
            .onChange(of: page) { _, _ in selectedPlayer = nil; reportVisibility() }
            .onChange(of: typeSize) { _, size in
                columns = expandedWindow && !size.usesExpandedReadingLayout ? .all : .detailOnly
            }
            .onChange(of: session.team) { _, _ in
                selectedPlayer = nil; selectedGame = nil
                reportVisibility()
            }
            .onDisappear { clearVisibility() }
            .sheet(isPresented: $showingTeams) { NBATeamPicker(sport: session.sport, selected: $teamID) }
            .sheet(item: $selectedGame) { game in
                NBABoxView(session: session, game: game).environment(\.labSelectTeam, selectTeam)
            }
            .environment(\.labSelectTeam, selectTeam)
        }
        .accessibilityIdentifier("lab.pad.workspace")
    }

    private var sidebar: some View {
        List {
            Section {
                Picker("Sport", selection: $sport) {
                    ForEach(LabSport.allCases, id: \.self) { Text("\($0.emoji) \($0.rawValue)").tag($0.rawValue) }
                }
                .accessibilityIdentifier("lab.pad.sport")
            } header: { Text("Your league") }
            Section("Explore") {
                ForEach(NBAPage.allCases) { item in
                    Button {
                        page = item.rawValue
                        compactColumn = .detail
                    } label: {
                        Label(item == .games ? "Calendar" : item.title, systemImage: item.icon)
                            .fontWeight(page == item.rawValue ? .semibold : .regular)
                            .foregroundStyle(page == item.rawValue ? palette.accent : palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    }
                    .listRowBackground(page == item.rawValue ? palette.accent.opacity(0.13) : .clear)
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
            Section {
                Button(action: showSettings) { Label("Settings", systemImage: "gearshape") }
                    .accessibilityIdentifier("\(session.sport.key).pad.settings")
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(palette.sidebar)
        #if HUB_FOUR_SPORTS
        .navigationTitle("Hub Ball")
        #else
        .navigationTitle("Hub Ball Lab")
        #endif
    }

    @ViewBuilder private var compactNavigation: some View {
        if typeSize.usesExpandedReadingLayout {
            sectionMenu
        } else if !expandedWindow {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    ForEach(NBAPage.allCases) { item in
                        sectionButton(item)
                    }
                }
                sectionMenu
            }
        }
    }
    private var sectionMenu: some View {
        Menu {
            ForEach(NBAPage.allCases) { item in
                Button(item == .games ? "Calendar" : item.title, systemImage: item.icon) { page = item.rawValue }
            }
        } label: { Label(title, systemImage: "chevron.up.chevron.down").frame(minHeight: 44) }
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
            .accessibilityAddTraits(page == item.rawValue ? .isSelected : [])
            .accessibilityIdentifier("\(session.sport.key).pad.tab.\(item.rawValue)")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                ForEach(LabSport.allCases, id: \.self) { value in
                    Button("\(value.emoji) \(value.rawValue)") { sport = value.rawValue }
                        .accessibilityIdentifier("lab.pad.sport.\(value.key)")
                }
            } label: { Text(session.sport.rawValue).font(.subheadline.weight(.semibold)) }
                .accessibilityLabel("Change sport").accessibilityIdentifier("lab.pad.sportMenu")
            Button { showingTeams = true } label: {
                HStack(spacing: 7) {
                    Image(session.team.logoAssetName).resizable().scaledToFit().frame(width: 25, height: 25)
                    Text(session.team.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }.accessibilityLabel("Switch team").accessibilityValue(session.team.fullName)
                .accessibilityIdentifier("lab.pad.chooseTeam")
            Button { Task { await session.refresh(page) } } label: { Image(systemName: "arrow.clockwise") }
                .accessibilityLabel("Refresh").keyboardShortcut("r", modifiers: .command)
            Button(action: showSettings) { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
        }
    }

    @ViewBuilder private func pageContent(width: CGFloat) -> some View {
        switch page {
        case "today": LabPadHome(session: session, width: width, openGame: { selectedGame = $0 }, openPlayer: { selectedPlayer = $0 }, navigate: { page = $0 })
        case "stats": LabPadStats(session: session, width: width, openPlayer: { selectedPlayer = $0 })
        case "standings": LabPadStandings(session: session, width: width)
        case "games": LabPadCalendar(session: session, width: width, open: { selectedGame = $0 })
        case "news": LabPadNews(session: session, width: width)
        default:
            TeamXLink(team: session.team)
        }
    }
    private func selectTeam(_ sport: LabSport, _ id: String) {
        guard sport == session.sport, sport.team(id) != nil else { return }
        selectedGame = nil; selectedPlayer = nil
        page = "today"; teamID = id
    }
    private func clearVisibility() {
        if let reportedPage { reportedSession?.visible(reportedPage, false) }
        reportedPage = nil; reportedSession = nil
    }
    private func reportVisibility() {
        guard reportedSession !== session || reportedPage != page else { return }
        clearVisibility()
        reportedSession = session; reportedPage = page
        session.visible(page, true)
    }
}

/// One Night Game palette shared with iPhone, independent of system appearance.
struct LabPadPalette {
    let background = AppColor.night
    let sidebar = AppColor.night
    let panel = AppColor.nightRaised
    let raised = AppColor.nightCell
    let ink = AppColor.bone
    let secondary = AppColor.boneDim
    let line = AppColor.rule
    let accent = AppColor.amber
}

private struct LabPadPanel: ViewModifier {
    var padding: CGFloat
    func body(content: Content) -> some View {
        let palette = LabPadPalette()
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(palette.line, lineWidth: 1) }
    }
}
extension View {
    func labPadPanel(padding: CGFloat = 20) -> some View { modifier(LabPadPanel(padding: padding)) }
}

struct LabPadSectionStatus<T: Codable & Sendable>: View {
    let section: NBASection<T>
    var body: some View {
        let palette = LabPadPalette()
        if section.loading && section.value == nil { ProgressView("Getting the latest…").padding(.vertical, 12) }
        if let error = section.error { Label(error, systemImage: "arrow.clockwise.circle").font(.callout).foregroundStyle(palette.accent) }
    }
}
