import Foundation

/// Local-only, bounded history. Visiting a folder moves it to the front; path
/// normalization prevents alternate URL representations from producing duplicates.
public struct RecentFolders: Sendable {
    public private(set) var urls: [URL] = []
    public let limit: Int

    public init(urls: [URL] = [], limit: Int = 8) {
        self.limit = max(0, limit)
        for url in urls.reversed() { visit(url) }
    }

    public mutating func visit(_ url: URL) {
        let normalized = url.standardizedFileURL
        urls.removeAll { $0.path == normalized.path }
        urls.insert(normalized, at: 0)
        if urls.count > limit { urls.removeLast(urls.count - limit) }
    }

    public mutating func clear() {
        urls.removeAll()
    }
}
