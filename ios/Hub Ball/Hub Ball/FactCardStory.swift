import Foundation

/// Capability 8: bounded original prose, with no chart, playback or remote actions.
nonisolated struct FactCardStory: Codable, Sendable {
    let schemaVersion: Int
    let id: String
    let renderer: String
    let rendererVersion: Int
    let title: String
    let kicker: String
    let headline: String
    let subheadline: String
    let body: String
    let footnote: String
    let methodology: [String]
    let sources: [RemoteStory.Source]

    static let fields: Set<String> = ["schemaVersion", "id", "renderer", "rendererVersion", "title", "kicker", "headline", "subheadline", "body", "footnote", "methodology", "sources"]

    func validate() throws {
        guard schemaVersion == 1 && renderer == "fact-card" && rendererVersion == 1 else { throw StoryContentError.unsupported }
        try StoryContract.check(StoryContract.slug(id))
        for value in [title, headline, subheadline] { try StoryContract.text(value, limit: 160) }
        try StoryContract.text(kicker, limit: 80)
        try StoryContract.text(body, limit: 800)
        try StoryContract.text(footnote, limit: 300)
        try StoryContract.check((1...12).contains(methodology.count) && (1...12).contains(sources.count) && Set(sources.map(\.id)).count == sources.count)
        for value in methodology { try StoryContract.text(value) }
        for source in sources {
            try StoryContract.check(StoryContract.slug(source.id) && StoryContract.sourceURL(source.url) != nil && StoryContract.timestamp(source.retrievedAt))
            try StoryContract.text(source.title, limit: 200)
        }
    }
}
