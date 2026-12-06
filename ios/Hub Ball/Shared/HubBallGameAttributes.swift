import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Shared Live Activity attributes for Lock Screen & Dynamic Island live game scoreboards.
/// Compiled into both the main Hub Ball app target and the HubBallWidgets extension target.
nonisolated struct HubBallGameAttributes: ActivityAttributes, Sendable {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        let awayScore: Int
        let homeScore: Int
        let statusText: String
        let isFinal: Bool
        let updatedAt: Date
    }

    let gameID: String
    let sport: String
    let awayAbbr: String
    let homeAbbr: String
    let awayColorHex: String
    let homeColorHex: String
    let broadcast: String
}
#endif
