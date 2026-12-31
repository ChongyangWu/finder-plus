import Foundation

/// Only expanded folders have branch state. Every lookup validates the visible
/// ancestor chain, so cached children cannot be acted on after collapse or removal.
public struct DirectoryTree: Sendable {
    public enum Branch: Sendable {
        case loading
        case loaded(DirectorySnapshot)
        case failed(String)
    }

    public private(set) var branches: [String: Branch] = [:]
    public private(set) var revision = UUID()

    public init() {}

    public mutating func set(_ branch: Branch, at folder: URL) {
        branches[folder.path] = branch
        revision = UUID()
    }

    public mutating func collapse(_ folder: URL) {
        let prefix = folder.path + "/"
        branches = branches.filter { $0.key != folder.path && !$0.key.hasPrefix(prefix) }
        revision = UUID()
    }

    public func entry(for url: URL, root: URL, snapshot: DirectorySnapshot) -> FileEntry? {
        if let entry = snapshot.entry(for: url) { return entry }
        guard let components = ExplorerPath.relativeComponents(root: root, target: url),
              components.count > 1 else { return nil }
        var parent = root
        var current = snapshot
        for component in components.dropLast() {
            let folder = parent.appendingPathComponent(component, isDirectory: true)
            guard let entry = current.entry(for: folder), entry.isDirectory, !entry.isSymbolicLink,
                  case .loaded(let children)? = branches[folder.path] else { return nil }
            parent = folder
            current = children
        }
        return current.entry(for: url)
    }

    public func visibleCount(root: URL, snapshot: DirectorySnapshot) -> Int {
        branches.reduce(snapshot.rows.count) { count, element in
            let (path, branch) = element
            guard case .loaded(let children) = branch,
                  let folder = entry(for: URL(fileURLWithPath: path, isDirectory: true),
                                     root: root, snapshot: snapshot),
                  folder.isDirectory, !folder.isSymbolicLink else { return count }
            return count + children.rows.count
        }
    }

    public func visibleEntries(in snapshot: DirectorySnapshot) -> [FileEntry] {
        var result: [FileEntry] = []
        var stack = Array(snapshot.rows.reversed())
        while let entry = stack.popLast() {
            result.append(entry)
            if entry.isDirectory, !entry.isSymbolicLink,
               case .loaded(let children)? = branches[entry.url.path] {
                stack.append(contentsOf: children.rows.reversed())
            }
        }
        return result
    }
}
