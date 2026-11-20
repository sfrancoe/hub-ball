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
