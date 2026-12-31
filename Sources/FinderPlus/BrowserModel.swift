#if os(macOS)
import AppKit
import SwiftUI
import FinderCore

struct BrowserTab: Identifiable {
    let id = UUID()
    var history: NavigationHistory
    var search = ""
    var selection: Set<URL> = []
    var title: String { history.current.path == "/" ? "Macintosh HD" : history.current.lastPathComponent }
}

enum BrowserLayout: String, CaseIterable {
    case list
    case icons
}

enum NamePrompt: Identifiable {
    case folder(URL)
    case rename(URL)
    case goTo

    var id: String {
        switch self {
        case .folder: return "folder"
        case .rename: return "rename"
        case .goTo: return "goto"
        }
    }
    var title: String {
        switch self {
        case .folder: return "新建文件夹"
        case .rename: return "重新命名"
        case .goTo: return "前往文件夹"
        }
    }
}

@MainActor
final class BrowserModel: ObservableObject {
    @Published private(set) var tabs: [BrowserTab]
    @Published private(set) var activeID: UUID
    @Published private(set) var entries: [FileEntry] = [] {
        didSet {
            directoryRevision = UUID()
            refreshDisplay()
        }
    }
    @Published private(set) var directoryRevision = UUID()
    @Published private(set) var displaySnapshot = DirectorySnapshot(
        entries: [], query: "", field: .name, ascending: true
    )
    @Published private(set) var displaying = false
    @Published private(set) var tree = DirectoryTree()
    private var branchTasks: [String: Task<Void, Never>] = [:]
    private var branchTokens: [String: UUID] = [:]
    var selection: Set<URL> {
        get { tabs[activeIndex].selection }
        set { tabs[activeIndex].selection = newValue }
    }
    var query: String { tabs[activeIndex].search }
    @Published var sortField: FileSortField = .name {
        didSet { if oldValue != sortField { refreshDisplay(); reloadExpandedFolders(sortOnly: true) } }
    }
    @Published var sortAscending = true {
        didSet { if oldValue != sortAscending { refreshDisplay(); reloadExpandedFolders(sortOnly: true) } }
    }
    @Published var layout: BrowserLayout = UserDefaults.standard.string(forKey: "layout").flatMap(BrowserLayout.init(rawValue:)) ?? .list {
        didSet {
            UserDefaults.standard.set(layout.rawValue, forKey: "layout")
            if oldValue != layout { resetTree(); selection = displaySnapshot.visible(selection) }
        }
    }
    @Published var showHidden = false {
        didSet {
            if showHidden != oldValue { resetTree(); reload() }
        }
    }
    @Published var loading = false
    @Published var busy = false
    @Published var error: String?
    @Published var prompt: NamePrompt?
    @Published var quickLook: URL?
    @Published var trashTargets: [URL] = []
    @Published var confirmTrash = false
    @Published var inspector = false
    @Published var favorites: [URL] = (UserDefaults.standard.stringArray(forKey: "favorites") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
    private var generation = UUID()
    private var loadTask: Task<Void, Never>?
    private var displayTask: Task<Void, Never>?
    private var displayGeneration = UUID()
    private var selectionAnchor: URL?

    init() {
        var initialDirectory = FileManager.default.homeDirectoryForCurrentUser
        #if DEBUG
        if let demoDirectory = DemoCapture.directory {
            initialDirectory = demoDirectory
        }
        #endif
        let initial = BrowserTab(history: NavigationHistory(initialDirectory))
        tabs = [initial]
        activeID = initial.id
    }

    var activeIndex: Int { tabs.firstIndex { $0.id == activeID } ?? 0 }
    var location: URL { tabs[activeIndex].history.current }
    var canGoBack: Bool { tabs[activeIndex].history.canGoBack }
    var canGoForward: Bool { tabs[activeIndex].history.canGoForward }
    var displayed: [FileEntry] { displaySnapshot.rows }
    var visibleSelection: Set<URL> {
        loading || displaying ? [] : Set(selection.filter { entry(for: $0) != nil })
    }
    var selectedEntries: [FileEntry] {
        loading || displaying ? [] : selection.compactMap { entry(for: $0) }.sorted { $0.url.path < $1.url.path }
    }

    func entry(for url: URL) -> FileEntry? {
        if layout == .list && query.isEmpty {
            return tree.entry(for: url, root: location, snapshot: displaySnapshot)
        }
        return displaySnapshot.entry(for: url)
    }

    var visibleEntries: [FileEntry] {
        layout == .list && query.isEmpty ? tree.visibleEntries(in: displaySnapshot) : displayed
    }

    var visibleCount: Int {
        layout == .list && query.isEmpty ? tree.visibleCount(root: location, snapshot: displaySnapshot) : displayed.count
    }

    func expandFolder(_ entry: FileEntry) {
        guard !loading, !displaying, query.isEmpty, layout == .list, entry.isDirectory, !entry.isSymbolicLink,
              self.entry(for: entry.id) != nil, tree.branches[entry.url.path] == nil else { return }
        loadBranch(entry.url)
    }

    func collapseFolder(_ url: URL) {
        let prefix = url.path + "/"
        for path in Array(branchTasks.keys) where path == url.path || path.hasPrefix(prefix) {
            branchTasks.removeValue(forKey: path)?.cancel()
            branchTokens.removeValue(forKey: path)
        }
        tree.collapse(url)
        selection = Set(selection.filter { !$0.path.hasPrefix(prefix) })
    }

    private func resetTree() {
        for task in branchTasks.values { task.cancel() }
        branchTasks.removeAll()
        branchTokens.removeAll()
        tree = DirectoryTree()
    }

    private func reloadExpandedFolders(sortOnly: Bool = false) {
        guard layout == .list, query.isEmpty else { return }
        for path in Array(tree.branches.keys) {
            loadBranch(URL(fileURLWithPath: path, isDirectory: true), keepExisting: true, sortOnly: sortOnly)
        }
    }

    private func loadBranch(_ folder: URL, keepExisting: Bool = false, sortOnly: Bool = false) {
        let path = folder.path
        let hadPendingLoad = branchTasks[path] != nil
        branchTasks[path]?.cancel()
        let token = UUID()
        branchTokens[path] = token
        let hidden = showHidden
        let field = sortField
        let ascending = sortAscending
        let cached: [FileEntry]?
        if sortOnly, !hadPendingLoad, case .loaded(let snapshot)? = tree.branches[path] {
            cached = snapshot.rows
        } else {
            cached = nil
        }
        if !keepExisting { tree.set(.loading, at: folder) }
        branchTasks[path] = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let entries: [FileEntry]
                    if let cached {
                        entries = cached
                    } else {
                        entries = try FileSystem.directory(folder, showHidden: hidden)
                    }
                    return DirectorySnapshot(entries: entries, query: "", field: field, ascending: ascending)
                }
            }.value
            guard !Task.isCancelled, branchTokens[path] == token else { return }
            branchTasks.removeValue(forKey: path)
            branchTokens.removeValue(forKey: path)
            switch result {
            case .success(let snapshot): tree.set(.loaded(snapshot), at: folder)
            case .failure(let failure): tree.set(.failed(failure.localizedDescription), at: folder)
            }
        }
    }

    /// Defer filtering, sorting and URL indexing for large folders. A short delay
    /// coalesces typing, and revision checks discard stale work after navigation.
    private func refreshDisplay() {
        displayTask?.cancel()
        let token = UUID()
        displayGeneration = token
        let source = entries
        let filter = query
        let field = sortField
        let ascending = sortAscending

        if source.count < 256 {
            displaySnapshot = DirectorySnapshot(
                entries: source, query: filter, field: field, ascending: ascending
            )
            displaying = false
            return
        }

        displaying = true
        displayTask = Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            let snapshot = await Task.detached(priority: .userInitiated) {
                DirectorySnapshot(entries: source, query: filter, field: field, ascending: ascending)
            }.value
            guard !Task.isCancelled, token == displayGeneration else { return }
            displaySnapshot = snapshot
            displaying = false
        }
    }

    func reload(clear: Bool = false) {
        loadTask?.cancel()
        let token = UUID()
        generation = token
        let folder = location
        let hidden = showHidden
        if clear {
            resetTree()
            entries = []
            selectionAnchor = nil
        }
        loading = true
        loadTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try FileSystem.directory(folder, showHidden: hidden) }
            }.value
            guard token == self.generation, !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let found):
                entries = found
                reloadExpandedFolders()
                if tree.branches.isEmpty { selection.formIntersection(Set(found.map(\.id))) }
            case .failure(let failure):
                resetTree()
                entries = []
                selection = []
                error = failure.localizedDescription
            }
        }
    }

    func setSearch(_ value: String) {
        guard query != value else { return }
        tabs[activeIndex].search = value
        resetTree()
        selection = []
        refreshDisplay()
    }

    func openDirectory(_ url: URL) {
        var history = tabs[activeIndex].history
        history.visit(url)
        guard history.current.path != location.path else { return }
        navigate(to: history)
    }

    func goBack() {
        guard canGoBack else { return }
        var history = tabs[activeIndex].history
        history.back()
        navigate(to: history)
    }

    func goForward() {
        guard canGoForward else { return }
        var history = tabs[activeIndex].history
        history.forward()
        navigate(to: history)
    }

    func goUp() {
        openDirectory(location.deletingLastPathComponent())
    }

    /// Commit navigation history only after the destination was read successfully.
    /// This keeps failed or inaccessible paths out of the tab history.
    private func navigate(to history: NavigationHistory) {
        loadTask?.cancel()
        let token = UUID()
        generation = token
        let tabID = activeID
        let directory = history.current
        let hidden = showHidden
        loading = true

        loadTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try FileSystem.directory(directory, showHidden: hidden) }
            }.value
            guard token == generation, activeID == tabID, !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let found):
                resetTree()
                tabs[activeIndex].history = history
                tabs[activeIndex].search = ""
                selection = []
                selectionAnchor = nil
                entries = found
                selection.formIntersection(Set(found.map(\.id)))
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }

    func newTab(_ url: URL? = nil) {
        let tab = BrowserTab(history: NavigationHistory(url ?? location))
        tabs.append(tab)
        switchTab(tab.id)
    }
    func switchTab(_ id: UUID) {
        guard id != activeID, tabs.contains(where: { $0.id == id }) else { return }
        activeID = id
        quickLook = nil
        reload(clear: true)
    }
    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        if activeID == id {
            let adjacent = tabs[i == 0 ? 1 : i - 1].id
            switchTab(adjacent)
        }
        tabs.removeAll { $0.id == id }
    }
    func closeActiveTab() { closeTab(activeID) }

    func open(_ urls: Set<URL>) {
        guard !loading, !displaying, !urls.isEmpty else { return }
        if urls.count == 1, let id = urls.first, let entry = entry(for: id), entry.isDirectory {
            openDirectory(id)
            return
        }
        for url in urls { NSWorkspace.shared.open(url) }
    }
    func openSelection() { open(visibleSelection) }
    func previewSelection() { if visibleSelection.count == 1 { quickLook = visibleSelection.first } }
    func toggleHidden() { showHidden.toggle() }
    func selectIcon(_ url: URL) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let anchor = selectionAnchor,
           let a = displaySnapshot.indexes[anchor],
           let b = displaySnapshot.indexes[url] {
            let range = Set(displayed[min(a, b)...max(a, b)].map(\.id))
            selection = modifiers.contains(.command) ? selection.union(range) : range
        } else if modifiers.contains(.command) {
            if selection.contains(url) {
                selection.remove(url)
            } else {
                selection.insert(url)
            }
            selectionAnchor = url
        } else {
            selection = [url]
            selectionAnchor = url
        }
    }
    func copy(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
    }
    func copySelection() { copy(visibleSelection) }
    func copyPaths(_ urls: Set<URL>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).sorted().joined(separator: "\n"), forType: .string)
    }
    func reveal(_ urls: Set<URL>) { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
    func paste(move: Bool) {
        guard !busy && !loading && !displaying else { return }
        guard let files = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !files.isEmpty else {
            error = "剪贴板没有文件。"
            return
        }
        let folder = location
        operate { try FileSystem.transferBatch(files, to: folder, move: move) }
    }
    func askNewFolder() {
        guard !busy && !loading && !displaying else { return }
        prompt = .folder(location)
    }
    func askRename() {
        guard !busy && !loading && !displaying, visibleSelection.count == 1,
              let url = visibleSelection.first else { return }
        prompt = .rename(url)
    }
    func askGoTo() { prompt = .goTo }
    func submit(_ prompt: NamePrompt, value: String) {
        switch prompt {
        case .folder(let folder):
            operate { [try FileSystem.createFolder(in: folder, name: value)] }
        case .rename(let url):
            operate { [try FileSystem.rename(url, to: value)] }
        case .goTo:
            openDirectory(FileSystem.location(value, relativeTo: location))
        }
    }
    func askTrash(_ urls: Set<URL>? = nil) {
        let requested = urls ?? visibleSelection
        // Do not trash a selected child separately when its parent is selected.
        let paths = Set(requested.map(\.path))
        let targets = requested.filter { url in
            !FileSystem.ancestors(of: url).dropLast().contains { paths.contains($0.path) }
        }
        guard !busy && !loading && !displaying && !targets.isEmpty else { return }
        trashTargets = Array(targets)
        confirmTrash = true
    }
    func trash() {
        let targets = trashTargets
        trashTargets = []
        operate {
            var completed = 0
            do {
                for item in targets {
                    try FileManager.default.trashItem(at: item, resultingItemURL: nil)
                    completed += 1
                }
            } catch {
                if completed == 0 { throw error }
                throw FileSystemError.partialTrash(completed: completed, reason: error.localizedDescription)
            }
            return []
        }
    }
    func pin(_ folder: URL) {
        if !favorites.contains(where: { $0.path == folder.path }) {
            favorites.append(folder)
            saveFavorites()
        }
    }
    func unpin(_ folder: URL) {
        favorites.removeAll { $0.path == folder.path }
        saveFavorites()
    }
    private func saveFavorites() { UserDefaults.standard.set(favorites.map(\.path), forKey: "favorites") }
    func transfer(_ urls: Set<URL>, to directory: URL, move: Bool, completion: @escaping () -> Void) {
        let ordered = urls.sorted { $0.path < $1.path }
        operate(completion: completion) { try FileSystem.transferBatch(ordered, to: directory, move: move) }
    }

    private func operate(completion: (() -> Void)? = nil, _ operation: @escaping @Sendable () throws -> [URL]) {
        guard !busy && !loading && !displaying else {
            error = "正在处理其他文件操作，请稍后重试。"
            return
        }
        busy = true
        let original = activeID
        let originalFolder = location
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try operation() } }.value
            busy = false
            switch result {
            case .success(let urls):
                // Keep selections stable for independent tabs and avoid changing the active folder.
                if activeID == original, location.path == originalFolder.path {
                    selection = Set(urls)
                }
            case .failure(let failure):
                error = failure.localizedDescription
            }
            if !loading {
                reload()
            }
            completion?()
        }
    }
}
#endif
