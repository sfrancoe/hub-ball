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
        if !isFresh(at: now) { return "Update delayed. Showing saved statistics." }
        return nil
    }
}
