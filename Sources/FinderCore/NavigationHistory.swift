import Foundation

public struct NavigationHistory: Equatable, Sendable {
    public private(set) var current: URL
    public private(set) var past: [URL] = []
    public private(set) var future: [URL] = []
    public init(_ url: URL) { current = url.standardizedFileURL }
    public var canGoBack: Bool { !past.isEmpty }
    public var canGoForward: Bool { !future.isEmpty }
    public mutating func visit(_ url: URL) {
        let target = url.standardizedFileURL
        guard target.path != current.path else { return }
        past.append(current)
        current = target
        future.removeAll()
    }
    public mutating func back() {
        guard let previous = past.popLast() else { return }
        future.append(current)
        current = previous
    }
    public mutating func forward() {
        guard let next = future.popLast() else { return }
        past.append(current)
        current = next
    }
}
