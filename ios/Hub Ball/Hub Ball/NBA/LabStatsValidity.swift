import Foundation

/// Server deadlines survive every projection and disk round trip. Fetch age is not source age.
nonisolated struct LabStatsValidity: Codable, Sendable, Equatable, Hashable {
    let generation: String
    let season: Int
    var teamID: Int? = nil
    var sport: LabSport? = nil
    let fetched: Date
    let freshUntil: Date
    let usableUntil: Date
    var historyRefreshPending: Bool? = nil

    func isValid(at now: Date) -> Bool {
        let expected: Int
        switch sport {
        case .nfl: expected = BDLNFLParse.season(now: now)
        case .mlb: expected = BDLMLBParse.season(now: now)
        case .nhl: expected = BDLNHLParse.season(now: now)
        default: expected = BDLParse.season(now)
        }
        return !generation.isEmpty && season == expected && fetched <= now.addingTimeInterval(5)
            && fetched <= freshUntil && freshUntil <= usableUntil
    }
    func isUsable(at now: Date) -> Bool { isValid(at: now) && now < usableUntil }
    func isFresh(at now: Date) -> Bool { isUsable(at: now) && now < freshUntil }
    func intersecting(_ other: Self) -> Self {
        Self(generation: season == other.season && sport == other.sport ? generation + ":" + other.generation : "", season: season,
             teamID: teamID == other.teamID ? teamID : nil, sport: sport, fetched: min(fetched, other.fetched),
             freshUntil: min(freshUntil, other.freshUntil), usableUntil: min(usableUntil, other.usableUntil))
    }
    func message(at now: Date) -> String? {
        if !isUsable(at: now) { return "Saved statistics expired. Refresh to try again." }
        if historyRefreshPending == true && !isFresh(at: now) {
            return "Career history as of \(fetched.formatted(date: .abbreviated, time: .shortened))."
        }
        if !isFresh(at: now) { return "Update delayed. Showing saved statistics." }
        return nil
    }
}

// Only a server-confirmed pending career response schedules another check.
// SwiftUI cancels the sequence when the player or season type leaves the screen.
struct CareerHistoryPending: Error {}

@MainActor
enum CareerHistoryRefresh {
    static func run(force: Bool, load: (Bool) async -> Bool) async -> Bool {
        guard await load(force) else { return false }
        for seconds in [3, 8, 15, 20, 25] {
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return false }
            guard !Task.isCancelled, await load(true) else { return false }
        }
        return !Task.isCancelled
    }
}
