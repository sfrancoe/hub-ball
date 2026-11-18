import SwiftUI

struct BDLSettingsView: View {
    var sport: LabSport = .nba
    @State private var key = ""
    @State private var connected = !HubStatsConfiguration.enabled && BDLCredential.read() != nil
    @State private var message: String?
    var body: some View {
        if HubStatsConfiguration.enabled {
            Section("\(sport.rawValue) data") {
                Text("Statistics are delivered by Hub Ball. No API key is needed.")
                    .accessibilityIdentifier("hub.sharedDataStatus")
            }
        } else {
        Section {
            Text(connected ? "\(sport.rawValue) key saved on this iPhone" : "Add your BALLDONTLIE API key")
                .accessibilityIdentifier("bdl.credentialStatus")
            SecureField("BALLDONTLIE API key", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("bdl.apiKey")
            Button("Save key") {
                do { try BDLCredential.save(key); key = ""; connected = true; message = "Saved. Pull to refresh a page." }
                catch { message = "Could not save the key. Check it and try again." }
            }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let message { Text(message).font(.caption) }
        } header: {
            Text("\(sport.rawValue) data · BALLDONTLIE")
        } footer: {
            Text(sport == .nhl ? "NHL schedules, scores, standings and player statistics use BALLDONTLIE. The shared key stays in Keychain. News keeps the existing ESPN publisher feed; X uses separate snapshots." : sport == .mlb ? "MLB schedules, scores, standings and player statistics use BALLDONTLIE. Your key is shared with NBA and NFL and stays in Keychain. News uses official MLB feeds; X uses separate snapshots." : sport == .nfl ? "NFL GOAT data: schedules, scores, standings and player statistics. Your API key is shared with NBA and stays in Keychain. News comes from official team feeds; X uses its separate snapshots." : "NBA GOAT allows 600 requests per minute. Saved stats appear while new data loads. Season averages are cached for an hour; rosters for a day. Three-pointers are per game. Streaks, DNP reasons and extra team comparisons are unavailable in this prototype. News and X keep their separate sources.")
        }
        }
    }
}
