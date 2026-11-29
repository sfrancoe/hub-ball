import SwiftUI

private extension NBASession {
    var localHeadlines: [NBANewsItem] { LabNewsContent.curate(localPress.flatMap { $0.section.value ?? [] }) }

    var nationalHeadlines: [NBANewsItem] {
        let localURLs = Set(localHeadlines.map { LabNewsContent.identity($0.url) })
        return LabNewsContent.curate(news.value ?? []).filter { item in
            !localURLs.contains(LabNewsContent.identity(item.url)) && !localPress.contains { LabNewsContent.belongs(item.url, to: $0.source.key) }
        }
    }
}

struct LabPadHomeReading: View {
    let session: NBASession
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLocal = true
    @State private var showsRecent = true
    @ScaledMetric(relativeTo: .subheadline) private var headlineListHeight: CGFloat = 216
    private let palette = LabPadPalette()

    var body: some View {
        let sideBySide = width >= 640 && !typeSize.usesExpandedReadingLayout
        let spacing: CGFloat = 18
        let columnWidth = sideBySide ? (width - spacing) / 2 : width
        let layout = sideBySide
            ? AnyLayout(LabPadReadingColumns(columnWidth: columnWidth, spacing: spacing))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
        layout {
            readingPanel("Headlines", key: "headlines", choices: ("Local", "National"), first: $showsLocal,
                         fillsHeight: sideBySide) { headlines.frame(height: headlineListHeight, alignment: .topLeading) }
                .frame(width: columnWidth)
            readingPanel("X Posts", key: "posts", choices: ("Recent", "Most Liked"), first: $showsRecent,
                         fillsHeight: sideBySide) {
                ScrollView { posts.padding(12).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: headlineListHeight)
            }
                .frame(width: columnWidth)
        }
    }

    private func readingPanel<Content: View>(_ title: String, key: String, choices: (String, String),
                                             first: Binding<Bool>, fillsHeight: Bool,
                                             @ViewBuilder content: () -> Content) -> some View {
        let heading = Text(title).font(.headline).fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("lab.pad.home.\(key).header")

        func choice(_ label: String, firstOption: Bool) -> some View {
            let selected = first.wrappedValue == firstOption
            return Button { first.wrappedValue = firstOption } label: {
                Text(label).font(.subheadline.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? palette.accent : palette.ink)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(selected ? palette.panel : .clear, in: Capsule())
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("lab.pad.home.\(key).\(firstOption ? "first" : "second")")
        }

        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    choice(choices.0, firstOption: true)
                    heading
                    choice(choices.1, firstOption: false)
                }
                VStack(spacing: 0) {
                    heading
                    HStack {
                        choice(choices.0, firstOption: true)
                        choice(choices.1, firstOption: false)
                    }
                }.padding(.top, 4)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(palette.panelHeader)
            Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        }
        .labPadHomePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.home.\(key)")
    }

    @ViewBuilder private var headlines: some View {
        let articles = showsLocal ? session.localHeadlines : session.nationalHeadlines
        let loading = showsLocal ? session.localPress.contains { $0.section.loading } : session.news.loading
        if articles.isEmpty {
            Group {
                if loading { ProgressView("Loading headlines…") }
                else { Text("No \(showsLocal ? "local" : "national") headlines available.").font(.subheadline).foregroundStyle(palette.secondary) }
            }.padding(12)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(articles) { article in
                        Link(destination: article.url) {
                            let source = Text(article.source).font(.caption).foregroundStyle(palette.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(Text(article.headline))  ·  \(source)")
                                    .font(.subheadline).foregroundStyle(palette.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(palette.accent)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lab.pad.home.headlines.\(article.id)")
                        Divider()
                    }
                }.padding(.horizontal, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(showsLocal)
            .accessibilityIdentifier("lab.pad.home.headlines.list")
        }
    }

    private var posts: some View {
        let postMode: NBASocial.Mode = showsRecent ? .recent : .popular
        let feed = session.social.value
        let posts = feed?.posts(mode: postMode, team: session.team.id) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            if posts.isEmpty {
                if session.social.loading { ProgressView("Loading posts…") }
                else if let error = session.social.error {
                    Text(error).font(.subheadline).foregroundStyle(palette.secondary)
                        .accessibilityIdentifier("lab.pad.home.posts.error")
                    Link("Open on X", destination: session.team.socialSourceURL
                         ?? NBASocial.searchURL(team: session.team, recent: postMode == .recent))
                } else {
                    Text(postMode == .recent ? "No recent posts available." : "No verified likes from the last 24 hours.")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                }
            }
            ForEach(posts.prefix(3)) { post in
                let likes = feed?.likesDate == nil ? nil : post.likes
                let detail = likes.map { "\(post.author) · \($0.formatted()) likes" } ?? post.author
                readingLink(post.text, detail: detail, url: post.url, lineLimit: 3)
                    .accessibilityIdentifier("lab.pad.home.posts.\(post.id)")
            }
        }
    }

    private func readingLink(_ title: String, detail: String, url: URL, lineLimit: Int?) -> some View {
        Link(destination: url) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail).font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(palette.ink)
                        .lineLimit(lineLimit).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(palette.accent)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LabPadReadingColumns: Layout {
    let columnWidth: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let column = ProposedViewSize(width: columnWidth, height: nil)
        let height = subviews.map { $0.sizeThatFits(column).height }.max() ?? 0
        return CGSize(width: 2 * columnWidth + spacing, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let column = ProposedViewSize(width: columnWidth, height: bounds.height)
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index) * (columnWidth + spacing)
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: column)
        }
    }
}

struct LabPadNews: View {
    let session: NBASession
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var articleURL: URL?
    private var palette: LabPadPalette { LabPadPalette() }
    private var local: [NBANewsItem] { session.localHeadlines }
    private var league: [NBANewsItem] { session.nationalHeadlines }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ViewThatFits(in: .horizontal) {
                HStack { briefing; Spacer(minLength: 12); sources }
                VStack(alignment: .leading, spacing: 8) { briefing; sources }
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
    private var briefing: some View {
        Text("The \(session.team.name) briefing").font(.system(.largeTitle, design: .serif).weight(.medium))
            .accessibilityAddTraits(.isHeader)
    }
    private var sources: some View {
        Menu {
            ForEach(session.localPress) { Link($0.source.name, destination: $0.source.url) }
        } label: { Label("Sources", systemImage: "newspaper").frame(minHeight: 44) }
            .accessibilityIdentifier("lab.pad.news.sources")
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
                Text("Recent").tag(NBASocial.Mode.recent)
                Text("Most Liked").tag(NBASocial.Mode.popular)
            }.pickerStyle(.segmented).frame(maxWidth: 600).accessibilityIdentifier("lab.pad.social.mode")
            LabPadSectionStatus(section: session.social)
            if let feed = session.social.value, feed.permitted, feed.teamID == session.team.id {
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
