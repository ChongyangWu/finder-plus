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
    /// Identifies the affected branches without rebuilding unrelated rows.
    public private(set) var branchRevisions: [String: UUID] = [:]

    public init() {}

    public mutating func set(_ branch: Branch, at folder: URL) {
        branches[folder.path] = branch
        branchRevisions[folder.path] = UUID()
        revision = UUID()
    }

    public mutating func collapse(_ folder: URL) {
        let prefix = folder.path + "/"
        let removed = Set(branches.keys.filter { $0 == folder.path || $0.hasPrefix(prefix) })
        remove(removed)
    }

    /// Drop stale cached branches after a directory refresh. A loading parent is
    /// inconclusive, so preserve its expanded descendants until the read finishes.
    @discardableResult
    public mutating func prune(root: URL, snapshot: DirectorySnapshot) -> Set<String> {
        let invalid = Set(branches.keys.filter { path in
            !mayContainBranch(path: path, root: root, snapshot: snapshot)
        })
        remove(invalid)
        return invalid
    }

    private mutating func remove(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        for path in paths {
            branches.removeValue(forKey: path)
            branchRevisions.removeValue(forKey: path)
        }
        revision = UUID()
    }

    private func mayContainBranch(path: String, root: URL, snapshot: DirectorySnapshot) -> Bool {
        let target = URL(fileURLWithPath: path, isDirectory: true)
        guard let components = ExplorerPath.relativeComponents(root: root, target: target),
              !components.isEmpty else { return false }
        var parent = root
        var current = snapshot
        for (index, component) in components.enumerated() {
            let folder = parent.appendingPathComponent(component, isDirectory: true)
            guard let entry = current.entry(for: folder), entry.isDirectory, !entry.isSymbolicLink,
                  let branch = branches[folder.path] else { return false }
            if index == components.count - 1 { return true }
            switch branch {
            case .loading: return true
            case .failed: return false
            case .loaded(let children): current = children
            }
            parent = folder
        }
        return false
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
