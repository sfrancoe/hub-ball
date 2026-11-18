import SwiftUI

struct XPostsView: View {
    @Environment(\.hubContentWidth) private var contentWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(TeamSession.self) private var session
    private var store: XPostsStore { session.xPosts }

    init(team: HubTeam) {
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.paleRed.ignoresSafeArea()

                Group {
                    if let feed = store.feed {
                        feedContent(feed)
                    } else if store.isLoading {
                        ProgressView("Loading X posts…")
                            .tint(AppColor.ink)
                            .foregroundStyle(AppColor.ink)
                    } else {
                        errorView
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }

        .onAppear { session.setVisible("xPosts", true) }
        .onDisappear { session.setVisible("xPosts", false) }
    }

    @ViewBuilder
    private func feedContent(_ feed: XFeed) -> some View {
        if usesExpandedReadingLayout {
            VStack(spacing: 0) {
                modePicker
                if store.selectedMode == .recent {
                    postsPage(feed.recent, feed: feed, mode: .recent)
                } else {
                    postsPage(feed.popular, feed: feed, mode: .liked)
                }
            }
        } else if contentWidth >= 720 {
            HStack(spacing: 0) {
                postsPage(feed.recent, feed: feed, mode: .recent, pinnedHeader: true)
                Divider().overlay(AppColor.rule)
                postsPage(feed.popular, feed: feed, mode: .liked, pinnedHeader: true)
            }
        } else {
            VStack(spacing: 0) {
                modePicker

                if store.selectedMode == .recent {
                    postsPage(feed.recent, feed: feed, mode: .recent)
                } else {
                    postsPage(feed.popular, feed: feed, mode: .liked)
                }
            }
        }
    }

    private var usesExpandedReadingLayout: Bool {
        dynamicTypeSize.usesExpandedReadingLayout
    }

    private var modePicker: some View {
        Group {
            if usesExpandedReadingLayout {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 8) {
                        ForEach(XFeedMode.allCases) { mode in
                            modeButton(mode)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(XFeedMode.allCases) { mode in
                        modeButton(mode)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func modeButton(_ mode: XFeedMode) -> some View {
        Button {
            store.selectedMode = mode
        } label: {
            Text(mode.title)
                .font(store.selectedMode == mode
                    ? .headline.weight(.black)
                    : .subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .frame(minWidth: usesExpandedReadingLayout ? 180 : 0, minHeight: usesExpandedReadingLayout ? 52 : 0)
                .padding(.vertical, usesExpandedReadingLayout ? 6 : 9)
                .foregroundStyle(store.selectedMode == mode ? AppColor.ink : AppColor.inkMuted)
                .overlay(alignment: .bottom) {
                    if store.selectedMode == mode {
                        Rectangle().fill(AppColor.accent).frame(height: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(store.selectedMode == mode ? .isSelected : [])
    }

    private func postsPage(
        _ posts: [XPost],
        feed: XFeed,
        mode: XFeedMode,
        pinnedHeader: Bool = false
    ) -> some View {
        VStack(spacing: 0) {
            if pinnedHeader {
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.title)
                        .font(.headline.weight(.black))
                    #if !HUB_NBA_PROTOTYPE
                    Text("Checked \(feed.checkedText)")
                        .font(.caption)
                        .foregroundStyle(AppColor.ink.opacity(0.8))
                    #endif
                }
                .foregroundStyle(AppColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            ScrollView {
                LazyVStack(spacing: contentWidth >= 650 ? 8 : 0) {
                    if !pinnedHeader {
                        feedHeader(feed, mode: mode)
                    }
                    #if HUB_NBA_PROTOTYPE
                    if posts.isEmpty && mode == .liked {
                        Text("No posts from the past 24 hours in the saved feed.")
                            .font(.subheadline)
                            .foregroundStyle(AppColor.inkMuted)
                            .padding(.vertical, 16)
                    }
                    #endif
                    ForEach(posts) { post in
                        postCard(post)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .foregroundStyle(AppColor.ink)
            }
            .refreshable {
                await store.load()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func feedHeader(_ feed: XFeed, mode: XFeedMode) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(mode.title)
                        .font(AppFont.body)
                .foregroundStyle(AppColor.ink)

            Spacer()

            #if !HUB_NBA_PROTOTYPE
            Text("Checked \(feed.checkedText)")
                        .font(AppFont.label)
                .foregroundStyle(AppColor.ink.opacity(0.8))
                .multilineTextAlignment(.trailing)
            #endif
        }
        .padding(.bottom, 8)
    }

    private func postCard(_ post: XPost) -> some View {
        HStack(alignment: .top, spacing: 6) {
            authorAvatar(post)

            VStack(alignment: .leading, spacing: 4) {
                postMetadata(post)

                Text(post.text)
                    .font(usesExpandedReadingLayout ? .body : .subheadline)
                    .lineSpacing(usesExpandedReadingLayout ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)

                if !post.quotedText.isEmpty {
                    quotedPost(post)
                }

                if let mediaURL = URL.safeWeb(post.media), !post.media.isEmpty {
                    GeometryReader { media in
                        AsyncImage(url: mediaURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            ZStack {
                                AppColor.nightRaised
                                ProgressView().tint(AppColor.red)
                            }
                        }
                        .frame(width: media.size.width, height: media.size.height)
                        .clipped()
                    }
                    .frame(height: usesExpandedReadingLayout
                        ? (contentWidth >= 650 ? 210 : 125)
                        : (contentWidth >= 650 ? 160 : 100))
                    .clipShape(Rectangle())
                }

                HStack {
                    Label("\(post.likes.formatted())", systemImage: "heart.fill")
                        .font(usesExpandedReadingLayout ? .subheadline.weight(.bold) : .caption.weight(.semibold))
                        .foregroundStyle(AppColor.red)

                    Spacer()

                    if let url = URL.safeWeb(post.url) {
                        Link(destination: url) {
                            Label("Open on X", systemImage: "arrow.up.right")
                                .font(usesExpandedReadingLayout ? .subheadline.weight(.bold) : .caption.weight(.semibold))
                                .foregroundStyle(AppColor.navy)
                        }
                    }
                }
            }
        }
        .padding(usesExpandedReadingLayout ? 10 : 8)
        .background(AppColor.nightRaised)
        .clipShape(Rectangle())
        .overlay(alignment: .bottom) {
            if contentWidth < 650 {
                Rectangle()
                    .fill(AppColor.separator)
                    .frame(height: 1)
            }
        }
        .panelElevation()
    }

    @ViewBuilder
    private func postMetadata(_ post: XPost) -> some View {
        if usesExpandedReadingLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(post.author)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppColor.navy)
                    .fixedSize(horizontal: false, vertical: true)
                #if HUB_NBA_PROTOTYPE
                Text("@\(post.handle)")
                    .font(.caption)
                    .foregroundStyle(AppColor.ink.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
                #else
                Text("@\(post.handle) · \(post.publishedText)")
                    .font(.caption)
                    .foregroundStyle(AppColor.ink.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
                #endif
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(post.author)
                    .font(.system(size: contentWidth >= 650 ? 15 : 13, weight: .bold))
                    .foregroundStyle(AppColor.navy)
                    .lineLimit(1)
                Text("@\(post.handle)")
                    .font(.system(size: contentWidth >= 650 ? 12 : 10))
                    .foregroundStyle(AppColor.ink.opacity(0.58))
                    .lineLimit(1)
                Spacer(minLength: 2)
                #if !HUB_NBA_PROTOTYPE
                Text(post.publishedText)
                    .font(.system(size: contentWidth >= 650 ? 12 : 9))
                    .foregroundStyle(AppColor.ink.opacity(0.58))
                    .lineLimit(1)
                #endif
            }
        }
    }

    private func authorAvatar(_ post: XPost) -> some View {
        AsyncImage(url: URL.safeWeb(post.avatar)) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            ZStack {
                AppColor.nightRaised
                Image(systemName: "person.fill")
                    .foregroundStyle(AppColor.navy.opacity(0.55))
            }
        }
        .frame(width: usesExpandedReadingLayout ? 34 : 28, height: usesExpandedReadingLayout ? 34 : 28)
        .clipShape(Circle())
    }

    private func quotedPost(_ post: XPost) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !post.quotedAuthor.isEmpty {
                Text("\(post.quotedAuthor)  @\(post.quotedHandle)")
                    .font(.system(size: contentWidth >= 650 ? 12 : 10, weight: .bold))
                    .foregroundStyle(AppColor.navy)
            }

            Text(post.quotedText)
                .font(usesExpandedReadingLayout ? .subheadline : .caption)
                .lineSpacing(usesExpandedReadingLayout ? 2 : 1)
        }
        .padding(usesExpandedReadingLayout ? 8 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColor.nightRaised)
        .clipShape(Rectangle())
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("X Posts Unavailable", systemImage: "wifi.exclamationmark")
        } description: {
            Text(store.errorMessage ?? "The X posts could not be loaded.")
        } actions: {
            Button("Try Again") {
                Task { await store.load() }
            }
            .buttonStyle(HubProminentButtonStyle())
            .tint(AppColor.red)
        }
    }
}

#Preview {
    XPostsView(team: .boston)

    .environment(TeamSession(team: .boston))
    .environment(AppModel())
}
