import SwiftUI

struct LabTeamScopePicker<Trailing: View>: View {
    let team: NBATeam
    @Binding var teamID: String
    @Binding var scope: Int
    let identifier: String
    let showsScopes: Bool
    private let trailing: Trailing
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    private var subscriptions: HubBallSubscriptionStore { .shared }

    init(team: NBATeam, teamID: Binding<String>, scope: Binding<Int>, identifier: String,
         showsScopes: Bool = true, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.team = team
        self._teamID = teamID
        self._scope = scope
        self.identifier = identifier
        self.showsScopes = showsScopes
        self.trailing = trailing()
    }

    private var teamLabelColor: Color {
        let value = UInt(team.color.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0
        func linear(_ component: UInt) -> Double {
            let v = Double(component) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear((value >> 16) & 255)
            + 0.7152 * linear((value >> 8) & 255) + 0.0722 * linear(value & 255)
        return luminance > 0.179 ? .black : .white
    }
    // Keep the wider team slot identical with scopes, trailing controls or neither.
    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - 12)
            let teamWidth = availableWidth / 3 * 1.25
            let scopeWidth = (availableWidth - teamWidth) / 2
            HStack(spacing: 3) {
                Menu {
                    let ordered = LabFavorites.sorted(team.sport.teams, stored: favorites)
                    let saved = ordered.filter { LabFavorites.contains($0, stored: favorites) }
                    if !saved.isEmpty {
                        Section("Favorites") {
                            ForEach(saved) { choice in teamChoice(choice) }
                        }
                        Section("All teams") {
                            ForEach(ordered.filter { !LabFavorites.contains($0, stored: favorites) }) { choice in teamChoice(choice) }
                        }
                    } else {
                        ForEach(ordered) { choice in teamChoice(choice) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(team.name).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .padding(.horizontal, 5)
                    .frame(width: teamWidth, height: 44)
                    .foregroundStyle(teamLabelColor)
                    .background(Color(hubHex: team.color), in: Capsule())
                    .overlay(Capsule().stroke(scope == 0 ? teamLabelColor.opacity(0.6) : .clear, lineWidth: 1))
                    .opacity(scope == 0 ? 1 : 0.65)
                    .contentShape(Capsule())
                }
                .accessibilityLabel("Switch team")
                .accessibilityValue(team.fullName)
                .menuOrder(.fixed)
                .accessibilityHint("Choose a team to update your selected team")
                .accessibilityAddTraits(scope == 0 ? .isSelected : [])
                .accessibilityIdentifier("\(team.sport.key).\(identifier).chooseTeam")
                if showsScopes {
                    ForEach(1...2, id: \.self) { value in
                        Button { scope = value } label: {
                            Text(value == 1 ? team.conference : team.sport.rawValue)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(width: scopeWidth, height: 44)
                                .background(scope == value ? AppColor.boneMuted.opacity(0.45) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .accessibilityAddTraits(scope == value ? .isSelected : [])
                        .accessibilityIdentifier("\(team.sport.key).\(identifier).scope.\(value)")
                    }
                } else {
                    trailing
                }
            }
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .buttonStyle(.plain)
            .padding(3)
            .background(AppColor.boneMuted.opacity(0.18), in: Capsule())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 50)
    }

    private func teamChoice(_ choice: NBATeam) -> some View {
        let saved = LabFavorites.contains(choice, stored: favorites)
        let allowed = subscriptions.isPro || choice.id == teamID
        return Button {
            if !allowed {
                subscriptions.presentingPaywall = true
                return
            }
            scope = 0
            teamID = choice.id
        } label: {
            if !allowed { Label(choice.fullName, systemImage: "lock.fill") }
            else if saved { Label(choice.fullName, systemImage: "star.fill") }
            else if choice.id == teamID { Label(choice.fullName, systemImage: "checkmark") }
            else { Text(choice.fullName) }
        }
        .accessibilityValue(saved ? "Favorite" : "Not favorite")
        .accessibilityAddTraits(choice.id == teamID ? .isSelected : [])
        .accessibilityIdentifier("\(team.sport.key).\(identifier).team.\(choice.id)")
    }
}
