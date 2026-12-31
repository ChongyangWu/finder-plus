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
    case goTo(URL)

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
        didSet { refreshDisplay() }
    }
    @Published private(set) var displaySnapshot = DirectorySnapshot(
        entries: [], query: "", field: .name, ascending: true
    )
    @Published private(set) var displaying = false
    @Published private(set) var tree = DirectoryTree()
    private var branchTasks: [String: Task<Void, Never>] = [:]
    private var branchTokens: [String: UUID] = [:]
    var selection: Set<URL> {
        get { tabs[activeIndex].selection }
        set {
            if tabs[activeIndex].selection != newValue { tabs[activeIndex].selection = newValue }
        }
    }
    var query: String { tabs[activeIndex].search }
    private struct SortOrder: Equatable {
        var field: FileSortField = .name
        var ascending = true
    }

    @Published private var sortOrder = SortOrder()

    var sortField: FileSortField {
        get { sortOrder.field }
        set { setSort(field: newValue, ascending: sortAscending) }
    }

    var sortAscending: Bool {
        get { sortOrder.ascending }
        set { setSort(field: sortField, ascending: newValue) }
    }

    func setSort(field: FileSortField, ascending: Bool) {
        let next = SortOrder(field: field, ascending: ascending)
        guard next != sortOrder else { return }
        sortOrder = next
        refreshDisplay()
        reloadExpandedFolders(sortOnly: true)
    }

    @Published var layout: BrowserLayout = UserDefaults.standard.string(forKey: "layout").flatMap(BrowserLayout.init(rawValue:)) ?? .list {
        didSet {
            UserDefaults.standard.set(layout.rawValue, forKey: "layout")
            if oldValue != layout {
                resetTree()
                selectionAnchor = nil
                selection = displaySnapshot.visible(selection)
            }
        }
    }
    @Published var showHidden = false {
        didSet {
            if showHidden != oldValue {
                resetTree()
                reload()
            }
        }
    }
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published var error: String?
    @Published var prompt: NamePrompt?
    @Published var quickLook: URL?
    @Published var trashTargets: [URL] = []
    @Published var confirmTrash = false
    @Published var inspector = false
    private var generation = UUID()
    private var loadTask: Task<Void, Never>?
    private var displayTask: Task<Void, Never>?
    private var displayGeneration = UUID()
    private var selectionAnchor: URL?
    private var pendingChangedFolders: Set<URL> = []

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
    var isReady: Bool { !loading && !displaying }
    var visibleSelection: Set<URL> { validatedTargets(selection) }

    /// Context menus and keyboard shortcuts use the same validation as selection.
    /// A stale row or collapsed branch must never become an operation target.
    func validatedTargets(_ urls: Set<URL>) -> Set<URL> {
        guard isReady else { return [] }
        return Set(urls.compactMap { entry(for: $0)?.id })
    }

    func selectAll() {
        guard isReady else { return }
        selection = Set(visibleEntries.map(\.id))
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
        if !keepExisting || !sortOnly { tree.set(.loading, at: folder) }
        branchTasks[path] = Task {
            let result = await BackgroundWork.run {
                Result {
                    let entries: [FileEntry]
                    if let cached {
                        entries = cached
                    } else {
                        entries = try FileSystem.directory(folder, showHidden: hidden)
                    }
                    return DirectorySnapshot(entries: entries, query: "", field: field, ascending: ascending)
                }
            }
            guard !Task.isCancelled, branchTokens[path] == token else { return }
            branchTasks.removeValue(forKey: path)
            branchTokens.removeValue(forKey: path)
            switch result {
            case .success(let snapshot): tree.set(.loaded(snapshot), at: folder)
            case .failure(let failure): tree.set(.failed(failure.localizedDescription), at: folder)
            }
            pruneTreeAndSelection()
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
            pruneTreeAndSelection()
            return
        }

        displaying = true
        displayTask = Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            let snapshot = await BackgroundWork.run {
                DirectorySnapshot(entries: source, query: filter, field: field, ascending: ascending)
            }
            guard !Task.isCancelled, token == displayGeneration else { return }
            displaySnapshot = snapshot
            displaying = false
            pruneTreeAndSelection()
        }
    }

    private func pruneTreeAndSelection() {
        guard !loading, !displaying else { return }
        var next = tree
        let removed = next.prune(root: location, snapshot: displaySnapshot)
        if !removed.isEmpty { tree = next }
        for path in removed {
            branchTasks.removeValue(forKey: path)?.cancel()
            branchTokens.removeValue(forKey: path)
        }

        // Keep selected children while a still-expanded ancestor is being
        // refreshed. Once all reads settle, discard missing/hidden selections.
        if branchTasks.isEmpty && !loading && !displaying {
            selection = validatedTargets(selection)
            if let anchor = selectionAnchor, entry(for: anchor) == nil {
                selectionAnchor = nil
            }
        }
    }

    func filesDidChange(_ folders: Set<URL>) {
        pendingChangedFolders.formUnion(folders)
        refreshPendingChanges()
    }

    private func refreshPendingChanges() {
        guard !loading else { return }
        let folders = pendingChangedFolders
        pendingChangedFolders.removeAll()
        if folders.contains(where: { ExplorerPath.isRelated(location, $0) }) {
            reload()
        }
    }

    func reload(clear: Bool = false, recordVisit: Bool = false) {
        loadTask?.cancel()
        let token = UUID()
        generation = token
        let folder = location
        let hidden = showHidden
        loading = true
        if clear {
            resetTree()
            entries = []
            selectionAnchor = nil
        }
        loadTask = Task {
            let result = await BackgroundWork.run {
                Result { try FileSystem.directory(folder, showHidden: hidden) }
            }
            guard token == self.generation, !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let found):
                if recordVisit { SidebarStore.shared.recordVisit(folder) }
                reloadExpandedFolders()
                entries = found
            case .failure(let failure):
                resetTree()
                entries = []
                selection = []
                error = failure.localizedDescription
            }
            refreshPendingChanges()
        }
    }

    func setSearch(_ value: String) {
        guard query != value else { return }
        tabs[activeIndex].search = value
        resetTree()
        selectionAnchor = nil
        selection = []
        refreshDisplay()
    }

    func openDirectory(_ url: URL) {
        var history = tabs[activeIndex].history
        history.visit(url)
        guard history.current.path != location.path else {
            if loading { reload() }
            return
        }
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
            let result = await BackgroundWork.run {
                Result { try FileSystem.directory(directory, showHidden: hidden) }
            }
            guard token == generation, activeID == tabID, !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let found):
                resetTree()
                quickLook = nil
                displaySnapshot = DirectorySnapshot(entries: [], query: "", field: sortField, ascending: sortAscending)
                tabs[activeIndex].history = history
                SidebarStore.shared.recordVisit(directory)
                tabs[activeIndex].search = ""
                selection = []
                selectionAnchor = nil
                entries = found
            case .failure(let failure):
                error = failure.localizedDescription
            }
            refreshPendingChanges()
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
        reload(clear: true, recordVisit: true)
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
        let targets = validatedTargets(urls)
        guard !targets.isEmpty else { return }
        if targets.count == 1, let id = targets.first, entry(for: id)?.isDirectory == true {
            openDirectory(id)
            return
        }

        let failed = targets.filter { !NSWorkspace.shared.open($0) }
        if !failed.isEmpty {
            error = "无法打开 \(failed.count) 个项目。"
        }
    }

    func openSelection() {
        open(visibleSelection)
    }

    func preview(_ url: URL) {
        guard validatedTargets([url]).contains(url) else { return }
        quickLook = url
    }

    func previewSelection() {
        let targets = visibleSelection
        if targets.count == 1, let url = targets.first { preview(url) }
    }

    func toggleHidden() { showHidden.toggle() }
    func selectIcon(_ url: URL) {
        guard validatedTargets([url]).contains(url) else { return }
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let anchor = selectionAnchor,
           let a = displaySnapshot.index(for: anchor),
           let b = displaySnapshot.index(for: url) {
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
        let targets = validatedTargets(urls)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets.sorted { $0.path < $1.path }.map { $0 as NSURL })
    }
    func copySelection() { copy(visibleSelection) }
    func copyPaths(_ urls: Set<URL>) {
        let targets = validatedTargets(urls)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(targets.map(\.path).sorted().joined(separator: "\n"), forType: .string)
    }

    func reveal(_ urls: Set<URL>) {
        let targets = validatedTargets(urls)
        guard !targets.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(Array(targets))
    }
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
        let affected = Set(files.map { $0.deletingLastPathComponent() } + [folder])
        operate(affectedFolders: affected) { try FileSystem.transferBatch(files, to: folder, move: move) }
    }
    func askNewFolder() {
        guard !busy && !loading && !displaying else { return }
        prompt = .folder(location)
    }
    func askRename(_ url: URL? = nil) {
        let targets = url.map { validatedTargets([$0]) } ?? visibleSelection
        guard !busy, targets.count == 1, let target = targets.first else { return }
        prompt = .rename(target)
    }

    func askGoTo() {
        prompt = .goTo(location)
    }

    func submit(_ prompt: NamePrompt, value: String) {
        switch prompt {
        case .folder(let folder):
            guard isReady, folder.path == location.path else { return }
            operate(affectedFolders: [folder]) { [try FileSystem.createFolder(in: folder, name: value)] }
        case .rename(let url):
            guard validatedTargets([url]).contains(url) else { return }
            operate(affectedFolders: [url.deletingLastPathComponent()]) { [try FileSystem.rename(url, to: value)] }
        case .goTo(let base):
            openDirectory(FileSystem.location(value, relativeTo: base))
        }
    }

    func askTrash(_ urls: Set<URL>? = nil) {
        let requested = validatedTargets(urls ?? selection)
        // Do not trash a selected child separately when its parent is selected.
        let paths = Set(requested.map(\.path))
        let targets = requested.filter { url in
            !FileSystem.ancestors(of: url).dropLast().contains { paths.contains($0.path) }
        }
        guard !busy, !targets.isEmpty else { return }
        trashTargets = targets.sorted { $0.path < $1.path }
        confirmTrash = true
    }

    func trash() {
        let targets = trashTargets
        trashTargets = []
        guard !targets.isEmpty, validatedTargets(Set(targets)).count == targets.count else { return }
        operate(affectedFolders: Set(targets.map { $0.deletingLastPathComponent() })) {
            try FileSystem.trashBatch(targets)
            return []
        }
    }

    func pin(_ folder: URL) {
        SidebarStore.shared.pin(folder)
    }

    func transfer(_ urls: Set<URL>, to directory: URL, move: Bool) {
        let targets = validatedTargets(urls).sorted { $0.path < $1.path }
        guard !targets.isEmpty, targets.count == urls.count else { return }
        let affected = Set(targets.map { $0.deletingLastPathComponent() } + [directory])
        operate(affectedFolders: affected, selectResults: false) {
            try FileSystem.transferBatch(targets, to: directory, move: move)
        }
    }

    private func operate(
        affectedFolders: Set<URL>,
        selectResults: Bool = true,
        _ operation: @escaping @Sendable () throws -> [URL]
    ) {
        let coordinator = FileMutationCoordinator.shared
        guard !busy, isReady, coordinator.begin() else {
            error = "正在处理其他文件操作，请稍后重试。"
            return
        }
        busy = true
        let original = activeID
        let originalFolder = location
        Task {
            // Mutations intentionally do not inherit cancellation from view navigation.
            let result = await Task.detached(priority: .userInitiated) { Result { try operation() } }.value
            busy = false
            switch result {
            case .success(let urls):
                if selectResults, activeID == original, location.path == originalFolder.path {
                    selection = Set(urls)
                    selectionAnchor = nil
                }
            case .failure(let failure):
                error = failure.localizedDescription
            }
            // Notify all windows and panes even after a partially completed batch.
            coordinator.finish(affectedFolders: affectedFolders)
        }
    }
}
#endif
