import SwiftUI

struct NBANewsView: View {
    let session: NBASession
    @Binding var teamID: String
    let navigate: (Int) -> Void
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
        VStack(alignment: .leading, spacing: 14) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "news", showsScopes: false)
                .overlay(alignment: .trailing) {
                    Menu {
                        ForEach(session.localPress) { paper in
                            Link(paper.source.name, destination: paper.source.url)
                        }
                    } label: {
                        Image(systemName: "newspaper").foregroundStyle(AppColor.amber).frame(width: 44, height: 44)
                    }.accessibilityLabel("Local Press sources").accessibilityIdentifier("lab.news.sources")
            }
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
        .sheet(isPresented: Binding(get: { articleURL != nil }, set: { if !$0 { articleURL = nil } })) {
            if let articleURL { SafariView(url: articleURL).ignoresSafeArea() }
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
            VStack(alignment: .leading, spacing: 7) {
                Text(article.source).font(.caption2.weight(.bold)).foregroundStyle(AppColor.amber)
                Text(article.headline).font(.subheadline.weight(.semibold)).foregroundStyle(AppColor.bone)
                if let summary = article.summary, !summary.isEmpty, summary != article.headline {
                    Text(summary).font(.caption).foregroundStyle(AppColor.boneDim)
                } else {
                    Text("Read the full story").font(.caption).foregroundStyle(AppColor.boneDim)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(article.date, format: .dateTime.month(.abbreviated).day()).font(.caption2)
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

struct NBASocialView: View {
    let session: NBASession
    @Binding var teamID: String
    @State private var mode: NBASocial.Mode = .recent
    @Environment(\.hubContentWidth) private var contentWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var expanded: Bool { dynamicTypeSize.usesExpandedReadingLayout }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: .constant(0), identifier: "social", showsScopes: false) {
                Picker("X posts", selection: $mode) {
                    ForEach(NBASocial.Mode.allCases, id: \.self) { value in
                        Text(value == .recent ? "Most recent" : "Most liked")
                            .accessibilityLabel(value.rawValue)
                            .tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("\(session.sport.key).social.mode")
            }
            if session.social.loading && session.social.value == nil { ProgressView("Getting the latest…") }
            if let error = session.social.error { Label(error, systemImage: "arrow.clockwise.circle").font(.caption).foregroundStyle(AppColor.amber) }
            if let feed = session.social.value, feed.permitted, feed.teamID == session.team.id {
                let posts = feed.posts(mode: mode, team: session.team.id)
                if posts.isEmpty {
                    Text(mode == .recent ? "No recent posts are available in this snapshot." : "No verified 24-hour like data is available in this snapshot.").nbaPanel()
                }
                LazyVStack(spacing: contentWidth >= 650 ? 8 : 0) {
                    ForEach(posts) { post in postCard(post, likesDate: feed.likesDate) }
                }
            } else if !session.team.hasSocialSource {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(session.team.name) on X").font(.title2.bold())
                    Text("Your X lists are not connected yet. Recent and most-liked posts will appear here once the lists are added.").foregroundStyle(AppColor.boneDim)
                }.nbaPanel()
            } else if !session.social.loading && session.social.error == nil {
                Text(mode == .recent ? "No recent posts are available." : "No verified 24-hour like data is available in this snapshot yet.").nbaPanel()
            }
            Link(destination: session.team.socialSourceURL ?? NBASocial.searchURL(team: session.team, recent: mode == .recent)) {
                Label(session.sport == .mlb && session.team.socialSourceURL != nil ? "Open team feed on X" : session.team.x?.listURL == nil ? "More on X" : "Open team list on X", systemImage: "arrow.up.right").font(.headline)
            }.foregroundStyle(AppColor.amber).padding(.top, 8)
        }
    }

    private func postCard(_ post: NBASocialPost, likesDate: Date?) -> some View {
        Link(destination: post.url) {
            HStack(alignment: .top, spacing: 6) {
                authorAvatar(post)
                VStack(alignment: .leading, spacing: 4) {
                    postMetadata(post)
                    Text(post.published, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                        .font(expanded ? .caption : .caption2)
                        .foregroundStyle(AppColor.ink.opacity(0.58))
                        .accessibilityIdentifier("lab.social.postDate.\(post.id)")
                    Text(post.text)
                        .font(expanded ? .body : .subheadline)
                        .lineSpacing(expanded ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    if let quote = post.quotedText, !quote.isEmpty {
                        quotedPost(post, text: quote)
                    }
                    if let media = post.media, let url = URL.safeWeb(media) {
                        GeometryReader { geometry in
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                ZStack { AppColor.nightRaised; ProgressView().tint(AppColor.red) }
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        }
                        .frame(height: expanded ? (contentWidth >= 650 ? 210 : 125) : (contentWidth >= 650 ? 160 : 100))
                        .clipShape(Rectangle())
                    }
                    postActions(post, likesDate: likesDate)
                }
            }
            .foregroundStyle(AppColor.ink)
            .padding(expanded ? 10 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.nightRaised)
            .clipShape(Rectangle())
            .overlay(alignment: .bottom) {
                if contentWidth < 650 { Rectangle().fill(AppColor.separator).frame(height: 1) }
            }
            .panelElevation()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lab.social.post.\(post.id)")
    }

    @ViewBuilder private func postActions(_ post: NBASocialPost, likesDate: Date?) -> some View {
        if expanded {
            VStack(alignment: .leading, spacing: 5) {
                likesLabel(post, date: likesDate)
                openLabel
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                likesLabel(post, date: likesDate)
                Spacer(minLength: 4)
                openLabel
            }
        }
    }

    @ViewBuilder private func likesLabel(_ post: NBASocialPost, date: Date?) -> some View {
        if let likes = post.likes, date != nil {
            Label("\(likes.formatted()) likes", systemImage: "heart.fill")
                .font(expanded ? .subheadline.weight(.bold) : .caption.weight(.semibold))
                .foregroundStyle(AppColor.red)
        }
    }

    private var openLabel: some View {
        Label("Open on X", systemImage: "arrow.up.right")
            .font(expanded ? .subheadline.weight(.bold) : .caption.weight(.semibold))
            .foregroundStyle(AppColor.navy)
    }

    @ViewBuilder private func postMetadata(_ post: NBASocialPost) -> some View {
        if expanded {
            VStack(alignment: .leading, spacing: 2) {
                Text(post.author).font(.headline.weight(.bold)).foregroundStyle(AppColor.navy)
                    .fixedSize(horizontal: false, vertical: true)
                Text("@\(post.handle)").font(.caption).foregroundStyle(AppColor.ink.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(post.author).font(.system(size: contentWidth >= 650 ? 15 : 13, weight: .bold)).foregroundStyle(AppColor.navy).lineLimit(1)
                Text("@\(post.handle)").font(.system(size: contentWidth >= 650 ? 12 : 10)).foregroundStyle(AppColor.ink.opacity(0.58)).lineLimit(1)
                Spacer(minLength: 2)
            }
        }
    }

    private func authorAvatar(_ post: NBASocialPost) -> some View {
        AsyncImage(url: URL.safeWeb(post.avatar ?? "")) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack { AppColor.nightRaised; Image(systemName: "person.fill").foregroundStyle(AppColor.navy.opacity(0.55)) }
        }
        .frame(width: expanded ? 34 : 28, height: expanded ? 34 : 28)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func quotedPost(_ post: NBASocialPost, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let author = post.quotedAuthor, !author.isEmpty {
                Text(author + (post.quotedHandle.flatMap { $0.isEmpty ? nil : "  @\($0)" } ?? ""))
                    .font(.system(size: contentWidth >= 650 ? 12 : 10, weight: .bold))
                    .foregroundStyle(AppColor.navy)
            }
            Text(text).font(expanded ? .subheadline : .caption).lineSpacing(expanded ? 2 : 1)
        }
        .padding(expanded ? 8 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColor.nightCell)
        .clipShape(Rectangle())
    }
}
