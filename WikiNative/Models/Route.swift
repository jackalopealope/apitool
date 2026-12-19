import Foundation

enum Route: Hashable {
    case article(title: String, language: String)
    case saved(article: ParsedArticle, savedID: UUID)
    case search
    case entity(id: String)
    case savedEntity(entity: WDEntity, savedID: UUID)
    case commonsFile(file: CommonsFile)
    case savedCommons(file: CommonsFile, savedID: UUID)
}
