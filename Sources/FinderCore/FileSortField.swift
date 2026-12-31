import Foundation

public enum FileSortField: String, CaseIterable, Identifiable, Sendable {
    case name
    case modified
    case kind
    case size

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "名称"
        case .modified: return "修改日期"
        case .kind: return "种类"
        case .size: return "大小"
        }
    }

    fileprivate func compare(_ lhs: FileEntry, _ rhs: FileEntry) -> ComparisonResult {
        switch self {
        case .name:
            return lhs.name.localizedStandardCompare(rhs.name)
        case .modified:
            return lhs.modified.compare(rhs.modified)
        case .kind:
            return lhs.kind.localizedStandardCompare(rhs.kind)
        case .size:
            if lhs.size == rhs.size { return .orderedSame }
            return lhs.size < rhs.size ? .orderedAscending : .orderedDescending
        }
    }
}

public extension FileEntry {
    static func sorted(_ entries: [FileEntry], by field: FileSortField, ascending: Bool) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            // Folders stay grouped above files regardless of sort direction.
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            let primary = field.compare(lhs, rhs)
            if primary != .orderedSame {
                return primary == (ascending ? .orderedAscending : .orderedDescending)
            }
            let name = lhs.name.localizedStandardCompare(rhs.name)
            if name != .orderedSame { return name == .orderedAscending }
            return lhs.url.path < rhs.url.path
        }
    }
}
