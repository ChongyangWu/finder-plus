import Foundation

public enum ExplorerPath {
    /// Return only actual descendant components, not a string prefix match.
    /// E.g. /Users/annex is not inside /Users/ann.
    public static func relativeComponents(root: URL, target: URL) -> [String]? {
        let base = root.standardizedFileURL.pathComponents
        let destination = target.standardizedFileURL.pathComponents

        guard destination.starts(with: base) else {
            return nil
        }
        return Array(destination.dropFirst(base.count))
    }

    public static func isRelated(_ first: URL, _ second: URL) -> Bool {
        relativeComponents(root: first, target: second) != nil ||
            relativeComponents(root: second, target: first) != nil
    }
}
