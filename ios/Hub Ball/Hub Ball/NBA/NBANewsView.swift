import SwiftUI

struct NBANewsView: View {
    let session: NBASession
    @Binding var teamID: String
    let navigate: (Int) -> Void
    @State private var showsLocal = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isPhone: Bool { horizontalSizeClass != .regular }
    @State private var articleURL: URL?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var localArticles: [NBANewsItem] {
        LabNewsContent.curate(session.localPress.flatMap { $0.section.value ?? [] })
    }
    private var newsArticles: [NBANewsItem] {
        let local = Set(localArticles.map { LabNewsContent.identity($0.url) })
        return LabNewsContent.curate(session.news.value ?? []).filter { article in
            !local.contains(LabNewsContent.identity(article.url)) &&
            !session.localPress.contains { LabNewsContent.belongs(article.url, to: $0.source.key) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: isPhone ? 8 : 14) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "news", showsScopes: false) {
                if isPhone && !typeSize.isAccessibilitySize { coveragePicker }
            }
                .overlay(alignment: .trailing) {
                    if !isPhone {
                        Menu {
                            ForEach(session.localPress) { paper in
                                Link(paper.source.name, destination: paper.source.url)
                            }
                        } label: {
                            Image(systemName: "newspaper").foregroundStyle(AppColor.amber).frame(width: 44, height: 44)
                        }.accessibilityLabel("Local Press sources").accessibilityIdentifier("lab.news.sources")
                    }
                }
            if isPhone {
                phoneFeed
            } else {
            GeometryReader { geometry in
                if typeSize.isAccessibilitySize {
                    ScrollView(.horizontal) {
                        columns.frame(width: max(geometry.size.width, 660), height: geometry.size.height)
                    }.accessibilityIdentifier("lab.news.columns")
                } else {
                    columns
                }
            }
            }
        }
        .sheet(isPresented: Binding(get: { articleURL != nil }, set: { if !$0 { articleURL = nil } })) {
            if let articleURL { SafariView(url: articleURL).ignoresSafeArea() }
        }
    }

    private var coveragePicker: some View {
        Picker("News coverage", selection: $showsLocal) {
            Text("Local").tag(true)
            Text("National").tag(false)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("lab.news.coverage")
    }

    private var phoneFeed: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !session.localPress.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("LOCAL SOURCES").font(.caption2.weight(.semibold))
                        .foregroundStyle(AppColor.boneMuted)
                    Text(session.localPress.map { $0.source.name }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(AppColor.boneDim)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("lab.news.localSources")
                }
            }
            if typeSize.isAccessibilitySize { coveragePicker }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if showsLocal { pressStatus } else { status(session.news) }
                    ForEach(showsLocal ? localArticles : newsArticles) { article in
                        card(article, column: showsLocal ? "local" : "general")
                    }
                    if (showsLocal ? localArticles : newsArticles).isEmpty &&
                        !(showsLocal ? session.localPress.contains(where: { $0.section.loading }) : session.news.loading) {
                        Text("No recent stories are available. Pull to refresh.")
                            .font(.subheadline).foregroundStyle(AppColor.boneDim)
                            .padding(.vertical, 12)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(showsLocal)
            .accessibilityIdentifier(showsLocal ? "lab.news.scroll.local" : "lab.news.scroll.general")
            .refreshable { await session.refresh("news") }
        }
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                heading("Local Press", id: "local")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        pressStatus
                        ForEach(localArticles) { article in card(article, column: "local") }
                        if localArticles.isEmpty && !session.localPress.contains(where: { $0.section.loading }) {
                            Text("No recent local stories are available. Browse the newspapers in Sources or pull to refresh.")
                                .font(.caption).foregroundStyle(AppColor.boneDim)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("lab.news.scroll.local")
                .refreshable { await session.refresh("news") }
                .simultaneousGesture(pageSwipe)
            }.frame(maxWidth: .infinity, alignment: .topLeading)
            Rectangle().fill(AppColor.separator).frame(width: 1)
            VStack(alignment: .leading, spacing: 12) {
                heading("News", id: "general")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        status(session.news)
                        ForEach(newsArticles) { article in card(article, column: "general") }
                        if newsArticles.isEmpty && !session.news.loading {
                            Text("No recent team stories are available. Pull to refresh.")
                                .font(.caption).foregroundStyle(AppColor.boneDim)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("lab.news.scroll.general")
                .refreshable { await session.refresh("news") }
                .simultaneousGesture(pageSwipe)
            }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 20).onEnded { value in
            guard !typeSize.isAccessibilitySize,
                  abs(value.translation.width) >= 64,
                  abs(value.translation.width) > abs(value.translation.height) * 1.35 else { return }
            navigate(value.translation.width < 0 ? 1 : -1)
        }
    }

    private func heading(_ text: String, id: String) -> some View {
        VStack(spacing: 8) {
            Text(text).font(.headline.bold()).foregroundStyle(AppColor.bone)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("lab.news.heading.\(id)")
            Rectangle().fill(AppColor.amber).frame(height: 2)
        }
    }
    @ViewBuilder private var pressStatus: some View {
        if session.localPress.contains(where: { $0.section.loading && $0.section.value == nil }) {
            ProgressView("Loading…").font(.caption)
        }
        let failed = session.localPress.filter { $0.section.error != nil }
        if !failed.isEmpty {
            Text("\(failed.count) \(failed.count == 1 ? "source" : "sources") unavailable." + (failed.contains { $0.section.value?.isEmpty == false } ? " Showing saved stories." : ""))
                .font(.caption2).foregroundStyle(AppColor.amber)
                .accessibilityLabel("Unavailable sources: " + failed.map { $0.source.name }.joined(separator: ", "))
        } else if session.localPress.contains(where: { $0.section.savedSnapshot }) {
            Text("Saved stories").font(.caption2).foregroundStyle(AppColor.boneDim)
        }
    }
    @ViewBuilder private func status(_ section: NBASection<[NBANewsItem]>) -> some View {
        if section.loading && section.value == nil { ProgressView("Loading…").font(.caption) }
        if let error = section.error {
            Text(error).font(.caption2).foregroundStyle(AppColor.amber)
        } else if section.savedSnapshot {
            Text("Saved stories").font(.caption2).foregroundStyle(AppColor.boneDim)
        }
    }
    private func card(_ article: NBANewsItem, column: String) -> some View {
        Button { articleURL = article.url } label: {
            VStack(alignment: .leading, spacing: isPhone ? 4 : 7) {
                if !isPhone { Text(article.source).font(.caption2.weight(.bold)).foregroundStyle(AppColor.amber) }
                Text(article.headline).font(.subheadline.weight(.semibold)).foregroundStyle(AppColor.bone)
                if let summary = article.summary, !summary.isEmpty, summary != article.headline {
                    Text(summary).font(isPhone ? .subheadline : .caption).foregroundStyle(AppColor.boneDim)
                        .lineLimit(isPhone && !typeSize.isAccessibilitySize ? 2 : nil)
                } else {
                    Text("Read the full story").font(.caption).foregroundStyle(AppColor.boneDim)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(isPhone ? "\(article.source) · \(article.publicationLabel)" : article.date.formatted(.dateTime.month(.abbreviated).day())).font(.caption2)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.caption2)
                }.foregroundStyle(AppColor.boneMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(AppColor.nightRaised)
            .overlay(alignment: .bottom) { Rectangle().fill(AppColor.separator).frame(height: 1) }
        }
        .buttonStyle(SwipeSafeLinkStyle()).accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("lab.news.article.\(column)")
    }
}

struct TeamXLink: View {
    let team: NBATeam

    var body: some View {
        if let url = team.socialSourceURL {
            Link(destination: url) {
                HStack(spacing: 6) {
                    Text(team.curatedXFeedTitle)
                    Image(systemName: "arrow.right")
                        .accessibilityHidden(true)
                }
                .font(.headline)
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("\(team.sport.key).social.teamLink")
        } else {
            Text("This team’s X link is unavailable.")
        }
    }
}

struct NBASocialView: View {
    let session: NBASession
    @Binding var teamID: String
    @SceneStorage("hub.social.postOrder") private var mode = NBASocial.Mode.recent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    private var moderation: HubBallSocialModeration { .shared }

    private var expanded: Bool { typeSize.usesExpandedReadingLayout }
    private var feed: NBASocialFeed? {
        guard let value = session.social.value, value.teamID == session.team.id, value.permitted else { return nil }
        return value
    }

    private var xDestination: URL {
        session.team.socialSourceURL ?? NBASocial.searchURL(team: session.team, recent: mode == .recent)
    }

    var body: some View {
        let posts = (feed?.posts(mode: mode, team: session.team.id) ?? []).filter { moderation.isVisible($0) }
        VStack(alignment: .leading, spacing: 8) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "social", showsScopes: false) {
                Picker("Post order", selection: $mode) {
                    Text("Recent").tag(NBASocial.Mode.recent)
                    Text("Most liked").tag(NBASocial.Mode.popular)
                }
                .pickerStyle(.segmented)
                .accessibilityHint("Most liked shows posts from the past 24 hours")
                .accessibilityIdentifier("lab.social.order")
            }

            HStack {
                Label("Bluesky", systemImage: "cloud.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HubBallTheme.textTertiary)
                Spacer()
                Link(destination: xDestination) {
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
                .accessibilityIdentifier("lab.social.moreOnX")
            }
            .padding(.horizontal, 4)

            if session.social.loading && feed == nil {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading Bluesky posts…")
                        .font(.subheadline)
                        .foregroundStyle(HubBallTheme.textSecondary)
                }
                .padding(.vertical, 12)
            }
            if let error = session.social.error {
                Text(error).font(.caption).foregroundStyle(AppColor.amber)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(posts) { post in postCard(post, likesDate: feed?.likesDate) }
                    if posts.isEmpty && !session.social.loading && session.social.error == nil {
                        Text(mode == .recent
                             ? "No recent Bluesky posts found for \(session.team.name)."
                             : "No Bluesky posts with likes in the past 24 hours.")
                            .font(.subheadline)
                            .foregroundStyle(HubBallTheme.textSecondary)
                            .padding(.vertical, 8)
                    }
                    Link(destination: xDestination) {
                        HStack {
                            Text(session.team.curatedXFeedTitle)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.footnote.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(HubBallTheme.accentBlue)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .hubBallGlassCard(cornerRadius: 12)
                    }
                    .padding(.top, 4)
                    .accessibilityIdentifier("lab.social.footerMoreOnX")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("lab.social.scroll.\(mode.rawValue)")
            .refreshable { await session.refresh("social") }
            .id(mode)
        }
    }

    private func postCard(_ post: NBASocialPost, likesDate: Date?) -> some View {
        Link(destination: post.url) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    authorAvatar(post)
                    Text(post.author)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HubBallTheme.textPrimary)
                        .lineLimit(expanded ? nil : 1)
                        .layoutPriority(1)
                    if !post.handle.isEmpty {
                        Text("@\(post.handle)")
                            .font(.caption)
                            .foregroundStyle(HubBallTheme.textTertiary)
                            .lineLimit(expanded ? nil : 1)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(post.text)
                            .font(expanded ? .body : .subheadline)
                            .foregroundStyle(HubBallTheme.textPrimary)
                            .lineLimit(expanded ? nil : 4)
                            .fixedSize(horizontal: false, vertical: true)
                        if let quote = post.quotedText, !quote.isEmpty {
                            quotedPost(post, text: quote)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let media = post.media, let url = URL.safeWeb(media) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { HubBallTheme.elevatedSurface }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    }
                }
                HStack(spacing: 12) {
                    Text(post.published, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .foregroundStyle(HubBallTheme.textTertiary)
                        .accessibilityIdentifier("lab.social.postDate.\(post.id)")
                    if let likes = post.likes, likesDate != nil {
                        Label(likes == 1 ? "1 like" : "\(likes.formatted()) likes", systemImage: "heart.fill")
                            .foregroundStyle(HubBallTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .foregroundStyle(HubBallTheme.accentBlue)
                }.font(.caption2)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubBallGlassCard(cornerRadius: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(SwipeSafeLinkStyle())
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
        .accessibilityIdentifier("lab.social.post.\(post.id)")
    }

    private func authorAvatar(_ post: NBASocialPost) -> some View {
        AsyncImage(url: URL.safeWeb(post.avatar ?? "")) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(HubBallTheme.textTertiary)
        }
        .frame(width: expanded ? 28 : 22, height: expanded ? 28 : 22)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func quotedPost(_ post: NBASocialPost, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let author = post.quotedAuthor, !author.isEmpty {
                Text(author + (post.quotedHandle.flatMap { $0.isEmpty ? nil : "  @\($0)" } ?? ""))
                    .font(.caption2.bold())
                    .foregroundStyle(HubBallTheme.textSecondary)
            }
            Text(text)
                .font(expanded ? .subheadline : .caption)
                .foregroundStyle(HubBallTheme.textSecondary)
                .lineLimit(expanded ? nil : 2)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HubBallTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
