import Foundation

public struct FileEntry: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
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
    case invalidName, conflict(String), notDirectory(String), recursiveTransfer, sameLocation
    public var errorDescription: String? {
        switch self {
        case .invalidName: return "请输入有效的名称，不能包含 / 或使用 .、..。"
        case .conflict(let name): return "已存在同名项目：\(name)。未覆盖原文件。"
        case .notDirectory(let path): return "不是可访问的文件夹：\(path)"
        case .recursiveTransfer: return "不能将文件夹复制或移动到它自身内部。"
        case .sameLocation: return "源位置与目标位置相同。"
        }
    }
}

public enum FileSystem {
    public static func directory(_ url: URL, showHidden: Bool = false) throws -> [FileEntry] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .nameKey,
                                        .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey]
        let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                  options: showHidden ? [] : [.skipsHiddenFiles])
        return children.map { file in
            let values = try? file.resourceValues(forKeys: keys)
            let folder = values?.isDirectory == true && values?.isPackage != true
            return FileEntry(url: file.standardizedFileURL, name: file.lastPathComponent,
                             isDirectory: folder, isHidden: values?.isHidden == true || file.lastPathComponent.hasPrefix("."),
                             size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate ?? .distantPast,
                             kind: values?.localizedTypeDescription ?? (folder ? "文件夹" : file.pathExtension.uppercased()))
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

    @discardableResult public static func createFolder(in directory: URL, name: String) throws -> URL {
        let fm = FileManager.default
        let target = directory.appendingPathComponent(try validatedName(name), isDirectory: true)
        try absent(target, manager: fm)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        return target.standardizedFileURL
    }

    @discardableResult public static func rename(_ source: URL, to name: String) throws -> URL {
        let fm = FileManager.default
        let target = source.deletingLastPathComponent().appendingPathComponent(try validatedName(name)).standardizedFileURL
        if source.standardizedFileURL.path == target.path { return target }
        try absent(target, manager: fm)
        try fm.moveItem(at: source, to: target)
        return target
    }

    @discardableResult public static func transfer(_ source: URL, to directory: URL, move: Bool) throws -> URL {
        let fm = FileManager.default
        let target = directory.appendingPathComponent(source.lastPathComponent).standardizedFileURL
        let src = source.resolvingSymlinksInPath().standardizedFileURL.path
        let dst = target.resolvingSymlinksInPath().standardizedFileURL.path
        if src == dst { throw FileSystemError.sameLocation }
        let prefix = src.hasSuffix("/") ? src : src + "/"
        if dst.hasPrefix(prefix) { throw FileSystemError.recursiveTransfer }
        try absent(target, manager: fm)
        if move { try fm.moveItem(at: source, to: target) }
        else { try fm.copyItem(at: source, to: target) }
        return target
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
