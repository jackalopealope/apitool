import Foundation
import SwiftSoup

/// Converts MediaWiki parse-API HTML into native blocks.
/// No HTML is ever rendered as HTML: every block becomes SwiftUI views.
struct HTMLArticleParser {

    static func stripTags(_ html: String) -> String {
        var result = ""
        var inTag = false
        for ch in html {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { result.append(ch) }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parse(html: String, title: String, language: String, sections: [ArticleSection], isDisambiguation: Bool) throws -> ParsedArticle {
        let doc = try SwiftSoup.parse(html)

        let stripSelectors = [
            "script", "style", ".navbox", ".ambox", ".metadata", ".mw-editsection",
            ".noprint", ".sistersitebox", ".vertical-navbox", ".toc", ".mw-jump-link",
            ".catlinks", ".printfooter", ".mw-empty-elt", ".shortdescription",
            ".infobox-above", ".portal", ".sidebar-collapse", ".mbox-small"
        ]
        for selector in stripSelectors {
            try? doc.select(selector).remove()
        }

        let root = (try? doc.select("div.mw-parser-output").first()) ?? doc.body()
        var blocks: [ArticleBlock] = []
        if let root {
            for child in root.children().array() {
                walk(child, isDisambiguation: isDisambiguation, into: &blocks)
            }
        }

        let leadImage = blocks.first(where: { $0.kind == .image })?.imageURL
        let encodedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return ParsedArticle(
            title: title,
            displayTitle: title,
            language: language,
            blocks: blocks,
            sections: sections,
            leadImageURL: leadImage,
            isDisambiguation: isDisambiguation,
            sourceURL: "https://\(language).wikipedia.org/wiki/\(encodedTitle)"
        )
    }

    // MARK: - Block walking

    private func walk(_ element: Element, isDisambiguation: Bool, into blocks: inout [ArticleBlock]) {
        let tag = element.tagName().lowercased()
        let classes = classSet(element)

        switch tag {
        case "p":
            let runs = inlineRuns(element)
            if !runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(ArticleBlock(kind: .paragraph, runs: runs))
            }
        case "h2", "h3", "h4", "h5", "h6":
            let level = Int(tag.dropFirst()) ?? 2
            let runs = inlineRuns(element)
            let text = runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                blocks.append(ArticleBlock(kind: .heading, runs: runs, level: level, anchor: headingAnchor(element)))
            }
        case "ul", "ol":
            appendList(element, ordered: tag == "ol", isDisambiguation: isDisambiguation, into: &blocks)
        case "blockquote":
            let runs = inlineRuns(element)
            if !runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(ArticleBlock(kind: .quote, runs: runs))
            }
        case "figure":
            appendFigure(element, into: &blocks)
        case "table":
            appendTable(element, into: &blocks)
        case "dl":
            appendDefinitionList(element, into: &blocks)
        case "div", "section", "article", "main":
            if classes.contains("hatnote") || classes.contains("dablink") {
                let runs = inlineRuns(element)
                if !runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(ArticleBlock(kind: .hatnote, runs: runs))
                }
            } else if classes.contains("thumb") || classes.contains("tright") || classes.contains("tleft") || classes.contains("thumbinner") {
                appendFigure(element, into: &blocks)
            } else if classes.contains("reflist") || classes.contains("references") {
                appendReferences(container: element, into: &blocks)
            } else if classes.contains("infobox") {
                if let table = (try? element.select("table").first()) ?? nil {
                    appendTable(table, into: &blocks)
                } else {
                    for child in element.children().array() {
                        walk(child, isDisambiguation: isDisambiguation, into: &blocks)
                    }
                }
            } else {
                for child in element.children().array() {
                    walk(child, isDisambiguation: isDisambiguation, into: &blocks)
                }
            }
        default:
            for child in element.children().array() {
                walk(child, isDisambiguation: isDisambiguation, into: &blocks)
            }
        }
    }

    private func appendList(_ element: Element, ordered: Bool, isDisambiguation: Bool, into blocks: inout [ArticleBlock]) {
        let classes = classSet(element)
        if classes.contains("references") {
            appendReferences(container: element, into: &blocks)
            return
        }
        let items = element.children().array().filter { $0.tagName().lowercased() == "li" }
        var itemRuns: [[TextRun]] = []
        for li in items {
            let runs = inlineRuns(li)
            if !runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                itemRuns.append(runs)
            }
        }
        guard !itemRuns.isEmpty else { return }
        if isDisambiguation {
            for runs in itemRuns {
                blocks.append(ArticleBlock(kind: .disambiguationItem, runs: runs))
            }
        } else {
            blocks.append(ArticleBlock(kind: .list, items: itemRuns, ordered: ordered))
        }
    }

    private func appendReferences(container: Element, into blocks: inout [ArticleBlock]) {
        let items = (try? container.select("li").array()) ?? []
        var itemRuns: [[TextRun]] = []
        var anchors: [String] = []
        for li in items {
            let runs = inlineRuns(li)
            if runsPlainText(runs).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            itemRuns.append(runs)
            anchors.append((try? li.attr("id")) ?? "")
        }
        guard !itemRuns.isEmpty else { return }
        blocks.append(ArticleBlock(kind: .references, anchor: "references", items: itemRuns, referenceAnchors: anchors))
    }

    private func appendFigure(_ element: Element, into blocks: inout [ArticleBlock]) {
        guard let img = (try? element.select("img").first()) ?? nil else { return }
        guard let url = imageURL(from: img) else { return }
        var captionRuns: [TextRun] = []
        if let caption = (try? element.select("figcaption").first()) ?? (try? element.select(".thumbcaption").first()) ?? nil {
            captionRuns = inlineRuns(caption)
        }
        blocks.append(ArticleBlock(kind: .image, imageURL: url, caption: captionRuns))
    }

    private func appendTable(_ element: Element, into blocks: inout [ArticleBlock]) {
        let classes = classSet(element)
        let rows = (try? element.select("tr").array()) ?? []
        if classes.contains("infobox") {
            if let img = (try? element.select("img").first()) ?? nil, let url = imageURL(from: img) {
                var captionRuns: [TextRun] = []
                if let caption = (try? element.select(".infobox-caption").first()) ?? nil {
                    captionRuns = inlineRuns(caption)
                }
                blocks.append(ArticleBlock(kind: .image, imageURL: url, caption: captionRuns))
            }
            var pairs: [KeyValuePair] = []
            for row in rows {
                let header = (try? row.select("th").first()) ?? nil
                let cell = (try? row.select("td").first()) ?? nil
                let key = header.flatMap { try? $0.text() }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let value = cell.flatMap { try? $0.text() }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !key.isEmpty || !value.isEmpty {
                    pairs.append(KeyValuePair(key: key, value: value))
                }
            }
            if !pairs.isEmpty {
                blocks.append(ArticleBlock(kind: .keyValue, pairs: pairs))
            }
            return
        }
        var tableRows: [[String]] = []
        if let caption = (try? element.select("caption").first()) ?? nil,
           let captionText = try? caption.text(),
           !captionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tableRows.append([captionText.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        for row in rows {
            let cells = (try? row.select("th, td").array()) ?? []
            let texts = cells.map { ((try? $0.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            if texts.contains(where: { !$0.isEmpty }) {
                tableRows.append(texts)
            }
        }
        if !tableRows.isEmpty {
            blocks.append(ArticleBlock(kind: .table, rows: tableRows))
        }
    }

    private func appendDefinitionList(_ element: Element, into blocks: inout [ArticleBlock]) {
        var pairs: [KeyValuePair] = []
        var currentKey = ""
        for child in element.children().array() {
            let tag = child.tagName().lowercased()
            let text = ((try? child.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "dt" {
                currentKey = text
            } else if tag == "dd" {
                pairs.append(KeyValuePair(key: currentKey, value: text))
                currentKey = ""
            }
        }
        if !pairs.isEmpty {
            blocks.append(ArticleBlock(kind: .keyValue, pairs: pairs))
        }
    }

    // MARK: - Inline runs

    private struct InlineStyle {
        var bold = false
        var italic = false
        var linkTitle: String?
        var externalURL: String?
        var anchor: String?
        var isReference = false
    }

    private func inlineRuns(_ element: Element) -> [TextRun] {
        var runs: [TextRun] = []
        collectRuns(from: element, style: InlineStyle(), into: &runs)
        return mergeRuns(runs)
    }

    private func collectRuns(from node: Node, style: InlineStyle, into runs: inout [TextRun]) {
        if let textNode = node as? TextNode {
            let text = textNode.text()
            if !text.isEmpty {
                runs.append(TextRun(text: text, linkTitle: style.linkTitle, externalURL: style.externalURL,
                                    anchor: style.anchor, isBold: style.bold, isItalic: style.italic,
                                    isReference: style.isReference))
            }
            return
        }
        guard let element = node as? Element else { return }
        let tag = element.tagName().lowercased()
        var next = style

        switch tag {
        case "b", "strong":
            next.bold = true
        case "i", "em", "cite":
            next.italic = true
        case "br":
            runs.append(TextRun(text: "\n"))
            return
        case "img":
            return
        case "sup":
            if classSet(element).contains("reference") {
                if let link = (try? element.select("a").first()) ?? nil {
                    let href = (try? link.attr("href")) ?? ""
                    let text = ((try? link.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    runs.append(TextRun(text: text.isEmpty ? "[ref]" : text,
                                        anchor: fragment(from: href),
                                        isReference: true))
                }
                return
            }
        case "a":
            let href = (try? element.attr("href")) ?? ""
            if href.hasPrefix("#cite_note") || href.hasPrefix("#cite_ref") {
                next.anchor = fragment(from: href)
                next.isReference = true
            } else if href.hasPrefix("#") {
                next.anchor = fragment(from: href)
            } else if let title = internalTitle(from: href) {
                next.linkTitle = title
            } else if href.hasPrefix("http://") || href.hasPrefix("https://") || href.hasPrefix("//") {
                next.externalURL = href.hasPrefix("//") ? "https:" + href : href
            }
        default:
            break
        }

        for child in element.getChildNodes() {
            collectRuns(from: child, style: next, into: &runs)
        }
    }

    private func mergeRuns(_ runs: [TextRun]) -> [TextRun] {
        var merged: [TextRun] = []
        for run in runs {
            if var last = merged.last,
               last.linkTitle == run.linkTitle,
               last.externalURL == run.externalURL,
               last.anchor == run.anchor,
               last.isBold == run.isBold,
               last.isItalic == run.isItalic,
               last.isReference == run.isReference {
                last.text += run.text
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    private func runsPlainText(_ runs: [TextRun]) -> String {
        runs.map(\.text).joined()
    }

    // MARK: - Helpers

    private func classSet(_ element: Element) -> Set<String> {
        var result = Set<String>()
        if let names = try? element.classNames() {
            for name in names { result.insert(name) }
        }
        return result
    }

    private func headingAnchor(_ element: Element) -> String? {
        if let id = try? element.attr("id"), !id.isEmpty { return id }
        if let span = (try? element.select("span.mw-headline").first()) ?? nil,
           let id = try? span.attr("id"), !id.isEmpty {
            return id
        }
        return nil
    }

    private func imageURL(from img: Element) -> String? {
        var src = (try? img.attr("src")) ?? ""
        if src.isEmpty {
            src = (try? img.attr("data-src")) ?? ""
        }
        if src.hasPrefix("//") { src = "https:" + src }
        guard src.hasPrefix("http") else { return nil }
        // Skip tiny tracking/placeholder images.
        if let width = Int((try? img.attr("width")) ?? ""), width < 40 { return nil }
        return src
    }

    private func fragment(from href: String) -> String? {
        guard href.hasPrefix("#") else { return nil }
        let fragment = String(href.dropFirst())
        return fragment.removingPercentEncoding ?? fragment
    }

    private func internalTitle(from href: String) -> String? {
        var path = href
        if path.hasPrefix("//") { path = "https:" + path }
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            guard let url = URL(string: path), url.path.hasPrefix("/wiki/") else { return nil }
            path = url.path
        }
        guard path.hasPrefix("/wiki/") else { return nil }
        var title = String(path.dropFirst("/wiki/".count))
        if let hashIndex = title.firstIndex(of: "#") {
            title = String(title[..<hashIndex])
        }
        title = title.removingPercentEncoding ?? title
        title = title.replacingOccurrences(of: "_", with: " ")
        let blockedPrefixes = ["File:", "Image:", "Category:", "Special:", "Help:", "Wikipedia:", "Template:", "Portal:", "Talk:", "User:", "MediaWiki:", "Module:"]
        for prefix in blockedPrefixes where title.hasPrefix(prefix) {
            return nil
        }
        return title.isEmpty ? nil : title
    }
}
