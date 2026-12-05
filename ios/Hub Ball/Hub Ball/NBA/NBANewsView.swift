import SwiftUI

struct NBANewsView: View {
    let session: NBASession
    @Binding var teamID: String
    let navigate: (Int) -> Void
    @State private var showsLocal = true
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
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
                Label("Open \(team.name) on X", systemImage: "arrow.up.right")
                    .font(.headline)
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("\(team.sport.key).social.teamLink")
        } else {
            Text("This team’s X link is unavailable.")
        }
    }
}

private enum XPostColor {
    static let card = Color(hubHex: "#E0E3E6")
    static let inset = Color(hubHex: "#CCD1D6")
    static let metadata = Color(hubHex: "#394149")
}

struct NBASocialView: View {
    let session: NBASession
    @Binding var teamID: String
    @SceneStorage("hub.social.postOrder") private var mode = NBASocial.Mode.recent
    @Environment(\.dynamicTypeSize) private var typeSize

    private var expanded: Bool { typeSize.usesExpandedReadingLayout }
    private var feed: NBASocialFeed? {
        guard let value = session.social.value, value.teamID == session.team.id, value.permitted else { return nil }
        return value
    }

    var body: some View {
        let posts = feed?.posts(mode: mode, team: session.team.id) ?? []
        VStack(alignment: .leading, spacing: 6) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "social", showsScopes: false) {
                Picker("Post order", selection: $mode) {
                    Text("Recent").tag(NBASocial.Mode.recent)
                    Text("Most liked").tag(NBASocial.Mode.popular)
                }
                .pickerStyle(.segmented)
                .accessibilityHint("Most liked shows posts from the past 24 hours")
                .accessibilityIdentifier("lab.social.order")
            }
            if session.social.loading && feed == nil { ProgressView("Loading posts…") }
            if let error = session.social.error {
                Text(error).font(.caption).foregroundStyle(AppColor.amber)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(posts) { post in postCard(post, likesDate: feed?.likesDate) }
                    if posts.isEmpty && !session.social.loading && session.social.error == nil {
                        Text(mode == .recent ? "No posts available." : "No posts with verified likes in the past 24 hours.")
                            .font(.caption).foregroundStyle(AppColor.boneDim)
                    }
                    if mode == .recent, let url = session.team.socialSourceURL {
                        Link("Open team on X", destination: url)
                            .font(.caption.weight(.semibold)).foregroundStyle(AppColor.amber)
                            .frame(minHeight: 44)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("lab.social.scroll.\(mode.rawValue)")
            .refreshable { await session.refresh("social") }
            .id(mode)
        }
    }

    private func postCard(_ post: NBASocialPost, likesDate: Date?) -> some View {
        Link(destination: post.url) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    authorAvatar(post)
                    Text(post.author).font(.caption.bold()).foregroundStyle(.black)
                        .lineLimit(expanded ? nil : 1).layoutPriority(1)
                    if !post.handle.isEmpty {
                        Text("@\(post.handle)").font(.caption2).foregroundStyle(XPostColor.metadata)
                            .lineLimit(expanded ? nil : 1)
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(post.text)
                            .font(expanded ? .body : .subheadline)
                            .lineLimit(expanded ? nil : 3)
                            .fixedSize(horizontal: false, vertical: true)
                        if let quote = post.quotedText, !quote.isEmpty {
                            quotedPost(post, text: quote)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let media = post.media, let url = URL.safeWeb(media) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { XPostColor.inset }
                        .frame(width: 52, height: 52)
                        .clipped()
                        .accessibilityHidden(true)
                    }
                }
                HStack(spacing: 10) {
                    Text(post.published, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                        .foregroundStyle(XPostColor.metadata)
                        .accessibilityIdentifier("lab.social.postDate.\(post.id)")
                    if let likes = post.likes, likesDate != nil {
                        Label(likes == 1 ? "1 like" : "\(likes.formatted()) likes", systemImage: "heart.fill")
                            .foregroundStyle(XPostColor.metadata)
                    }
                }.font(.caption2)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(XPostColor.card, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(SwipeSafeLinkStyle())
        .accessibilityIdentifier("lab.social.post.\(post.id)")
    }

    private func authorAvatar(_ post: NBASocialPost) -> some View {
        AsyncImage(url: URL.safeWeb(post.avatar ?? "")) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.fill").foregroundStyle(XPostColor.metadata)
        }
        .frame(width: expanded ? 28 : 20, height: expanded ? 28 : 20)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func quotedPost(_ post: NBASocialPost, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let author = post.quotedAuthor, !author.isEmpty {
                Text(author + (post.quotedHandle.flatMap { $0.isEmpty ? nil : "  @\($0)" } ?? ""))
                    .font(.caption2.bold()).foregroundStyle(XPostColor.metadata)
            }
            Text(text).font(expanded ? .subheadline : .caption)
                .lineLimit(expanded ? nil : 2)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(XPostColor.inset, in: RoundedRectangle(cornerRadius: 4))
    }
}
