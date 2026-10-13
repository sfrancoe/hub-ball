import Foundation

/// Capability 6: aggregate at-bats grouped by hitter, never chronological outs.
nonisolated struct GroupedAtBatStory: Codable, Sendable {
    struct Group: Codable, Identifiable, Sendable {
        let id: String
        let label: String
        let atBats: Int
        let hits: Int
        let revealStartSeconds: Double
        let revealEndSeconds: Double
        var hitlessAtBats: Int { atBats - hits }
        func revealed(at elapsed: Double) -> Int {
            guard elapsed.isFinite, (1...120).contains(atBats), revealStartSeconds.isFinite,
                  revealEndSeconds.isFinite, revealEndSeconds > revealStartSeconds else { return 0 }
            let fraction = min(1, max(0, (elapsed - revealStartSeconds) / (revealEndSeconds - revealStartSeconds)))
            return min(atBats, max(0, Int((fraction * Double(atBats)).rounded(.down))))
        }
    }
    let schemaVersion: Int
    let id: String
    let renderer: String
    let rendererVersion: Int
    let unit: String
    let title: String
    let deck: String
    let payoff: String
    let caveat: String
    let groupedCaption: String
    let finalCaption: String
    let openingSeconds: Double
    let payoffSeconds: Double
    let durationSeconds: Double
    let groups: [Group]
    let methodology: [String]
    let sources: [RemoteStory.Source]
    var totalAtBats: Int { groups.reduce(0) { $0 + $1.atBats } }
    var totalHits: Int { groups.reduce(0) { $0 + $1.hits } }
    func validate() throws {
        guard schemaVersion == 1 && renderer == "grouped-unit-grid" && rendererVersion == 1 && unit == "at-bat" else { throw StoryContentError.unsupported }
        try StoryContract.check(StoryContract.slug(id))
        try StoryContract.text(title, limit: 160); try StoryContract.text(deck, limit: 800)
        try StoryContract.text(payoff, limit: 400); try StoryContract.text(caveat)
        try StoryContract.text(groupedCaption, limit: 160); try StoryContract.text(finalCaption, limit: 160)
        try StoryContract.check(durationSeconds.isFinite && openingSeconds.isFinite && payoffSeconds.isFinite &&
            (2...20).contains(durationSeconds) && (0...3).contains(openingSeconds) &&
            payoffSeconds > openingSeconds && payoffSeconds <= durationSeconds - 1)
        try StoryContract.check((1...6).contains(groups.count) && Set(groups.map(\.id)).count == groups.count)
        for group in groups {
            try StoryContract.check(StoryContract.slug(group.id) && (1...120).contains(group.atBats) && (0...group.atBats).contains(group.hits))
            try StoryContract.text(group.label, limit: 60)
            try StoryContract.check(group.revealStartSeconds.isFinite && group.revealEndSeconds.isFinite &&
                group.revealStartSeconds >= openingSeconds && group.revealEndSeconds > group.revealStartSeconds && group.revealEndSeconds <= payoffSeconds)
        }
        try StoryContract.check(totalAtBats <= 120)
        let ordered = groups.sorted { $0.revealStartSeconds < $1.revealStartSeconds }
        for index in ordered.indices.dropFirst() {
            try StoryContract.check(ordered[index].revealStartSeconds >= ordered[index - 1].revealEndSeconds)
        }
        try StoryContract.check((1...12).contains(methodology.count) && (1...12).contains(sources.count) && Set(sources.map(\.id)).count == sources.count)
        for text in methodology { try StoryContract.text(text) }
        for source in sources {
            try StoryContract.check(StoryContract.slug(source.id) && StoryContract.sourceURL(source.url) != nil && StoryContract.timestamp(source.retrievedAt))
            try StoryContract.text(source.title, limit: 200)
        }
    }
    func payoffVisible(at elapsed: Double) -> Bool { elapsed.isFinite && elapsed >= payoffSeconds }

    /// Native-owned geometry matches the approved 620×585 two-group preview.
    struct Layout: Sendable {
        static let width = 620.0, columns = 8, side = 57.0, radius = 8.0, pitchX = 70.0, pitchY = 73.0
        let tops: [Double]
        let tileOffsets: [Double]
        let captionY: Double
        var height: Double { captionY + 25 }
        init(groups: [Group]) {
            var positions: [Double] = [], offsets: [Double] = [], top = 22.0, lastBottom = 0.0
            for (index, group) in groups.enumerated() {
                positions.append(top)
                let compact = index == 0 && group.atBats <= 5
                let rows = Double((group.atBats + 7) / 8), offset = compact ? 51.0 : 93.0
                offsets.append(offset)
                lastBottom = top + offset + (rows - 1) * Self.pitchY + Self.side
                top = lastBottom + (compact ? 87 : 40)
            }
            tops = positions; tileOffsets = offsets; captionY = lastBottom + 47
        }
        func tileY(group: Int, index: Int) -> Double { tops[group] + tileOffsets[group] + Double(index / 8) * Self.pitchY }
        func tileX(index: Int) -> Double { 29 + Double(index % 8) * Self.pitchX }
    }
}
