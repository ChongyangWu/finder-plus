#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// System file-type icons, reused across the tree, list and icon grid.
@MainActor
enum FileIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()

    static func icon(for url: URL, isDirectory: Bool = false) -> NSImage {
        let ext = url.pathExtension.lowercased()
        let useAppIcon = ext == "app"
        let key = (isDirectory ? "directory" : useAppIcon ? "app:\(url.path)" : "type:\(ext)") as NSString
        if let image = cache.object(forKey: key) { return image }

        let image: NSImage
        if isDirectory {
            image = NSWorkspace.shared.icon(for: .folder)
        } else if useAppIcon {
            // App bundles have their own icons. Other files use their type icon,
            // avoiding synchronous per-file filesystem accesses while scrolling.
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
#endif
