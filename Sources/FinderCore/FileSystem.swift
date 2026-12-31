import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

public struct FileEntry: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymbolicLink: Bool
    public let isHidden: Bool
    public let size: Int64
    public let modified: Date
    public let kind: String
    public var id: URL { url }
    public var displaySize: String {
        isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

public enum FileSystemError: LocalizedError {
    case invalidName
    case conflict(String)
    case notDirectory(String)
    case recursiveTransfer
    case sameLocation
    case invalidSource(String)
    case partialTransfer(completed: Int, reason: String)
    case partialTrash(completed: Int, reason: String)
    public var errorDescription: String? {
        switch self {
        case .invalidName: return "请输入有效的名称，不能包含 / 或使用 .、..。"
        case .conflict(let name): return "已存在同名项目：\(name)。未覆盖原文件。"
        case .notDirectory(let path): return "不是可访问的文件夹：\(path)"
        case .recursiveTransfer: return "不能将文件夹复制或移动到它自身内部。"
        case .sameLocation: return "源位置与目标位置相同。"
        case .invalidSource(let path): return "源项目不存在或不可访问：\(path)"
        case .partialTransfer(let completed, let reason):
            return "已经处理 \(completed) 个项目，操作中止：\(reason)"
        case .partialTrash(let completed, let reason):
            return "已将 \(completed) 个项目移到废纸篓，操作中止：\(reason)"
        }
    }
}

public enum FileSystem {
    public static func directory(_ url: URL, showHidden: Bool = false) throws -> [FileEntry] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let children = try fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: showHidden ? [] : [.skipsHiddenFiles]
        )
        var kinds: [String: String] = [:]
        return children.map { file in
            let values = try? file.resourceValues(forKeys: keys)
            let folder = values?.isDirectory == true && values?.isPackage != true
            let symlink = values?.isSymbolicLink == true
            let fileExtension = file.pathExtension.lowercased()
            let kind: String
            if symlink {
                kind = "替身 / 符号链接"
            } else if folder {
                kind = "文件夹"
            } else if let cached = kinds[fileExtension] {
                kind = cached
            } else {
                #if canImport(UniformTypeIdentifiers)
                kind = UTType(filenameExtension: fileExtension)?.localizedDescription
                    ?? (fileExtension.isEmpty ? "文件" : fileExtension.uppercased())
                #else
                kind = fileExtension.isEmpty ? "文件" : fileExtension.uppercased()
                #endif
                kinds[fileExtension] = kind
            }
            return FileEntry(
                url: file.standardizedFileURL,
                name: file.lastPathComponent,
                isDirectory: folder,
                isSymbolicLink: symlink,
                isHidden: values?.isHidden == true || file.lastPathComponent.hasPrefix("."),
                size: Int64(values?.fileSize ?? 0),
                modified: values?.contentModificationDate ?? .distantPast,
                kind: kind
            )
        }
    }

    public static func location(_ input: String, relativeTo directory: URL) -> URL {
        let text = (input as NSString).expandingTildeInPath
        if text.hasPrefix("/") { return URL(fileURLWithPath: text, isDirectory: true).standardizedFileURL }
        return directory.appendingPathComponent(text, isDirectory: true).standardizedFileURL
    }

    public static func validatedName(_ name: String) throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\u{0}"),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FileSystemError.invalidName }
        return name
    }

    private static func absent(_ url: URL, manager: FileManager) throws {
        if manager.fileExists(atPath: url.path) || (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw FileSystemError.conflict(url.lastPathComponent)
        }
    }

    @discardableResult
    public static func createFolder(in directory: URL, name: String) throws -> URL {
        let fm = FileManager.default
        let target = directory.appendingPathComponent(try validatedName(name), isDirectory: true)
        try absent(target, manager: fm)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        return target.standardizedFileURL
    }

    @discardableResult
    public static func rename(_ source: URL, to name: String) throws -> URL {
        let fm = FileManager.default
        let target = source.deletingLastPathComponent().appendingPathComponent(try validatedName(name)).standardizedFileURL
        if source.standardizedFileURL.path == target.path { return target }
        try absent(target, manager: fm)
        try fm.moveItem(at: source, to: target)
        return target
    }

    private static func transferDestination(_ source: URL, directory: URL, manager: FileManager) throws -> URL {
        let target = directory.appendingPathComponent(source.lastPathComponent).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FileSystemError.notDirectory(directory.path)
        }
        guard manager.fileExists(atPath: source.path) ||
                (try? manager.destinationOfSymbolicLink(atPath: source.path)) != nil else {
            throw FileSystemError.invalidSource(source.path)
        }

        let from = source.resolvingSymlinksInPath().standardizedFileURL.path
        let to = target.resolvingSymlinksInPath().standardizedFileURL.path
        if from == to { throw FileSystemError.sameLocation }
        let prefix = from.hasSuffix("/") ? from : from + "/"
        if to.hasPrefix(prefix) { throw FileSystemError.recursiveTransfer }
        try absent(target, manager: manager)
        return target
    }

    @discardableResult
    public static func transfer(_ source: URL, to directory: URL, move: Bool) throws -> URL {
        let manager = FileManager.default
        let target = try transferDestination(source, directory: directory, manager: manager)
        // FileManager refuses an existing destination even if it appears after the preflight.
        if move {
            try manager.moveItem(at: source, to: target)
        } else {
            try manager.copyItem(at: source, to: target)
        }
        return target
    }

    /// Preflight the full batch before any change. Mid-operation I/O failure can still produce
    /// partial completion; report the count rather than pretending all files were rolled back.
    @discardableResult
    public static func transferBatch(_ sources: [URL], to directory: URL, move: Bool) throws -> [URL] {
        let manager = FileManager.default
        var reservations = Set<String>()
        let volumeValues = try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        let caseSensitive = volumeValues?.volumeSupportsCaseSensitiveNames == true

        for source in sources {
            let target = try transferDestination(source, directory: directory, manager: manager)
            let normalized = target.lastPathComponent.precomposedStringWithCanonicalMapping
            let key = caseSensitive ? normalized : normalized.lowercased()
            guard reservations.insert(key).inserted else {
                throw FileSystemError.conflict(target.lastPathComponent)
            }
        }

        // Avoid parent/child selections in the same batch, e.g. from an external pasteboard.
        let paths = Set(sources.map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        for path in paths {
            var ancestor = URL(fileURLWithPath: path).deletingLastPathComponent()
            while ancestor.path != path {
                if paths.contains(ancestor.path) {
                    throw FileSystemError.recursiveTransfer
                }
                if ancestor.path == "/" { break }
                ancestor.deleteLastPathComponent()
            }
        }

        var completed: [URL] = []
        do {
            for source in sources {
                completed.append(try transfer(source, to: directory, move: move))
            }
            return completed
        } catch {
            if completed.isEmpty { throw error }
            throw FileSystemError.partialTransfer(completed: completed.count, reason: error.localizedDescription)
        }
    }

    public static func ancestors(of url: URL) -> [URL] {
        var current = url.standardizedFileURL
        var result = [current]
        while current.path != "/" {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path { break }
            result.append(parent)
            current = parent
        }
        return Array(result.reversed())
    }
}

