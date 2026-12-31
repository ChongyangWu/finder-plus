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
    case overlappingSources
    case renameRecoveryRequired(path: String, reason: String)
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
        case .overlappingSources: return "选中的项目包含重复路径或父子目录，请调整选择后重试。"
        case .renameRecoveryRequired(let path, let reason):
            return "重命名未完成，原项目保留在：\(path)。原因：\(reason)"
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
        guard url.isFileURL else { throw FileSystemError.notDirectory(url.absoluteString) }
        try Task.checkCancellation()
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
        return try children.enumerated().map { index, file in
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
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

    private static func exists(_ url: URL, manager: FileManager) -> Bool {
        manager.fileExists(atPath: url.path) || (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func absent(_ url: URL, manager: FileManager) throws {
        if exists(url, manager: manager) {
            throw FileSystemError.conflict(url.lastPathComponent)
        }
    }

    @discardableResult
    public static func createFolder(in directory: URL, name: String) throws -> URL {
        guard directory.isFileURL else { throw FileSystemError.notDirectory(directory.absoluteString) }
        let fm = FileManager.default
        let target = directory.appendingPathComponent(try validatedName(name), isDirectory: true)
        try absent(target, manager: fm)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        return target.standardizedFileURL
    }

    private struct ItemIdentity: Hashable {
        let device: NSNumber
        let inode: NSNumber

        init?(_ url: URL, manager: FileManager) {
            guard let attributes = try? manager.attributesOfItem(atPath: url.path),
                  let device = attributes[.systemNumber] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
            self.device = device
            self.inode = inode
        }
    }

    @discardableResult
    public static func rename(_ source: URL, to name: String) throws -> URL {
        let manager = FileManager.default
        guard source.isFileURL, source.path != "/", exists(source, manager: manager) else {
            throw FileSystemError.invalidSource(source.path)
        }

        let parent = source.deletingLastPathComponent()
        let target = parent.appendingPathComponent(try validatedName(name)).standardizedFileURL
        if source.standardizedFileURL.path == target.path { return source.standardizedFileURL }

        if exists(target, manager: manager) {
            // Case-only renames of the same item on case-insensitive macOS volumes
            // are not overwrites. Use a unique intermediate name and recover on error.
            let volume = try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            let caseInsensitive = volume?.volumeSupportsCaseSensitiveNames == false
            guard caseInsensitive,
                  source.lastPathComponent.caseInsensitiveCompare(target.lastPathComponent) == .orderedSame,
                  let identity = ItemIdentity(source, manager: manager),
                  ItemIdentity(target, manager: manager) == identity else {
                throw FileSystemError.conflict(target.lastPathComponent)
            }

            let temporary = parent.appendingPathComponent(".finderplus-rename-\(UUID().uuidString)")
            try absent(temporary, manager: manager)
            try manager.moveItem(at: source, to: temporary)
            do {
                try absent(target, manager: manager)
                try manager.moveItem(at: temporary, to: target)
            } catch let renameError {
                do {
                    try absent(source, manager: manager)
                    try manager.moveItem(at: temporary, to: source)
                } catch {
                    throw FileSystemError.renameRecoveryRequired(path: temporary.path, reason: error.localizedDescription)
                }
                throw renameError
            }
        } else {
            try manager.moveItem(at: source, to: target)
        }
        return target.standardizedFileURL
    }

    private static func transferDestination(_ source: URL, directory: URL, manager: FileManager) throws -> URL {
        guard source.isFileURL, source.path != "/", exists(source, manager: manager) else {
            throw FileSystemError.invalidSource(source.path)
        }

        var isDirectory: ObjCBool = false
        guard directory.isFileURL, manager.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw FileSystemError.notDirectory(directory.path)
        }

        let destination = directory.resolvingSymlinksInPath().standardizedFileURL
        // Resolve only the source parent: a symbolic link is copied as a link,
        // not as the target directory. Identity checks also catch case aliases.
        let from = source.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(source.lastPathComponent).standardizedFileURL
        let target = directory.appendingPathComponent(source.lastPathComponent).standardizedFileURL
        let resolvedTarget = destination.appendingPathComponent(source.lastPathComponent).standardizedFileURL
        if from.path == resolvedTarget.path { throw FileSystemError.sameLocation }

        let isLink = (try? manager.destinationOfSymbolicLink(atPath: source.path)) != nil
        var sourceIsDirectory: ObjCBool = false
        if !isLink, manager.fileExists(atPath: source.path, isDirectory: &sourceIsDirectory),
           sourceIsDirectory.boolValue {
            let identity = ItemIdentity(source, manager: manager)
            if ancestors(of: destination).contains(where: { ancestor in
                if ancestor.path == from.path { return true }
                guard let identity else { return false }
                return ItemIdentity(ancestor, manager: manager) == identity
            }) {
                throw FileSystemError.recursiveTransfer
            }
        }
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

        // Check actual parent directories, including case aliases and symlinked
        // parent paths. A symlink itself is a leaf rather than its target.
        try validateDistinctSources(sources, manager: manager)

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

    private static func validateDistinctSources(_ sources: [URL], manager: FileManager) throws {
        let canonical = sources.map {
            $0.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent($0.lastPathComponent).standardizedFileURL
        }
        let paths = Set(canonical.map(\.path))
        guard paths.count == canonical.count else { throw FileSystemError.overlappingSources }
        let selectedDirectories = Set(canonical.compactMap { url -> ItemIdentity? in
            var isDirectory: ObjCBool = false
            guard (try? manager.destinationOfSymbolicLink(atPath: url.path)) == nil,
                  manager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return ItemIdentity(url, manager: manager)
        })
        var checkedAncestors = Set<String>()
        for url in canonical {
            for ancestor in ancestors(of: url).dropLast() {
                if paths.contains(ancestor.path) {
                    throw FileSystemError.overlappingSources
                }
                if !selectedDirectories.isEmpty, checkedAncestors.insert(ancestor.path).inserted,
                   let identity = ItemIdentity(ancestor, manager: manager), selectedDirectories.contains(identity) {
                    throw FileSystemError.overlappingSources
                }
            }
        }
    }

    #if os(macOS)
    /// Preflight every target before trashing any item. No permanent deletion.
    public static func trashBatch(_ sources: [URL]) throws {
        let manager = FileManager.default
        for source in sources {
            guard source.isFileURL, source.path != "/", exists(source, manager: manager) else {
                throw FileSystemError.invalidSource(source.path)
            }
        }
        try validateDistinctSources(sources, manager: manager)
        var completed = 0
        do {
            for source in sources {
                try manager.trashItem(at: source, resultingItemURL: nil)
                completed += 1
            }
        } catch {
            if completed == 0 { throw error }
            throw FileSystemError.partialTrash(completed: completed, reason: error.localizedDescription)
        }
    }
    #endif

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

