import SwiftUI

private struct LabSelectTeamKey: EnvironmentKey {
    static let defaultValue: (@MainActor (LabSport, String) -> Void)? = nil
}

extension EnvironmentValues {
    var labSelectTeam: (@MainActor (LabSport, String) -> Void)? {
        get { self[LabSelectTeamKey.self] }
        set { self[LabSelectTeamKey.self] = newValue }
    }
}

/// Team links use the shell's persisted selection and navigation together.
/// Outside the regular Lab shell (including the single-team pilot), keep labels static.
struct LabTeamLink<Label: View>: View {
    let sport: LabSport
    let teamID: String
    var identifier: String? = nil
    @ViewBuilder var label: Label
    @Environment(\.labSelectTeam) private var selectTeam

    var body: some View {
        if let selectTeam, let team = sport.team(teamID) {
            Button { selectTeam(sport, teamID) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint("Selects \(team.fullName) and opens Home")
                .accessibilityIdentifier(identifier ?? "\(sport.key).teamLink.\(teamID)")
        } else {
            label
        }
    }
}
