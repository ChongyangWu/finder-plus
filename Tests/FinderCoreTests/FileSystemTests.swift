import XCTest
@testable import FinderCore
import Foundation

final class FileSystemTests: XCTestCase {
    func fixture() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    func testDirectoryAndHiddenItems() throws {
        let dir = try fixture(); defer { try? FileManager.default.removeItem(at: dir) }
        try Data("hello".utf8).write(to: dir.appendingPathComponent("report.txt"))
        try Data("secret".utf8).write(to: dir.appendingPathComponent(".hidden"))
        try FileSystem.createFolder(in: dir, name: "Documents")
        let normal = try FileSystem.directory(dir)
        XCTAssertEqual(Set(normal.map(\.name)), ["report.txt", "Documents"])
        XCTAssertEqual(normal.first(where: { $0.name == "report.txt" })?.size, 5)
        XCTAssertEqual(normal.first(where: { $0.name == "Documents" })?.isDirectory, true)
        XCTAssertEqual(try FileSystem.directory(dir, showHidden: true).count, 3)
    }

    func testHistoryAndForwardReset() {
        let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c")
        var history = NavigationHistory(a); history.visit(b)
        XCTAssertEqual(history.current.path, b.path)
        history.back(); XCTAssertEqual(history.current.path, a.path)
        history.forward(); XCTAssertEqual(history.current.path, b.path)
        history.back(); history.visit(c); XCTAssertFalse(history.canGoForward)
    }

    func testRenameAndTransferNeverOverwrite() throws {
        let dir = try fixture(); defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("a.txt"), other = dir.appendingPathComponent("existing.txt")
        try Data("one".utf8).write(to: source)
        try Data("two".utf8).write(to: other)
        XCTAssertThrowsError(try FileSystem.rename(source, to: "existing.txt"))
        XCTAssertEqual(try String(contentsOf: other), "two")
        XCTAssertThrowsError(try FileSystem.transfer(source, to: dir, move: false))
        let folder = try FileSystem.createFolder(in: dir, name: "Destination")
        let copied = try FileSystem.transfer(source, to: folder, move: false)
        XCTAssertEqual(try String(contentsOf: copied), "one")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertThrowsError(try FileSystem.transfer(source, to: folder, move: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testNamesPathsAndDescendants() throws {
        let dir = try fixture(); defer { try? FileManager.default.removeItem(at: dir) }
        let sub = try FileSystem.createFolder(in: dir, name: "sub")
        XCTAssertThrowsError(try FileSystem.transfer(dir, to: sub, move: true))
        XCTAssertThrowsError(try FileSystem.createFolder(in: dir, name: "../bad"))
        XCTAssertThrowsError(try FileSystem.createFolder(in: dir, name: " "))
        XCTAssertEqual(FileSystem.location("sub", relativeTo: dir).path, sub.path)
        XCTAssertEqual(FileSystem.ancestors(of: sub).first?.path, "/")
        XCTAssertEqual(FileSystem.ancestors(of: sub).last?.path, sub.path)
    }

    func testBatchPreflightPreventsPartialMoveFromDuplicateDestination() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try FileSystem.createFolder(in: root, name: "First")
        let second = try FileSystem.createFolder(in: root, name: "Second")
        let target = try FileSystem.createFolder(in: root, name: "Target")
        let a = first.appendingPathComponent("same.txt")
        let b = second.appendingPathComponent("same.txt")
        try Data("first".utf8).write(to: a)
        try Data("second".utf8).write(to: b)
        XCTAssertThrowsError(try FileSystem.transferBatch([a, b], to: target, move: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
        XCTAssertTrue(try FileSystem.directory(target).isEmpty)
    }

    func testSortingPreservesFoldersAndNaturalNames() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileSystem.createFolder(in: root, name: "Z-folder")
        try Data("x".utf8).write(to: root.appendingPathComponent("file2.txt"))
        try Data("y".utf8).write(to: root.appendingPathComponent("file10.txt"))
        let rows = try FileSystem.directory(root)
        XCTAssertEqual(FileEntry.sorted(rows, by: .name, ascending: true).map(\.name),
                       ["Z-folder", "file2.txt", "file10.txt"])
        XCTAssertEqual(FileEntry.sorted(rows, by: .name, ascending: false).map(\.name),
                       ["Z-folder", "file10.txt", "file2.txt"])
    }

    func testBatchRejectsParentAndChildSourcesBeforeMoving() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try FileSystem.createFolder(in: root, name: "Source")
        let child = folder.appendingPathComponent("child.txt")
        let target = try FileSystem.createFolder(in: root, name: "Destination")
        try Data("child".utf8).write(to: child)
        XCTAssertThrowsError(try FileSystem.transferBatch([folder, child], to: target, move: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: child.path))
        XCTAssertTrue(try FileSystem.directory(target).isEmpty)
    }

    func testCopyingSymbolicLinkDoesNotTraverseItsTarget() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = try FileSystem.createFolder(in: root, name: "Destination")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)

        let copied = try FileSystem.transfer(link, to: destination, move: false)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: copied.path), destination.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: link.path))
    }

    func testTransferRejectsDestinationThroughSymbolicLinkToSource() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try FileSystem.createFolder(in: root, name: "Source")
        let nested = try FileSystem.createFolder(in: source, name: "Nested")
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: nested)

        XCTAssertThrowsError(try FileSystem.transfer(source, to: alias, move: false))
        XCTAssertTrue(try FileSystem.directory(nested).isEmpty)
    }

    func testCaseOnlyRenamePreservesContentsAndActualName() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Report.txt")
        try Data("content".utf8).write(to: source)

        let renamed = try FileSystem.rename(source, to: "report.txt")
        XCTAssertEqual(try FileSystem.directory(root).map(\.name), ["report.txt"])
        XCTAssertEqual(try String(contentsOf: renamed), "content")
    }

    func testDanglingDestinationLinkIsNeverOverwritten() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        try Data("data".utf8).write(to: source)
        let target = root.appendingPathComponent("target.txt")
        let missing = root.appendingPathComponent("missing.txt")
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: missing)

        XCTAssertThrowsError(try FileSystem.rename(source, to: "target.txt"))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: target.path), missing.path)
        XCTAssertEqual(try String(contentsOf: source), "data")
    }

    #if os(macOS)
    func testTrashPreflightStopsBeforeTouchingExistingFile() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: source)
        XCTAssertThrowsError(try FileSystem.trashBatch([source, root.appendingPathComponent("missing.txt")]))
        XCTAssertEqual(try String(contentsOf: source), "keep")
    }
    #endif

}
