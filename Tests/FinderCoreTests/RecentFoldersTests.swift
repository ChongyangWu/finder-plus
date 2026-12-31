import Foundation
import XCTest
@testable import FinderCore

final class RecentFoldersTests: XCTestCase {
    func testHistoryIsBoundedAndRevisitingMovesToFront() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let a = root.appendingPathComponent("A", isDirectory: true)
        let b = root.appendingPathComponent("B", isDirectory: true)
        let c = root.appendingPathComponent("C", isDirectory: true)
        var history = RecentFolders(limit: 2)
        for url in [a, b, a, c] { history.visit(url) }
        XCTAssertEqual(history.urls.map(\.path), [c.path, a.path])
        history.clear()
        XCTAssertTrue(history.urls.isEmpty)
    }

    func testRestoredHistoryDeduplicatesAndPreservesOrder() {
        let a = URL(fileURLWithPath: "/demo/A", isDirectory: true)
        let b = URL(fileURLWithPath: "/demo/B", isDirectory: true)
        let history = RecentFolders(urls: [b, a, b], limit: 4)
        XCTAssertEqual(history.urls.map(\.path), [b.path, a.path])
    }
}
