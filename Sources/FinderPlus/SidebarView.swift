#if os(macOS)
import AppKit
import Combine
import FinderCore
import SwiftUI

struct FolderShortcut: Identifiable, Sendable {
    let title: String
    let symbol: String
    let url: URL

    var id: String { url.path }

    init(_ title: String, _ symbol: String, _ url: URL) {
        self.title = title
        self.symbol = symbol
        self.url = url.standardizedFileURL
    }
}

/// Shared across windows and panes so pinning a folder immediately updates each
/// sidebar. Only local preferences and successfully visited directory paths persist.
@MainActor
final class SidebarStore: ObservableObject {
    static let shared = SidebarStore()

    @Published private(set) var favorites: [URL]
    @Published private(set) var recent: RecentFolders
    @Published private(set) var volumes: [FolderShortcut] = []
    @Published private(set) var cloud: FolderShortcut?
    private let defaults: UserDefaults
    private var refreshTask: Task<Void, Never>?

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = (defaults.stringArray(forKey: "favorites") ?? []).map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
        }
        recent = RecentFolders(urls: (defaults.stringArray(forKey: "recentFolders") ?? []).map {
            URL(fileURLWithPath: $0, isDirectory: true)
        })
    }

    var common: [FolderShortcut] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            FolderShortcut("个人文件夹", "house", home),
            FolderShortcut("桌面", "desktopcomputer", home.appendingPathComponent("Desktop", isDirectory: true)),
            FolderShortcut("文稿", "doc", home.appendingPathComponent("Documents", isDirectory: true)),
            FolderShortcut("下载", "arrow.down.circle", home.appendingPathComponent("Downloads", isDirectory: true)),
            FolderShortcut("应用程序", "app", URL(fileURLWithPath: "/Applications", isDirectory: true)),
            FolderShortcut("图片", "photo", home.appendingPathComponent("Pictures", isDirectory: true)),
            FolderShortcut("音乐", "music.note", home.appendingPathComponent("Music", isDirectory: true)),
            FolderShortcut("影片", "film", home.appendingPathComponent("Movies", isDirectory: true))
        ]
    }

    var systemLocations: [FolderShortcut] {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let fixed = [
            FolderShortcut("电脑", "internaldrive", root),
            FolderShortcut("用户", "person.2", URL(fileURLWithPath: "/Users", isDirectory: true)),
            FolderShortcut("废纸篓（个人）", "trash", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true))
        ]
        return fixed + (cloud.map { [$0] } ?? []) + volumes
    }

    var customShortcuts: [FolderShortcut] {
        favorites.map { url in
            (common + systemLocations).first { $0.id == url.path } ??
                FolderShortcut(url.path == "/" ? "电脑" : url.lastPathComponent, "folder", url)
        }
    }

    var commonShortcuts: [FolderShortcut] {
        let pinned = Set(favorites.map(\.path))
        return common.filter { !pinned.contains($0.id) }
    }

    var locationShortcuts: [FolderShortcut] {
        let pinned = Set(favorites.map(\.path))
        return systemLocations.filter { !pinned.contains($0.id) }
    }

    var recentShortcuts: [FolderShortcut] {
        let used = Set((common + systemLocations + customShortcuts).map(\.id))
        return recent.urls.filter { !used.contains($0.path) }.map {
            FolderShortcut($0.lastPathComponent, "clock", $0)
        }
    }

    func pin(_ url: URL) {
        let folder = url.standardizedFileURL
        guard !favorites.contains(where: { $0.path == folder.path }) else { return }
        favorites.append(folder)
        saveFavorites()
    }

    func unpin(_ url: URL) {
        favorites.removeAll { $0.path == url.path }
        saveFavorites()
    }

    func move(_ url: URL, by offset: Int) {
        guard let source = favorites.firstIndex(where: { $0.path == url.path }),
              favorites.indices.contains(source + offset) else { return }
        favorites.swapAt(source, source + offset)
        saveFavorites()
    }

    private func saveFavorites() {
        defaults.set(favorites.map(\.path), forKey: "favorites")
    }

    func recordVisit(_ url: URL) {
        #if DEBUG
        if DemoCapture.directory != nil { return }
        #endif
        var next = recent
        next.visit(url)
        guard next.urls != recent.urls else { return }
        recent = next
        defaults.set(recent.urls.map(\.path), forKey: "recentFolders")
    }

    func clearRecent() {
        recent.clear()
        defaults.removeObject(forKey: "recentFolders")
    }

    func refreshVolumes() {
        refreshTask?.cancel()
        refreshTask = Task {
            let result = await BackgroundWork.run(priority: .utility) { Self.readLocations() }
            guard !Task.isCancelled else { return }
            volumes = result.volumes
            cloud = result.cloud
        }
    }

    nonisolated private static func readLocations() -> (volumes: [FolderShortcut], cloud: FolderShortcut?) {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsLocalKey]
        let mounted = manager.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                options: [.skipHiddenVolumes]) ?? []
        var seen: Set<String> = ["/"]
        let disks = mounted.compactMap { url -> FolderShortcut? in
            guard url.path.hasPrefix("/Volumes/"), seen.insert(url.path).inserted else { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            let name = values?.volumeLocalizedName ?? url.lastPathComponent
            let symbol = values?.volumeIsLocal == false ? "network" :
                (values?.volumeIsInternal == true ? "internaldrive" : "externaldrive")
            return FolderShortcut(name, symbol, url)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        let cloudURL = manager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var directory: ObjCBool = false
        let cloud = manager.fileExists(atPath: cloudURL.path, isDirectory: &directory) && directory.boolValue ?
            FolderShortcut("iCloud Drive", "icloud", cloudURL) : nil
        return (disks, cloud)
    }
}

@MainActor
struct SidebarView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = SidebarStore.shared

    var body: some View {
        List(selection: Binding<String?>(
            get: { model.location.path },
            set: { path in
                if let path { model.openDirectory(URL(fileURLWithPath: path, isDirectory: true)) }
            }
        )) {
            Section {
                ForEach(store.customShortcuts) { item in
                    row(item)
                        .contextMenu {
                            Button("在新标签页中打开") { model.newTab(item.url) }
                            Divider()
                            Button("上移") { store.move(item.url, by: -1) }
                            Button("下移") { store.move(item.url, by: 1) }
                            Divider()
                            Button("从收藏移除") { store.unpin(item.url) }
                        }
                }
                if store.customShortcuts.isEmpty {
                    Text("添加常用文件夹").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("个人收藏")
                    Spacer()
                    Button(action: chooseFavorite) {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("添加收藏文件夹")
                    .accessibilityLabel("添加收藏文件夹")
                }
            }

            Section("常用位置") {
                ForEach(store.commonShortcuts) { item in
                    shortcut(item)
                }
            }

            if !store.recentShortcuts.isEmpty {
                Section {
                    ForEach(store.recentShortcuts) { item in shortcut(item) }
                } header: {
                    HStack {
                        Text("最近访问")
                        Spacer()
                        Button { store.clearRecent() } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("清除最近访问记录")
                        .accessibilityLabel("清除最近访问记录")
                    }
                }
            }

            Section("位置与磁盘") {
                ForEach(store.locationShortcuts) { item in shortcut(item) }
            }
        }
        .listStyle(.sidebar)
        .onAppear { store.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            store.refreshVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            store.refreshVolumes()
        }
    }

    private func row(_ item: FolderShortcut) -> some View {
        Label(item.title, systemImage: item.symbol)
            .lineLimit(1)
            .tag(item.id)
            .help(item.url.path)
    }

    private func shortcut(_ item: FolderShortcut) -> some View {
        row(item)
            .contextMenu {
                Button("在新标签页中打开") { model.newTab(item.url) }
                Button("添加到收藏") { store.pin(item.url) }
            }
    }

    private func chooseFavorite() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.location
        if panel.runModal() == .OK, let folder = panel.url {
            store.pin(folder)
        }
    }
}
#endif
