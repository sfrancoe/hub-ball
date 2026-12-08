import SwiftUI

struct LabPadTeamPicker: View {
    let team: NBATeam
    @Binding var teamID: String
    let availableSize: CGSize
    @State private var showingTeams = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 30

    var body: some View {
        Button { showingTeams = true } label: {
            HStack(spacing: 10) {
                Image(team.logoAssetName).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 30, height: 30).accessibilityHidden(true)
                Text(team.fullName)
                    .font(.system(size: titleSize, weight: .bold)).tracking(-0.5)
                    .lineLimit(typeSize.usesExpandedReadingLayout ? 2 : 1, reservesSpace: true)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(HubBallTheme.accentBlue)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch team")
        .accessibilityValue(team.fullName)
        .accessibilityHint("Opens the team menu")
        .accessibilityIdentifier("lab.pad.chooseTeam")
        .popover(isPresented: $showingTeams) {
            LabPadTeamMenu(sport: team.sport, teamID: team.id,
                           width: min(600, max(0, availableSize.width - 40)),
                           availableHeight: min(560, max(0, availableSize.height * 0.65)),
                           close: { showingTeams = false }, select: { id in
                showingTeams = false
                teamID = id
            })
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct LabPadTeamMenu: View {
    let sport: LabSport
    let teamID: String
    let width: CGFloat
    let availableHeight: CGFloat
    let close: () -> Void
    let select: (String) -> Void
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    private var subscriptions: HubBallSubscriptionStore { .shared }
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = 44
    private var palette: LabPadPalette { LabPadPalette() }
    private let menuBackground = Color(hubHex: "#253D52")
    private let menuHeader = Color(hubHex: "#304C63")
    private let rowDivider = Color(hubHex: "#426078")
    private let columnDivider = Color(hubHex: "#7895AD")
    private var minimumRowHeight: CGFloat { max(44, rowHeight) }
    private var menuWidth: CGFloat { min(660, max(0, width)) }
    private var usesShortNames: Bool { menuWidth < 490 }

    var body: some View {
        let teams = LabFavorites.sorted(sport.teams, stored: favorites)
        let conferences = sport.conferences
        let columns = conferences.map { conference in teams.filter { $0.conference == conference } }
        let rows = columns.map(\.count).max() ?? 0
        let menuHeight = min(CGFloat(rows) * minimumRowHeight, max(0, availableHeight - headerHeight))
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(conferences, id: \.self) { conference in
                    Text(conference).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: headerHeight, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .background(menuHeader)
            .overlay(alignment: .trailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close team menu")
                .accessibilityIdentifier("lab.pad.closeTeamMenu")
            }
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(columns.indices, id: \.self) { index in
                        teamRows(columns[index])
                            .frame(width: menuWidth / CGFloat(columns.count), alignment: .topLeading)
                    }
                }
            }
            .frame(height: menuHeight)
            .accessibilityIdentifier("lab.pad.teamMenu")
        }
        .frame(width: menuWidth)
        .background(menuBackground)
        .foregroundStyle(palette.ink)
        .overlay {
            HStack(spacing: 2) {
                Rectangle().fill(columnDivider).frame(width: 1)
                Rectangle().fill(columnDivider).frame(width: 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(rowDivider).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
        .accessibilityIdentifier("lab.pad.centeredTeamMenu")
    }

    private func teamRows(_ teams: [NBATeam]) -> some View {
        let lastFavorite = teams.last { LabFavorites.contains($0, stored: favorites) }
        return LazyVStack(spacing: 0) {
            ForEach(teams) { team in
                let selected = team.id == teamID
                let allowed = subscriptions.isPro || selected
                HStack(spacing: 0) {
                    Button {
                        if allowed {
                            select(team.id)
                        } else {
                            close()
                            subscriptions.presentingPaywall = true
                        }
                    } label: {
                        HStack(spacing: usesShortNames ? 4 : 10) {
                            Image(team.logoAssetName).renderingMode(.original).resizable().scaledToFit()
                                .frame(width: usesShortNames ? 17 : 24, height: usesShortNames ? 17 : 24)
                                .accessibilityHidden(true)
                            Text(usesShortNames ? team.name : team.fullName).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark").foregroundStyle(palette.accent) }
                            else if !allowed { Image(systemName: "lock.fill").font(.caption).foregroundStyle(palette.secondary) }
                        }
                        .padding(.horizontal, usesShortNames ? 6 : 12)
                        .frame(maxWidth: .infinity, minHeight: minimumRowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(team.fullName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("\(sport.key).team.\(team.id)")
                    LabFavoriteButton(team: team)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(team.id == lastFavorite?.id ? palette.secondary : rowDivider)
                        .frame(height: team.id == lastFavorite?.id ? 2 : 1)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
