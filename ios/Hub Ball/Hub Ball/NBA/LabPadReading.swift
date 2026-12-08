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
    private var compactFeed: Bool { !typeSize.usesExpandedReadingLayout }
    @State private var showsLocal = true
    @State private var showsRecent = true
    @ScaledMetric(relativeTo: .subheadline) private var baseListHeight: CGFloat = 216
    @ScaledMetric(relativeTo: .body) private var recoveredHeight: CGFloat = 60
    @ScaledMetric(relativeTo: .body) private var expandedRowHeight: CGFloat = 48
    private var subscriptions: HubBallSubscriptionStore { .shared }
    private let palette = LabPadPalette()

    var body: some View {
        if !subscriptions.isPro {
            HubBallProGateView(
                icon: "newspaper.fill",
                title: "Local & National News + Live Social",
                subtitle: "Unlock beat writers, national headlines, live Bluesky feeds, and curated X links across all four leagues with Hub Ball Pro.",
                compact: true
            )
        } else {
        let sideBySide = width >= 640 && !typeSize.usesExpandedReadingLayout
        // Side-by-side feeds share the space freed by Player Stats. Stacked feeds divide it.
        let extraHeight = typeSize.usesExpandedReadingLayout ? expandedRowHeight : recoveredHeight
        let listHeight = baseListHeight + (sideBySide ? extraHeight : extraHeight / 2)
        let spacing = HubBallTheme.gridSpacing
        let columnWidth = sideBySide ? (width - spacing) / 2 : width
        let layout = sideBySide
            ? AnyLayout(LabPadReadingColumns(columnWidth: columnWidth, spacing: spacing))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
        layout {
            readingPanel("Headlines", key: "headlines", choices: ("Local", "National"), first: $showsLocal,
                         fillsHeight: sideBySide) { headlines.frame(height: listHeight, alignment: .topLeading) }
                .frame(width: columnWidth)
            readingPanel("Social", key: "posts", choices: ("Recent", "Most Liked"), first: $showsRecent,
                         fillsHeight: sideBySide) {
                VStack(spacing: 0) {
                    ScrollView {
                        posts.padding(.horizontal, 12).padding(.vertical, compactFeed ? 3 : 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: max(120, listHeight - 36))
                    Divider()
                    Link(destination: session.team.socialSourceURL ?? NBASocial.searchURL(team: session.team, recent: showsRecent)) {
                        HStack(spacing: 6) {
                            Label("Bluesky", systemImage: "cloud.fill")
                                .font(.caption)
                                .foregroundStyle(HubBallTheme.textTertiary)
                            Spacer()
                            HStack(spacing: 4) {
                                Text(session.team.curatedXFeedTitle)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Image(systemName: "arrow.right")
                                    .accessibilityHidden(true)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HubBallTheme.accentBlue)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 35)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lab.pad.home.posts.moreOnX")
                }
            }
                .frame(width: columnWidth)
        }
        }
    }

    private func readingPanel<Content: View>(_ title: String, key: String, choices: (String, String),
                                             first: Binding<Bool>, fillsHeight: Bool,
                                             @ViewBuilder content: () -> Content) -> some View {
        let heading = Text(title).font(.headline).fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("lab.pad.home.\(key).header")

        let picker = Picker(title, selection: first) {
            Text(choices.0).tag(true)
            Text(choices.1).tag(false)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("lab.pad.home.\(key).mode")

        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    picker.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) { heading; picker }
            }
            .labPadHomeHeader()
            content()
                .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        }
        .hubBallGlassCard()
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
                            let published = article.date.formatted(.dateTime.month(.abbreviated).day())
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                VStack(alignment: .leading, spacing: compactFeed ? 1 : 3) {
                                    Text(article.headline).font(.subheadline.weight(.medium))
                                        .lineSpacing(2).foregroundStyle(palette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("\(article.source) · \(published)").font(.caption)
                                        .foregroundStyle(HubBallTheme.textTertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(palette.accent)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, compactFeed ? 2 : 5).contentShape(Rectangle())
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
        return VStack(alignment: .leading, spacing: compactFeed ? 3 : 10) {
            if posts.isEmpty {
                if session.social.loading { ProgressView("Loading Bluesky posts…") }
                else if let error = session.social.error {
                    Text(error).font(.subheadline).foregroundStyle(palette.secondary)
                        .accessibilityIdentifier("lab.pad.home.posts.error")
                } else {
                    Text(postMode == .recent ? "No recent Bluesky posts available." : "No Bluesky posts with likes from the last 24 hours.")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                }
            }
            ForEach(posts.prefix(5)) { post in
                let likes = feed?.likesDate == nil ? nil : post.likes
                let detail = likes.map { "\(post.author) · \($0.formatted()) likes" } ?? post.author
                readingLink(post.text, detail: "\(detail) · \(post.published.formatted(.dateTime.month(.abbreviated).day().hour().minute()))", url: post.url, lineLimit: 3)
                    .accessibilityIdentifier("lab.pad.home.posts.\(post.id)")
            }
        }
    }

    private func styledPost(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        result.foregroundColor = HubBallTheme.textPrimary
        for match in text.matches(of: /https?:\/\/t\.co\/[A-Za-z0-9]+/) {
            if let range = Range(match.range, in: result) {
                result[range].foregroundColor = HubBallTheme.accentBlue
            }
        }
        return result
    }

    private func readingLink(_ title: String, detail: String, url: URL, lineLimit: Int?) -> some View {
        Link(destination: url) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: compactFeed ? 2 : 4) {
                    Text(detail).font(.caption).foregroundStyle(HubBallTheme.textTertiary)
                    Text(styledPost(title)).font(.subheadline.weight(.medium)).lineSpacing(2)
                        .lineLimit(lineLimit).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(palette.accent)
            }
            .padding(.vertical, compactFeed ? 2 : 6)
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
    let teamPicker: LabPadTeamPicker
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var articleURL: URL?
    private var palette: LabPadPalette { LabPadPalette() }
    private var local: [NBANewsItem] { session.localHeadlines }
    private var league: [NBANewsItem] { session.nationalHeadlines }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            teamPicker
            Text(session.localPress.map { $0.source.name }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("lab.pad.news.sources")
            let layout = width >= 760 && !typeSize.usesExpandedReadingLayout
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            layout {
                newsColumn(local: true)
                newsColumn(local: false)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: Binding(get: { articleURL != nil }, set: { if !$0 { articleURL = nil } })) {
            if let articleURL { SafariView(url: articleURL).ignoresSafeArea() }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.news")
    }

    private func newsColumn(local isLocal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((isLocal ? "Local Press" : "Around the \(session.sport.rawValue)").uppercased())
                .font(.caption.weight(.semibold)).tracking(1.5)
                .foregroundStyle(palette.secondary).accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if isLocal {
                        ForEach(session.localPress) { LabPadSectionStatus(section: $0.section) }
                        if local.isEmpty && !session.localPress.contains(where: { $0.section.loading }) {
                            Text("No recent local stories are available. Pull to refresh.").foregroundStyle(palette.secondary)
                        }
                    } else {
                        LabPadSectionStatus(section: session.news)
                        if league.isEmpty && !session.news.loading {
                            Text("No recent league stories are available. Pull to refresh.").foregroundStyle(palette.secondary)
                        }
                    }
                    ForEach(isLocal ? local : league) { article($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await session.refresh("news") }
            .accessibilityIdentifier("lab.pad.news.scroll.\(isLocal ? "local" : "league")")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func article(_ item: NBANewsItem) -> some View {
        Button { articleURL = item.url } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.headline)
                    .font(.headline).foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !summary.isEmpty, summary.localizedCaseInsensitiveCompare(item.headline) != .orderedSame {
                    Text(summary).font(.subheadline).foregroundStyle(palette.secondary)
                        .lineLimit(typeSize.usesExpandedReadingLayout ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(item.source) · \(item.publicationLabel)")
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }
                .font(.caption).foregroundStyle(palette.secondary)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(.isLink)
            .accessibilityIdentifier("lab.pad.news.article.\(item.id)")
    }
}

struct LabPadSocial: View {
    let session: NBASession
    let width: CGFloat
    let teamPicker: LabPadTeamPicker
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    private var moderation: HubBallSocialModeration { .shared }
    private let palette = LabPadPalette()

    private var feed: NBASocialFeed? {
        guard let feed = session.social.value, feed.permitted, feed.teamID == session.team.id else { return nil }
        return feed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { teamPicker; Spacer(minLength: 12); moreLink }
                VStack(alignment: .leading, spacing: 2) { teamPicker; moreLink }
            }
            LabPadSectionStatus(section: session.social)
            let layout = width >= 540 && !typeSize.usesExpandedReadingLayout
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                : AnyLayout(VStackLayout(spacing: 8))
            layout {
                column(.recent)
                column(.popular)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.social")
    }

    private var moreLink: some View {
        HStack(spacing: 12) {
            Label("Live via Bluesky", systemImage: "cloud.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HubBallTheme.textTertiary)
            Link(destination: session.team.socialSourceURL ?? NBASocial.searchURL(team: session.team, recent: true)) {
                HStack(spacing: 5) {
                    Text(session.team.curatedXFeedTitle)
                    Image(systemName: "arrow.right")
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HubBallTheme.accentBlue)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(HubBallTheme.elevatedSurface, in: Capsule())
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("lab.pad.social.moreOnX")
        }
    }

    private func column(_ mode: NBASocial.Mode) -> some View {
        let feed = self.feed
        let posts = (feed?.posts(mode: mode, team: session.team.id) ?? []).filter { moderation.isVisible($0) }
        return VStack(alignment: .leading, spacing: 0) {
            Text(mode == .recent ? "Recent" : "Most Liked")
                .font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if posts.isEmpty && !session.social.loading {
                        Text(mode == .recent ? "No recent Bluesky posts available." : "No Bluesky posts with likes in the past 24 hours.")
                            .font(.subheadline).foregroundStyle(palette.secondary).padding(10)
                    }
                    ForEach(posts) { item in
                        post(item, showsLikes: feed?.likesDate != nil)
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await session.refresh("social") }
            .accessibilityIdentifier("lab.pad.social.scroll.\(mode.rawValue)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .hubBallGlassCard()
    }

    private func post(_ post: NBASocialPost, showsLikes: Bool) -> some View {
        Link(destination: post.url) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    AsyncImage(url: URL.safeWeb(post.avatar ?? "")) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(palette.secondary)
                    }
                    .frame(width: 20, height: 20).clipShape(Circle()).accessibilityHidden(true)
                    Text(post.author).font(.subheadline.weight(.semibold)).layoutPriority(1)
                    if !post.handle.isEmpty { Text("@\(post.handle)").font(.caption).foregroundStyle(palette.secondary) }
                    Spacer(minLength: 2)
                    if showsLikes, let likes = post.likes {
                        Label(likes.formatted(), systemImage: "heart").font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize().accessibilityLabel("\(likes.formatted()) likes")
                    }
                }.lineLimit(typeSize.usesExpandedReadingLayout ? nil : 1)
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        if let quote = post.quotedText, !quote.isEmpty {
                            VStack(alignment: .leading, spacing: 1) {
                                if let author = post.quotedAuthor { Text(author).fontWeight(.semibold) }
                                Text(quote)
                            }
                            .font(.footnote).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 7)
                            .overlay(alignment: .leading) { Rectangle().fill(palette.line).frame(width: 2) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let media = post.media, let url = URL.safeWeb(media) {
                        AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                            placeholder: { Image(systemName: "photo").foregroundStyle(palette.secondary) }
                            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityHidden(true)
                    }
                }
            }
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .contextMenu {
                Button(role: .destructive) {
                    moderation.hidePost(post.id)
                } label: {
                    Label("Hide Post", systemImage: "eye.slash")
                }
                if !post.handle.isEmpty {
                    Button(role: .destructive) {
                        moderation.muteAuthor(post.handle)
                    } label: {
                        Label("Mute @\(post.handle)", systemImage: "speaker.slash")
                    }
                }
                Button {
                    openURL(post.url)
                } label: {
                    Label("Report on Bluesky", systemImage: "flag")
                }
            }
            .accessibilityIdentifier("lab.pad.social.post.\(post.id)")
    }
}
