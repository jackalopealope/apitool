import Foundation

enum Route: Hashable {
    case article(title: String, language: String)
    case saved(article: ParsedArticle, savedID: UUID)
    case search
}
