import Foundation

/// Immutable, indexed presentation of a directory. Rebuilt only when data,
/// filter or sort changes, never when the user merely selects a row.
public struct DirectorySnapshot: Sendable {
    public let revision: UUID
    public let rows: [FileEntry]
    private let indexes: [String: Int]

    public init(entries: [FileEntry], query: String, field: FileSortField, ascending: Bool) {
        revision = UUID()
        let filtered = query.isEmpty ? entries : entries.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
        rows = FileEntry.sorted(filtered, by: field, ascending: ascending)
        var lookup: [String: Int] = [:]
        lookup.reserveCapacity(rows.count)
        for (index, entry) in rows.enumerated() {
            lookup[entry.url.path] = index
        }
        indexes = lookup
    }

    public func index(for url: URL) -> Int? {
        indexes[url.path]
    }

    public func entry(for url: URL) -> FileEntry? {
        guard let index = index(for: url) else { return nil }
        return rows[index]
    }

    public func visible(_ selection: Set<URL>) -> Set<URL> {
        Set(selection.compactMap { entry(for: $0)?.id })
    }

    public func selectedEntries(_ selection: Set<URL>) -> [FileEntry] {
        Set(selection.compactMap { index(for: $0) }).sorted().map { rows[$0] }
    }
}
