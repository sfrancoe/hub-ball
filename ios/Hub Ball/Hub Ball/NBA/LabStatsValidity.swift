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

    private func currentSeason(at now: Date) -> Int {
        let expected: Int
        switch sport {
        case .nfl: expected = BDLNFLParse.season(now: now)
        case .mlb: expected = BDLMLBParse.season(now: now)
        case .nhl: expected = BDLNHLParse.season(now: now)
        default: expected = BDLParse.season(now)
        }
        return expected
    }
    func isValid(at now: Date) -> Bool {
        let expected = currentSeason(at: now)
        let validSeason = sport == nil ? season == expected : (1900...expected).contains(season)
        return !generation.isEmpty && validSeason && fetched <= now.addingTimeInterval(5)
            && fetched <= freshUntil && freshUntil <= usableUntil
    }
    func isUsable(at now: Date) -> Bool { isValid(at: now) && (sport != nil || now < usableUntil) }
    func isFresh(at now: Date) -> Bool { isUsable(at: now) && now < freshUntil }
    func intersecting(_ other: Self) -> Self {
        Self(generation: season == other.season && sport == other.sport ? generation + ":" + other.generation : "", season: season,
             teamID: teamID == other.teamID ? teamID : nil, sport: sport, fetched: min(fetched, other.fetched),
             freshUntil: min(freshUntil, other.freshUntil), usableUntil: min(usableUntil, other.usableUntil))
    }
    func message(at now: Date) -> String? {
        if sport == nil {
            if !isUsable(at: now) { return "Saved statistics expired. Refresh to try again." }
            return isFresh(at: now) ? nil : "Update delayed. Showing saved statistics."
        }
        guard isValid(at: now) else { return nil }
        let minutes = max(0, Int(now.timeIntervalSince(fetched) / 60))
        let age = minutes == 0 ? "Updated just now" : "Updated \(minutes.formatted()) min ago"
        if season != currentSeason(at: now) { return "\(season) season · " + age + " · Stale" }
        return isFresh(at: now) ? age : age + " · Stale"
    }
}

// Only a server-confirmed pending career response schedules another check.
// SwiftUI cancels the sequence when the player or season type leaves the screen.
struct CareerHistoryPending: Error {}

@MainActor
enum CareerHistoryRefresh {
    static func failureMessage(_ error: Error) -> String {
        if case APIError.http(status: 404) = error { return "Career history is not available yet." }
        return (error as? LabStatsError)?.errorDescription ?? (error as? BDLError)?.errorDescription ?? "Career stats are unavailable. Please retry."
    }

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
