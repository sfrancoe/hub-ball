import Foundation

/// Opt-in development measurements. Public athlete IDs/timing only; bounded local cache file.
@MainActor enum LabPilotMeasurements {
    private static var starts: [String: Date] = [:]
    private static var enabled: Bool {
        #if HUB_NBA_PROTOTYPE && DEBUG
        return LabStatsConfiguration.enabled && ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] != "1"
            && (ProcessInfo.processInfo.environment["HUB_LAB_PILOT_MEASUREMENTS"] == "1"
                || Bundle.main.object(forInfoDictionaryKey: "HUB_LAB_PILOT_MEASUREMENTS") as? Bool == true)
        #else
        return false
        #endif
    }
    static func begin(_ scope: String, key: String = "home") {
        guard enabled else { return }
        starts[scope + "|" + key] = .now
        record(scope + ".start", fields: ["key": key])
    }
    static func mark(_ event: String, scope: String, key: String = "home", finish: Bool = false, fields: [String: String] = [:]) {
        guard enabled, let start = starts[scope + "|" + key] else { return }
        var fields = fields
        fields["key"] = key; fields["elapsedMs"] = String(Date().timeIntervalSince(start) * 1000)
        record(event, fields: fields)
        if finish { starts[scope + "|" + key] = nil }
    }
    static func record(_ event: String, fields: [String: String] = [:]) {
        guard enabled else { return }
        var value = fields
        value["event"] = event; value["at"] = ISO8601DateFormatter().string(from: .now)
        value["team"] = LabStatsConfiguration.pilotTeamID.map(String.init) ?? "invalid"
        do {
            let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let file = directory.appending(path: "lab-pilot-measurements.jsonl")
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
            guard try handle.seekToEnd() < 2 * 1024 * 1024 else { return }
            var data = try JSONEncoder().encode(value); data.append(10)
            try handle.write(contentsOf: data)
        } catch { /* Measurement failure must not change app data or freshness. */ }
    }
}
