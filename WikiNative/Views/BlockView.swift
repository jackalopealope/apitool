import SwiftUI

enum WikiLinkURL {
    static func article(_ title: String) -> URL? {
        URL(string: "wikinative://article/\(encode(title))")
    }

    static func external(_ urlString: String) -> URL? {
        URL(string: "wikinative://external/\(encode(urlString))")
    }

    static func anchor(_ anchor: String) -> URL? {
        URL(string: "wikinative://anchor/\(encode(anchor))")
    }

    static func decodePath(_ url: URL) -> String {
        var path = url.path
        if path.hasPrefix("/") { path = String(path.dropFirst()) }
        return path.removingPercentEncoding ?? path
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }
}

struct BlockView: View {
    let block: ArticleBlock
    var savedID: UUID?

    @AppStorage(SettingsKey.textScale) private var textScale: Double = 1.0

    var body: some View {
        content
            .id(block.scrollID)
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .paragraph:
            Text(attributed(block.runs, baseSize: 17))
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .heading:
            Text(attributed(block.runs, baseSize: headingSize))
                .fontWeight(.bold)
                .padding(.top, block.level <= 2 ? 14 : 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .list:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text(block.ordered ? "\(index + 1)." : "•")
                            .font(.system(size: 17 * textScale))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 22, alignment: .trailing)
                        Text(attributed(item, baseSize: 17))
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .quote:
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 4)
                Text(attributed(block.runs, baseSize: 17))
                    .italic()
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .image:
            if let url = block.imageURL {
                VStack(alignment: .leading, spacing: 6) {
                    CachedImageView(urlString: url, savedID: savedID, caption: block.caption.map(\.text).joined())
                    if !block.caption.isEmpty {
                        Text(attributed(block.caption, baseSize: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .keyValue:
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(block.pairs.enumerated()), id: \.offset) { index, pair in
                    HStack(alignment: .top, spacing: 10) {
                        Text(pair.key)
                            .font(.system(size: 15 * textScale, weight: .semibold))
                            .frame(maxWidth: 130, alignment: .leading)
                        Text(pair.value)
                            .font(.system(size: 15 * textScale))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 6)
                    if index < block.pairs.count - 1 {
                        Divider()
                    }
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        case .table:
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(block.rows.enumerated()), id: \.offset) { rowIndex, row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: 14 * textScale, weight: rowIndex == 0 ? .semibold : .regular))
                                    .frame(minWidth: 110, maxWidth: 200, alignment: .leading)
                                    .padding(6)
                            }
                        }
                        Divider()
                    }
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        case .hatnote:
            Text(attributed(block.runs, baseSize: 14))
                .italic()
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        case .references:
            VStack(alignment: .leading, spacing: 8) {
                Text("References")
                    .font(.system(size: 20 * textScale, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1).")
                            .font(.system(size: 14 * textScale))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 26, alignment: .trailing)
                        Text(attributed(item, baseSize: 14))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(referenceAnchor(at: index))
                }
            }
        case .disambiguationItem:
            HStack(alignment: .top, spacing: 8) {
                Text(attributed(block.runs, baseSize: 16))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var headingSize: Double {
        switch block.level {
        case 2: return 24
        case 3: return 20
        case 4: return 18
        default: return 17
        }
    }

    private func referenceAnchor(at index: Int) -> String {
        if index < block.referenceAnchors.count, !block.referenceAnchors[index].isEmpty {
            return block.referenceAnchors[index]
        }
        return "reference-\(index)"
    }

    private func attributed(_ runs: [TextRun], baseSize: Double) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var font = Font.system(size: baseSize * textScale * (run.isReference ? 0.78 : 1.0))
            if run.isBold { font = font.bold() }
            if run.isItalic { font = font.italic() }
            piece.font = font
            if let title = run.linkTitle, let url = WikiLinkURL.article(title) {
                piece.link = url
                piece.foregroundColor = .accentColor
            } else if let external = run.externalURL, let url = WikiLinkURL.external(external) {
                piece.link = url
                piece.foregroundColor = .accentColor
            } else if let anchor = run.anchor, let url = WikiLinkURL.anchor(anchor) {
                piece.link = url
                piece.foregroundColor = .accentColor
            }
            result += piece
        }
        return result
    }
}
