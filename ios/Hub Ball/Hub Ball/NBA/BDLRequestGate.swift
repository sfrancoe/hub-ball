import Foundation

/// Select the most important waiting screen at each available request slot.
/// Persist the next legal start so relaunching neither bursts nor adds a fresh delay.
actor BDLRequestGate {
    // Paid NBA GOAT permits 600 requests/minute. Use at most 240 starts/minute
    // per Lab instance, leaving room for the phone and simulator to share a key.
    static let defaultSpacing: TimeInterval = 0.25
    private struct Waiter {
        let id: UUID
        let priority: Int
        let order: Int
        let continuation: CheckedContinuation<Void, Error>
    }
    private let spacing: TimeInterval
    private let stateURL: URL
    private var nextStart: Date
    private var waiters: [Waiter] = []
    private var sequence = 0
    private var leased = false
    private var timer: Task<Void, Never>?
    init(spacing: TimeInterval, directory: URL? = nil) {
        self.spacing = spacing
        let directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "HubBallNBA", directoryHint: .isDirectory)
        // Begin a paid pacing namespace so the former trial's 13-second delay
        // cannot hold up the first paid launch. Paid backoff persists here.
        stateURL = directory.appending(path: "nba-bdl-request-gate-paid-v1.json")
        let saved = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(Date.self, from: $0) }
        // Reject corrupt/far-future clocks; retain normal request and 429 cooldowns.
        nextStart = saved.map { min($0, Date().addingTimeInterval(max(spacing, 65))) } ?? .distantPast
    }
    static func priority(_ route: String) -> Int {
        if route.hasPrefix("/nhl/v1/games?team_ids[]=") { return 100 }
        if route.hasPrefix("/nhl/v1/player_stats/leaders?") { return 85 }
        if route.hasPrefix("/nhl/v1/games?game_ids[]=") || route.hasPrefix("/nhl/v1/team_period_stats?") { return 90 }
        if route.hasPrefix("/nhl/v1/games?") { return 70 }
        if route.hasPrefix("/nhl/v1/standings?") { return 50 }
        if route.hasPrefix("/mlb/v1/games?team_ids[]=") { return 100 }
        if route.hasPrefix("/mlb/v1/games/") || route.hasPrefix("/mlb/v1/stats?game_ids[]=") { return 90 }
        if route.hasPrefix("/mlb/v1/games?") { return 70 }
        if route.hasPrefix("/mlb/v1/standings?") { return 50 }
        if route.hasPrefix("/nfl/v1/games?team_ids[]=") { return 100 }
        if route.hasPrefix("/nfl/v1/games/") || route.hasPrefix("/nfl/v1/team_stats?") { return 90 }
        if route.hasPrefix("/nfl/v1/games?") { return 70 }
        if route.hasPrefix("/nfl/v1/standings?") { return 50 }
        if route.hasPrefix("/nba/v1/games?team_ids[]=") { return 100 }
        if route.hasPrefix("/nba/v1/players/active?team_ids[]=") { return 85 }
        if route.hasPrefix("/nba/v1/season_averages/") && route.contains("player_ids[]=") { return 85 }
        if route.contains("/box_scores") || route.contains("/lineups") || route.hasPrefix("/nba/v1/games/") { return 90 }
        if route.hasPrefix("/nba/v1/players?search=") || route.hasPrefix("/nba/v1/stats?player_ids[]=") { return 80 }
        if route.hasPrefix("/nba/v1/games?") { return 70 }
        if route.hasPrefix("/nba/v1/standings?") { return 50 }
        return 10
    }
    func enter(priority: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                sequence += 1
                waiters.append(Waiter(id: id, priority: priority, order: sequence, continuation: continuation))
                schedule()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }
    /// Called immediately before the network attempt, even if its caller was canceled
    /// after obtaining a lease. No other caller can start until this lease is consumed.
    func started() {
        leased = false
        nextStart = Date().addingTimeInterval(spacing)
        persist()
        schedule()
    }
    func backOff(seconds: TimeInterval) {
        nextStart = max(nextStart, Date().addingTimeInterval(seconds))
        persist()
        timer?.cancel(); timer = nil; schedule()
    }
    private func persist() {
        guard let data = try? JSONEncoder().encode(nextStart) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }
    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        if waiters.isEmpty { timer?.cancel(); timer = nil }
    }
    private func schedule() {
        guard !leased, !waiters.isEmpty, timer == nil else { return }
        let delay = max(0, nextStart.timeIntervalSinceNow)
        timer = Task {
            do { if delay > 0 { try await Task.sleep(for: .seconds(delay)) } }
            catch { return }
            guard !Task.isCancelled else { return }
            release()
        }
    }
    private func release() {
        timer = nil
        guard !leased, !waiters.isEmpty else { return }
        // Recheck wall time after suspension; a 429 can extend the cooldown.
        guard nextStart <= Date() else { schedule(); return }
        let next = waiters.indices.min {
            waiters[$0].priority == waiters[$1].priority
                ? waiters[$0].order < waiters[$1].order : waiters[$0].priority > waiters[$1].priority
        }!
        leased = true
        waiters.remove(at: next).continuation.resume()
    }
}
