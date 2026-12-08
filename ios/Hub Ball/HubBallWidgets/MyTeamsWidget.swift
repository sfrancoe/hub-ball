import SwiftUI
import WidgetKit

struct MyTeamsWidgetEntry: TimelineEntry {
    let date: Date
    let teams: [WidgetTeamRow]
}

struct WidgetTeamRow: Codable, Identifiable {
    let key: String
    let sport: String
    let teamID: String
    let teamName: String
    let abbreviation: String
    let primaryHex: String
    let alternateHex: String?
    let record: String?
    let rankLabel: String?
    let isLive: Bool
    let statusLabel: String?
    let opponentAbbr: String?
    let opponentName: String?
    let isHome: Bool
    let teamScore: Int?
    let opponentScore: Int?
    let gameDate: Date?
    let broadcast: String?
    let lastResultLabel: String?
    let lastResultWon: Bool?
    let updatedAt: Date
    var id: String { key }
}

private struct WidgetSnapshotEnvelope: Codable {
    let generatedAt: Date
    let teams: [WidgetTeamRow]
}

struct MyTeamsTimelineProvider: TimelineProvider {
    private static let appGroupID = "group.com.sfrancoe.HubBall"
    private static let fileName = "my-teams-widget-snapshot.json"

    func placeholder(in context: Context) -> MyTeamsWidgetEntry {
        MyTeamsWidgetEntry(date: .now, teams: Self.sampleTeams)
    }

    func getSnapshot(in context: Context, completion: @escaping (MyTeamsWidgetEntry) -> Void) {
        completion(MyTeamsWidgetEntry(date: .now, teams: loadTeams() ?? Self.sampleTeams))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MyTeamsWidgetEntry>) -> Void) {
        let teams = loadTeams() ?? []
        let hasLive = teams.contains(where: \.isLive)
        let nextRefresh = Date().addingTimeInterval(hasLive ? 300 : 900)
        let entry = MyTeamsWidgetEntry(date: .now, teams: teams)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadTeams() -> [WidgetTeamRow]? {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) else {
            return nil
        }
        let url = dir.appendingPathComponent(Self.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WidgetSnapshotEnvelope.self, from: data))?.teams
    }

    static var sampleTeams: [WidgetTeamRow] {
        let now = Date()
        return [
            WidgetTeamRow(key: "nfl:17", sport: "NFL", teamID: "17", teamName: "New England Patriots",
                          abbreviation: "NE", primaryHex: "#002244", alternateHex: "#C60C30",
                          record: "6–5", rankLabel: "#7 AFC", isLive: true, statusLabel: "Q3 6:42",
                          opponentAbbr: "BUF", opponentName: "Bills", isHome: true,
                          teamScore: 24, opponentScore: 21, gameDate: now, broadcast: "CBS",
                          lastResultLabel: "W 35–10 vs LAC", lastResultWon: true, updatedAt: now),
            WidgetTeamRow(key: "nba:2", sport: "NBA", teamID: "2", teamName: "Boston Celtics",
                          abbreviation: "BOS", primaryHex: "#008348", alternateHex: "#FFFFFF",
                          record: "15–8", rankLabel: "#3 East", isLive: false, statusLabel: nil,
                          opponentAbbr: "ATL", opponentName: "Hawks", isHome: false,
                          teamScore: nil, opponentScore: nil, gameDate: now.addingTimeInterval(7200), broadcast: "NBCSB",
                          lastResultLabel: "W 117–103 vs DET", lastResultWon: true, updatedAt: now),
            WidgetTeamRow(key: "nhl:1", sport: "NHL", teamID: "1", teamName: "Boston Bruins",
                          abbreviation: "BOS", primaryHex: "#111111", alternateHex: "#FFB81C",
                          record: "14–9–2", rankLabel: "#3 Atlantic", isLive: false, statusLabel: nil,
                          opponentAbbr: "TOR", opponentName: "Maple Leafs", isHome: true,
                          teamScore: nil, opponentScore: nil, gameDate: now.addingTimeInterval(14400), broadcast: "NESN",
                          lastResultLabel: "W 4–2 vs MTL", lastResultWon: true, updatedAt: now)
        ]
    }
}

struct MyTeamsScoreboardWidget: Widget {
    let kind = "MyTeamsScoreboardWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MyTeamsTimelineProvider()) { entry in
            MyTeamsWidgetView(entry: entry)
                .containerBackground(Color(red: 0.043, green: 0.051, blue: 0.071), for: .widget)
        }
        .configurationDisplayName("My Teams")
        .description("Live scores, upcoming matchups, and records for your favorite teams across MLB, NHL, NBA, and NFL.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct MyTeamsWidgetView: View {
    let entry: MyTeamsWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var rowLimit: Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 2
        default: 5
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 3) {
                    Text("HUB").foregroundStyle(.white)
                    Text("BALL").foregroundStyle(Color(red: 0.23, green: 0.62, blue: 1.0))
                }
                .font(.caption.weight(.black))
                Spacer()
                Text("MY TEAMS")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }

            if entry.teams.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Open Hub Ball")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Visit My Teams to sync live scores and schedules.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ForEach(entry.teams.prefix(rowLimit)) { team in
                    Link(destination: URL(string: "hubball://team/\(team.sport.lowercased())/\(team.teamID)")!) {
                        widgetRow(team)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(URL(string: "hubball://my-teams"))
    }

    private func widgetRow(_ team: WidgetTeamRow) -> some View {
        HStack(spacing: 8) {
            Text(team.abbreviation)
                .font(.system(size: 11, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(widgetColor(team.primaryHex), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                Text(family == .systemSmall ? team.abbreviation : team.teamName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if team.isLive, let opp = team.opponentAbbr {
                    Text("\(team.isHome ? "vs" : "@") \(opp) · \(team.statusLabel ?? "LIVE")")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(red: 0.29, green: 0.87, blue: 0.50))
                        .lineLimit(1)
                } else if let opp = team.opponentAbbr, let date = team.gameDate {
                    Text("\(team.isHome ? "vs" : "@") \(opp) · \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                } else if let record = team.record {
                    Text(record)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                }
            }
            Spacer(minLength: 2)
            if team.isLive, let mine = team.teamScore, let theirs = team.opponentScore {
                Text("\(mine)–\(theirs)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
            } else if let record = team.record, family != .systemSmall {
                Text(record)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func widgetColor(_ hex: String) -> Color {
        let cleaned = hex.replacingOccurrences(of: "#", with: "")
        let val = UInt32(cleaned, radix: 16) ?? 0x1E293B
        return Color(
            red: Double((val >> 16) & 255) / 255,
            green: Double((val >> 8) & 255) / 255,
            blue: Double(val & 255) / 255
        )
    }
}
