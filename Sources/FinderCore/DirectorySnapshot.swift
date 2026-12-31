import Foundation

/// Immutable, indexed presentation of a directory. Rebuilt only when data,
/// filter or sort changes, never when the user merely selects a row.
public struct DirectorySnapshot: Sendable {
    public let revision: UUID
    public let rows: [FileEntry]
    public let indexes: [URL: Int]

    public init(entries: [FileEntry], query: String, field: FileSortField, ascending: Bool) {
        revision = UUID()
        let filtered = query.isEmpty ? entries : entries.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
        rows = FileEntry.sorted(filtered, by: field, ascending: ascending)
        var lookup: [URL: Int] = [:]
        lookup.reserveCapacity(rows.count)
        for (index, entry) in rows.enumerated() {
            lookup[entry.id] = index
        }
        indexes = lookup
    }

    public func entry(for url: URL) -> FileEntry? {
        guard let index = indexes[url] else { return nil }
        return rows[index]
    }

    public func visible(_ selection: Set<URL>) -> Set<URL> {
        Set(selection.filter { indexes[$0] != nil })
    }

    public func selectedEntries(_ selection: Set<URL>) -> [FileEntry] {
        selection.compactMap { indexes[$0] }.sorted().map { rows[$0] }
    }
}
