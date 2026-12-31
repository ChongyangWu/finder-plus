import Foundation
import XCTest
@testable import FinderCore

final class DirectorySnapshotTests: XCTestCase {
    func testLargeDirectorySnapshotKeepsNaturalSortAndIndexedSelection() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let input = (0..<10_000).reversed().map { number in
            let name = "file\(number).txt"
            return FileEntry(
                url: root.appendingPathComponent(name),
                name: name,
                isDirectory: false,
                isSymbolicLink: false,
                isHidden: false,
                size: Int64(number),
                modified: .distantPast,
                kind: "文本"
            )
        }

        let snapshot = DirectorySnapshot(entries: input, query: "", field: .name, ascending: true)
        XCTAssertEqual(snapshot.rows.count, 10_000)
        XCTAssertEqual(snapshot.rows.first?.name, "file0.txt")
        XCTAssertEqual(snapshot.rows.last?.name, "file9999.txt")

        let chosen: Set<URL> = [
            root.appendingPathComponent("file2.txt"),
            root.appendingPathComponent("file9999.txt"),
            root.appendingPathComponent("missing.txt")
        ]
        XCTAssertEqual(snapshot.visible(chosen).count, 2)
        XCTAssertEqual(snapshot.selectedEntries(chosen).map(\.name), ["file2.txt", "file9999.txt"])
        XCTAssertEqual(snapshot.entry(for: root.appendingPathComponent("file9999.txt"))?.size, 9999)
    }

    func testFilteredSnapshotExcludesHiddenSelection() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let alpha = FileEntry(url: root.appendingPathComponent("Alpha"), name: "Alpha",
                              isDirectory: true, isSymbolicLink: false, isHidden: false,
                              size: 0, modified: .distantPast, kind: "文件夹")
        let beta = FileEntry(url: root.appendingPathComponent("Beta.txt"), name: "Beta.txt",
                             isDirectory: false, isSymbolicLink: false, isHidden: false,
                             size: 1, modified: .distantPast, kind: "文本")
        let snapshot = DirectorySnapshot(entries: [alpha, beta], query: "alp", field: .name, ascending: true)
        XCTAssertEqual(snapshot.rows, [alpha])
        XCTAssertEqual(snapshot.visible([alpha.id, beta.id]), [alpha.id])
    }

    func testExplorerNestedPathsUsePathComponents() {
        let root = URL(fileURLWithPath: "/Users/ann", isDirectory: true)
        XCTAssertEqual(ExplorerPath.relativeComponents(root: root, target: root), [])
        XCTAssertEqual(ExplorerPath.relativeComponents(root: root,
            target: URL(fileURLWithPath: "/Users/ann/Documents/Projects/2026")), ["Documents", "Projects", "2026"])
        XCTAssertNil(ExplorerPath.relativeComponents(root: root,
            target: URL(fileURLWithPath: "/Users/annex/Documents")))
    }

    func testSymbolicLinkIsMarkedWithoutRecursiveTraversal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("loop")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        let entry = try XCTUnwrap(FileSystem.directory(root).first(where: { $0.name == "loop" }))
        XCTAssertTrue(entry.isSymbolicLink)
    }
}
