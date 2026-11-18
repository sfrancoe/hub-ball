import SwiftUI

struct LabPadNews: View {
    let session: NBASession
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var articleURL: URL?
    private var palette: LabPadPalette { LabPadPalette() }
    private var local: [NBANewsItem] { LabNewsContent.curate(session.localPress.flatMap { $0.section.value ?? [] }) }
    private var league: [NBANewsItem] {
        let localURLs = Set(local.map { LabNewsContent.identity($0.url) })
        return LabNewsContent.curate(session.news.value ?? []).filter { item in
            !localURLs.contains(LabNewsContent.identity(item.url)) && !session.localPress.contains { LabNewsContent.belongs(item.url, to: $0.source.key) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The \(session.team.name) briefing").font(.title2.bold())
                    Text("Your local press and the wider league").font(.subheadline).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 8)
                Menu {
                    ForEach(session.localPress) { Link($0.source.name, destination: $0.source.url) }
                } label: { Label("Sources", systemImage: "newspaper") }.accessibilityIdentifier("lab.pad.news.sources")
            }
            let layout = width >= 760 && !typeSize.usesExpandedReadingLayout
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 32))
            layout {
                VStack(alignment: .leading, spacing: 20) {
                    heading("Local Press")
                    ForEach(session.localPress) { LabPadSectionStatus(section: $0.section) }
                    if local.isEmpty && !session.localPress.contains(where: { $0.section.loading }) {
                        Text("No recent local stories are available. Browse Sources or pull to refresh.").foregroundStyle(palette.secondary)
                    }
                    ForEach(Array(local.enumerated()), id: \.element.id) { index, item in article(item, featured: index == 0) }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 20) {
                    heading("Around the \(session.sport.rawValue)")
                    LabPadSectionStatus(section: session.news)
                    if league.isEmpty && !session.news.loading { Text("No recent league stories are available. Pull to refresh.").foregroundStyle(palette.secondary) }
                    ForEach(league) { article($0, featured: false) }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .sheet(isPresented: Binding(get: { articleURL != nil }, set: { if !$0 { articleURL = nil } })) {
            if let articleURL { SafariView(url: articleURL).ignoresSafeArea() }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.news")
    }
    private func heading(_ title: String) -> some View {
        Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(palette.secondary).accessibilityAddTraits(.isHeader)
    }
    private func article(_ item: NBANewsItem, featured: Bool) -> some View {
        Button { articleURL = item.url } label: {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.source).font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                Text(item.headline).font(featured ? .system(.title, design: .serif).weight(.medium) : .title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(palette.ink)
                if let summary = item.summary, !summary.isEmpty, summary != item.headline {
                    Text(summary).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).foregroundStyle(palette.secondary)
                }
                HStack {
                    Text(item.date, format: .dateTime.month(.abbreviated).day())
                    Spacer(); Image(systemName: "arrow.up.right")
                }.font(.caption).foregroundStyle(palette.secondary)
            }
            .padding(featured ? 24 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(featured ? palette.panel : .clear, in: RoundedRectangle(cornerRadius: 14))
            .overlay { if featured { RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1) } }
            .padding(.bottom, 20)
            .overlay(alignment: .bottom) { if !featured { palette.line.frame(height: 1) } }
        }.buttonStyle(.plain).accessibilityAddTraits(.isLink)
            .accessibilityIdentifier("lab.pad.news.article.\(item.id)")
    }
}

struct LabPadSocial: View {
    let session: NBASession
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode = NBASocial.Mode.recent
    private var palette: LabPadPalette { LabPadPalette() }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Picker("X posts", selection: $mode) {
                ForEach(NBASocial.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(maxWidth: 600).accessibilityIdentifier("lab.pad.social.mode")
            LabPadSectionStatus(section: session.social)
            if let feed = session.social.value, feed.permitted, feed.teamID == session.team.id {
                if let date = feed.generatedDate { Text("Updated \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(palette.secondary) }
                let posts = feed.posts(mode: mode, team: session.team.id)
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 20) {
                        if posts.isEmpty {
                            Text(mode == .recent ? "No recent posts are available in this snapshot." : "No verified 24-hour like data is available in this snapshot.")
                                .foregroundStyle(palette.secondary).labPadPanel()
                        }
                        ForEach(posts) { post($0, likesDate: feed.likesDate) }
                    }.frame(maxWidth: 640, alignment: .leading)
                    if width >= 980 && !typeSize.usesExpandedReadingLayout {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Sources in this feed").font(.headline)
                            ForEach(Array(Set(posts.map(\.author))).sorted(), id: \.self) { name in
                                Text(name).font(.subheadline).padding(.vertical, 8)
                                Divider()
                            }
                        }.frame(maxWidth: .infinity, alignment: .topLeading).foregroundStyle(palette.secondary)
                    }
                }
            } else if !session.social.loading {
                ContentUnavailableView("\(session.team.name) on X", systemImage: "bubble.left.and.bubble.right",
                                       description: Text(session.team.hasSocialSource ? "No posts are available in the snapshot yet." : "Your team’s X list is not connected yet."))
            }
            Link(destination: session.team.x?.listURL ?? (session.sport == .mlb ? session.social.value?.sourceURL.flatMap(URL.init(string:)) : nil) ?? NBASocial.searchURL(team: session.team, recent: mode == .recent)) {
                Label("More on X", systemImage: "arrow.up.right").font(.headline)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.social")
    }
    private func post(_ post: NBASocialPost, likesDate: Date?) -> some View {
        Link(destination: post.url) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    AsyncImage(url: URL.safeWeb(post.avatar ?? "")) { image in image.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(palette.secondary)
                    }.frame(width: 40, height: 40).clipShape(Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.author).font(.headline)
                        Text("@\(post.handle)").font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                Text(post.text).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if let quote = post.quotedText, !quote.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if let author = post.quotedAuthor { Text(author).font(.subheadline.weight(.semibold)) }
                        Text(quote).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 10))
                }
                if let media = post.media, let url = URL.safeWeb(media) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                    }.clipShape(RoundedRectangle(cornerRadius: 10))
                }
                HStack {
                    if let likes = post.likes, likesDate != nil { Label("\(likes.formatted()) likes", systemImage: "heart").font(.caption) }
                    Spacer(minLength: 8)
                    Label("Open on X", systemImage: "arrow.up.right").font(.caption.weight(.semibold))
                }.foregroundStyle(palette.secondary)
            }.foregroundStyle(palette.ink).labPadPanel()
        }.buttonStyle(.plain).accessibilityIdentifier("lab.pad.social.post.\(post.id)")
    }
}
