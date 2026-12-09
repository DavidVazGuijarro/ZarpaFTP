import SwiftUI

struct HelpView: View {
    @State private var selection: String? = HelpContent.articles.first?.id
    @State private var query = ""
    @ObservedObject private var settings = AppSettings.shared

    private var filtered: [HelpArticle] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return HelpContent.articles }
        return HelpContent.articles.filter { $0.searchableText.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $selection) { article in
                Label(LocalizedStringKey(article.title), systemImage: article.symbol)
                    .tag(article.id)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } detail: {
            if let article = filtered.first(where: { $0.id == selection }) ?? filtered.first {
                ArticleView(article: article, highlight: query)
                    .id(article.id)
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Buscar en la ayuda")
        .frame(minWidth: 760, minHeight: 500)
        .navigationTitle("Ayuda de ZarpaFTP")
        .tint(settings.theme.color)
        .preferredColorScheme(settings.appearance.colorScheme)
        .onChange(of: query) {
            if let first = filtered.first, !filtered.contains(where: { $0.id == selection }) {
                selection = first.id
            }
        }
    }
}

private struct ArticleView: View {
    let article: HelpArticle
    let highlight: String
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: article.symbol)
                        .font(.title)
                        .foregroundStyle(settings.theme.color)
                    Text(LocalizedStringKey(article.title)).font(.largeTitle.bold())
                }
                .padding(.bottom, 4)
                ForEach(Array(article.blocks.enumerated()), id: \.offset) { _, block in
                    render(block)
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func render(_ block: HelpBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(LocalizedStringKey(text))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let text):
            Text(LocalizedStringKey(text)).font(.title3.bold()).padding(.top, 8)
        case .steps(let items):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.callout.bold())
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(settings.theme.color, in: Circle())
                        Text(LocalizedStringKey(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(settings.theme.color).frame(width: 6, height: 6)
                        Text(LocalizedStringKey(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .tip(let text):
            callout(text, symbol: "lightbulb", color: settings.theme.color)
        case .warning(let text):
            callout(text, symbol: "exclamationmark.triangle", color: .orange)
        case .link(let title, let url, let symbol):
            Link(destination: url) {
                Label(title, systemImage: symbol)
            }
            .buttonStyle(.link)
        case .shortcuts(let rows):
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(LocalizedStringKey(row.keys))
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        Text(LocalizedStringKey(row.action))
                    }
                }
            }
        }
    }

    private func callout(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).font(.title3)
            Text(LocalizedStringKey(text)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
