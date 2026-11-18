import Foundation

/// Private prototype cache: atomic writes, 2 MiB per document, 8 MiB total,
/// 128 files maximum. Eviction never touches the baseball cache.
/// Home schedules have first retention priority, followed by compact career
/// profiles and download checkpoints. Replaceable raw pages have lower priority.
actor NBAFileCache {
    #if HUB_NBA_PROTOTYPE && DEBUG
    private static let uiCacheDirectory = FileManager.default.temporaryDirectory.appending(path: "nba-ui-\(UUID().uuidString)")
    #endif
    private let directory: URL
    private let url: URL
    init(name: String, directory: URL? = nil) {
        var defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "HubBallNBA", directoryHint: .isDirectory)
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_ISOLATED_CACHE"] == "1" { defaultDirectory = Self.uiCacheDirectory }
        #endif
        self.directory = directory ?? defaultDirectory
        url = self.directory.appending(path: name)
    }
    func read() -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_097_152 else { return nil }
        return try? Data(contentsOf: url)
    }
    func write(_ data: Data) {
        guard data.count <= 2_097_152 else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
                .filter { $0.lastPathComponent.hasPrefix("nba-") && $0.pathExtension == "json" }
                .compactMap { path -> (URL, Int, Date)? in
                    guard let values = try? path.resourceValues(forKeys: keys) else { return nil }
                    return (path, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
                }.sorted {
                    let lhs = Self.retentionPriority($0.0), rhs = Self.retentionPriority($1.0)
                    return lhs == rhs ? $0.2 > $1.2 : lhs > rhs
                }
            var total = 0
            for (index, file) in files.enumerated() {
                total += file.1
                let name = file.0.lastPathComponent
                let maxAge: TimeInterval = name.hasPrefix("nba-bdl-career-v1-") || name.hasPrefix("nba-nfl-bdl-career-v1-") || name.hasPrefix("nba-mlb-bdl-career-v1-") || name.hasPrefix("nba-nhl-bdl-career-v1-") ? 30 * 86400 : 7 * 86400
                if index >= 128 || total > 8_388_608 || Date().timeIntervalSince(file.2) > maxAge {
                    try? FileManager.default.removeItem(at: file.0)
                }
            }
        } catch { /* A cache write failure never discards successfully fetched data. */ }
    }
    func remove() { try? FileManager.default.removeItem(at: url) }

    private static func retentionPriority(_ url: URL) -> Int {
        let stem = url.deletingPathExtension().lastPathComponent
        if stem.contains("hub-shared-v1-") {
            if stem.hasSuffix("-standings") { return 3 }
            if stem.contains("-schedule-") { return 2 }
            if stem.contains("-career") { return 1 }
        }
        if stem.hasPrefix("nba-nfl-fantasy-v1-") { return 2 }
        if stem.hasPrefix("nba-nfl-fantasy-week-v1-") { return 1 }
        // Four small league snapshots must survive normal player/profile browsing.
        if ["nba-bdl-v1-standings", "nba-nfl-bdl-v1-standings", "nba-mlb-bdl-v1-standings", "nba-nhl-bdl-v1-standings"].contains(stem) { return 3 }
        if stem == "nba-bdl-v1-leaders-table-v2-league" { return 3 }
        if stem.hasPrefix("nba-nhl-bdl-league-") || stem == "nba-nhl-bdl-v1-leaders-table-v2-league" { return 3 }
        if stem.hasPrefix("nba-nhl-bdl-v1-leaders-table-v2-"),
           let id = Int(stem.dropFirst("nba-nhl-bdl-v1-leaders-table-v2-".count)), id > 0 { return 2 }
        if stem.hasPrefix("nba-bdl-v1-leaders-table-v2-"),
           let id = Int(stem.dropFirst("nba-bdl-v1-leaders-table-v2-".count)), (1...30).contains(id) { return 2 }
        if stem.hasPrefix("nba-nhl-bdl-v1-schedule-") { return 2 }
        if stem.hasPrefix("nba-nhl-bdl-career-") { return 1 }
        if stem.hasPrefix("nba-mlb-bdl-v1-schedule-") { return 2 }
        if stem.hasPrefix("nba-mlb-bdl-leaders-") || stem.hasPrefix("nba-mlb-bdl-career-") { return 1 }
        let prefix = stem.hasPrefix("nba-nfl-bdl-v1-schedule-") ? "nba-nfl-bdl-v1-schedule-" : "nba-bdl-v1-schedule-"
        if stem.hasPrefix(prefix), let id = Int(stem.dropFirst(prefix.count)), (1...34).contains(id) { return 2 }
        if stem.hasPrefix("nba-nfl-bdl-leaders-") { return 1 }
        if stem.hasPrefix("nba-nfl-bdl-career-") { return 1 }
        if stem.hasPrefix("nba-bdl-career-v1-") || stem.hasPrefix("nba-bdl-career-progress-v1-") { return 1 }
        return 0
    }
}
