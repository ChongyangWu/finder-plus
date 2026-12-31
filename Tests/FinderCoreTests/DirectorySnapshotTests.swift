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
    func testExpandedDirectoryTreeIncludesFilesAndNestedSelection() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let a = makeEntry(root, "A", folder: true)
        let b = makeEntry(a.url, "B", folder: true)
        let file = makeEntry(b.url, "document.txt")
        let sibling = makeEntry(root, "standalone.txt")
        let snapshot = makeSnapshot([sibling, a])
        var tree = DirectoryTree()

        tree.set(.loaded(makeSnapshot([b])), at: a.url)
        tree.set(.loaded(makeSnapshot([file])), at: b.url)
        XCTAssertEqual(tree.visibleEntries(in: snapshot), [a, b, file, sibling])
        XCTAssertEqual(tree.visibleCount(root: root, snapshot: snapshot), 4)
        XCTAssertEqual(tree.entry(for: file.url, root: root, snapshot: snapshot), file)

        tree.collapse(a.url)
        XCTAssertEqual(tree.visibleEntries(in: snapshot), [a, sibling])
        XCTAssertEqual(tree.visibleCount(root: root, snapshot: snapshot), 2)
        XCTAssertNil(tree.entry(for: file.url, root: root, snapshot: snapshot))
        XCTAssertTrue(tree.branches.isEmpty)
    }

    func testTreeIgnoresBranchesOutsideVisibleRootAndSymbolicLinks() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let folder = makeEntry(root, "A", folder: true)
        let file = makeEntry(folder.url, "file.txt")
        var tree = DirectoryTree()
        tree.set(.loaded(makeSnapshot([file])), at: folder.url)
        let empty = makeSnapshot([])
        XCTAssertNil(tree.entry(for: file.url, root: root, snapshot: empty))
        XCTAssertEqual(tree.visibleCount(root: root, snapshot: empty), 0)

        let link = FileEntry(url: folder.url, name: folder.name, isDirectory: true,
                             isSymbolicLink: true, isHidden: false, size: 0,
                             modified: .distantPast, kind: "链接")
        let linked = makeSnapshot([link])
        XCTAssertNil(tree.entry(for: file.url, root: root, snapshot: linked))
        XCTAssertEqual(tree.visibleEntries(in: linked), [link])
    }

    func testCollapsingFolderDoesNotRemoveSimilarSiblingPath() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let a = makeEntry(root, "A", folder: true)
        let ab = makeEntry(root, "AB", folder: true)
        let file = makeEntry(ab.url, "file.txt")
        var tree = DirectoryTree()
        tree.set(.loading, at: a.url)
        tree.set(.loaded(makeSnapshot([file])), at: ab.url)
        tree.collapse(a.url)
        XCTAssertEqual(tree.entry(for: file.url, root: root, snapshot: makeSnapshot([a, ab])), file)
    }

    func testPruningRemovesDeletedBranchesButWaitsForLoadingParent() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let folder = makeEntry(root, "A", folder: true)
        let child = makeEntry(folder.url, "B", folder: true)
        var tree = DirectoryTree()
        tree.set(.loading, at: folder.url)
        tree.set(.loaded(makeSnapshot([])), at: child.url)
        XCTAssertTrue(tree.prune(root: root, snapshot: makeSnapshot([folder])).isEmpty)
        tree.set(.loaded(makeSnapshot([])), at: folder.url)
        XCTAssertEqual(tree.prune(root: root, snapshot: makeSnapshot([folder])), [child.url.path])
        XCTAssertEqual(tree.prune(root: root, snapshot: makeSnapshot([])), [folder.url.path])
        XCTAssertTrue(tree.branches.isEmpty)
        XCTAssertTrue(tree.branchRevisions.isEmpty)
    }

    func testFolderRelationshipsMatchComponentsInEitherDirection() {
        let root = URL(fileURLWithPath: "/demo/A", isDirectory: true)
        let child = root.appendingPathComponent("B", isDirectory: true)
        let sibling = URL(fileURLWithPath: "/demo/AB", isDirectory: true)
        XCTAssertTrue(ExplorerPath.isRelated(root, child))
        XCTAssertTrue(ExplorerPath.isRelated(child, root))
        XCTAssertFalse(ExplorerPath.isRelated(root, sibling))
    }

    func testDirectorySelectionNormalizesURLDirectoryMarker() {
        let root = URL(fileURLWithPath: "/demo", isDirectory: true)
        let folder = makeEntry(root, "Folder", folder: true)
        let equivalent = URL(fileURLWithPath: folder.url.path, isDirectory: false)
        let snapshot = makeSnapshot([folder])
        XCTAssertEqual(snapshot.entry(for: equivalent), folder)
        XCTAssertEqual(snapshot.visible([equivalent]), [folder.id])
        XCTAssertEqual(snapshot.selectedEntries([equivalent, folder.id]), [folder])
    }

    private func makeSnapshot(_ entries: [FileEntry]) -> DirectorySnapshot {
        DirectorySnapshot(entries: entries, query: "", field: .name, ascending: true)
    }

    private func makeEntry(_ parent: URL, _ name: String, folder: Bool = false) -> FileEntry {
        FileEntry(url: parent.appendingPathComponent(name, isDirectory: folder), name: name,
                  isDirectory: folder, isSymbolicLink: false, isHidden: false, size: 0,
                  modified: .distantPast, kind: folder ? "文件夹" : "文件")
    }
}
