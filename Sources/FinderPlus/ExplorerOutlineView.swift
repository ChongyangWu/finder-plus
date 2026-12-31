#if os(macOS)
import AppKit
import FinderCore
import SwiftUI

/// The system-native outline owns indentation, disclosure triangles, keyboard
/// traversal and row reuse. Only nodes that the user expands are read from disk.
@MainActor
struct ExplorerOutlineView: NSViewRepresentable {
    @ObservedObject var model: BrowserModel
    let rootURL: URL
    let refreshID: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        outline.style = .sourceList
        outline.selectionHighlightStyle = .sourceList
        outline.indentationPerLevel = 14
        outline.indentationMarkerFollowsCell = true
        outline.rowHeight = 22
        outline.headerView = nil
        outline.allowsMultipleSelection = false
        outline.allowsEmptySelection = true
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("explorer"))
        column.minWidth = 100
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.doubleClick(_:))

        let menu = NSMenu()
        menu.delegate = context.coordinator
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.outline = outline
        context.coordinator.update(rootURL: rootURL, refreshID: refreshID)
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.setModel(model)
        context.coordinator.update(rootURL: rootURL, refreshID: refreshID)
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        private final class Node: NSObject {
            let url: URL?
            let title: String
            let isFolder: Bool
            let expandable: Bool
            var children: [Node] = []
            var childByName: [String: Node] = [:]
            var wantsExpansion = false
            var loaded = false
            var loading = false

            init(url: URL, title: String? = nil, isFolder: Bool, expandable: Bool) {
                self.url = url.standardizedFileURL
                self.title = title ?? url.lastPathComponent
                self.isFolder = isFolder
                self.expandable = expandable
            }

            init(message: String) {
                url = nil
                title = message
                isFolder = false
                expandable = false
                loaded = true
            }

            convenience init(entry: FileEntry) {
                self.init(
                    url: entry.url, title: entry.name, isFolder: entry.isDirectory,
                    expandable: entry.isDirectory && !entry.isSymbolicLink
                )
            }
        }

        private var model: BrowserModel
        weak var outline: NSOutlineView?
        private var root: Node?
        private var generation = UUID()
        private var refreshID: UUID?
        private var hidden = false
        private var syncing = false
        private var desiredURL: URL?
        private var pendingReveal = false
        private var menuNode: Node?
        private var directoryRevision: UUID?

        init(model: BrowserModel) {
            self.model = model
        }

        func setModel(_ model: BrowserModel) {
            guard self.model !== model else { return }
            self.model = model
            desiredURL = nil
            pendingReveal = false
            directoryRevision = nil
        }

        func update(rootURL: URL, refreshID: UUID) {
            guard let outline else { return }

            if root?.url?.path != rootURL.path || hidden != model.showHidden ||
                self.refreshID != refreshID {
                generation = UUID()
                self.refreshID = refreshID
                hidden = model.showHidden
                directoryRevision = nil
                desiredURL = nil
                pendingReveal = false
                root = Node(
                    url: rootURL,
                    title: rootURL.path == "/" ? "Macintosh HD" : rootURL.lastPathComponent,
                    isFolder: true,
                    expandable: true
                )
                syncing = true
                outline.reloadData()
                if let root {
                    outline.expandItem(root)
                    load(root)
                }
                syncing = false
            }

            guard !model.loading else { return }

            // Refresh the already-expanded current directory with the authoritative
            // snapshot loaded by the right pane, preserving unchanged node identity.
            if directoryRevision != model.directoryRevision {
                let revision = model.directoryRevision
                directoryRevision = revision
                if let current = existingNode(for: model.location), current.loaded {
                    refreshFromBrowser(current, entries: model.entries, revision: revision)
                }
            }

            let target = model.location
            if desiredURL?.path != target.path {
                desiredURL = target
                pendingReveal = true
                reveal(target)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let node = item as? Node else { return root == nil ? 0 : 1 }
            return node.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let node = item as? Node { return node.children[index] }
            guard let root else { return Node(message: "") }
            return root
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? Node)?.expandable == true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
            if let node = item as? Node {
                node.wantsExpansion = true
                load(node)
            }
            return true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            if let node = item as? Node { node.wantsExpansion = false }
            if !syncing { pendingReveal = false }
            return true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? Node)?.url != nil
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("explorerCell")
            let cell: ExplorerCell
            if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? ExplorerCell {
                cell = reused
            } else {
                cell = ExplorerCell()
                cell.identifier = identifier
            }
            cell.configure(title: node.title, url: node.url, isFolder: node.isFolder)
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let outline, outline.selectedRow >= 0,
                  let node = outline.item(atRow: outline.selectedRow) as? Node,
                  let url = node.url else { return }
            outline.expandItem(node)
            model.openDirectory(url)
        }

        @objc func doubleClick(_ sender: NSOutlineView) {
            guard sender.clickedRow >= 0,
                  let node = sender.item(atRow: sender.clickedRow) as? Node,
                  node.url != nil else { return }
            if sender.isItemExpanded(node) {
                sender.collapseItem(node)
            } else {
                sender.expandItem(node)
            }
        }

        private func load(_ node: Node) {
            guard node.expandable, !node.loaded, !node.loading, let url = node.url else { return }
            let token = generation
            let showHidden = hidden
            node.loading = true

            Task {
                let result = await Task.detached(priority: .utility) {
                    Result {
                        let entries = try FileSystem.directory(url, showHidden: showHidden)
                        return Self.folderEntries(entries)
                    }
                }.value
                guard token == generation else { return }
                node.loading = false
                node.loaded = true
                switch result {
                case .success(let entries):
                    replaceChildren(of: node, with: entries, alreadySorted: true)
                case .failure:
                    node.children = [Node(message: "无法读取文件夹")]
                    node.childByName = [:]
                    refresh(node)
                }
                if pendingReveal, let desiredURL { reveal(desiredURL) }
            }
        }

        private func refreshFromBrowser(_ node: Node, entries: [FileEntry], revision: UUID) {
            let token = generation
            Task {
                let sorted = await Task.detached(priority: .utility) {
                    Self.folderEntries(entries)
                }.value
                guard token == generation, directoryRevision == revision else { return }
                replaceChildren(of: node, with: sorted, alreadySorted: true)
                if pendingReveal, let desiredURL { reveal(desiredURL) }
            }
        }

        nonisolated private static func folderEntries(_ entries: [FileEntry]) -> [FileEntry] {
            FileEntry.sorted(entries.filter { $0.isDirectory && !$0.isSymbolicLink },
                             by: .name, ascending: true)
        }

        private func replaceChildren(of node: Node, with entries: [FileEntry], alreadySorted: Bool = false) {
            let sorted = alreadySorted ? entries : Self.folderEntries(entries)
            let previous = Dictionary(node.children.compactMap { child in
                child.url.map { ($0, child) }
            }, uniquingKeysWith: { first, _ in first })

            let children = sorted.map { entry -> Node in
                if let existing = previous[entry.url],
                   existing.isFolder == entry.isDirectory,
                   existing.expandable == (entry.isDirectory && !entry.isSymbolicLink) {
                    return existing
                }
                return Node(entry: entry)
            }
            guard children.count != node.children.count ||
                    !zip(children, node.children).allSatisfy({ $0.0 === $0.1 }) else { return }
            node.children = children
            node.childByName = Dictionary(children.compactMap { child in
                child.url.map { ($0.lastPathComponent, child) }
            }, uniquingKeysWith: { first, _ in first })
            refresh(node)
        }

        private func refresh(_ node: Node) {
            guard let outline else { return }
            let previous = syncing
            syncing = true
            let expanded = outline.isItemExpanded(node)
            outline.reloadItem(node, reloadChildren: true)
            if expanded || node.wantsExpansion { outline.expandItem(node) }
            syncing = previous
        }

        private func pathComponents(to target: URL) -> [String]? {
            guard let rootURL = root?.url else { return nil }
            return ExplorerPath.relativeComponents(root: rootURL, target: target)
        }

        private func existingNode(for target: URL) -> Node? {
            guard var node = root, let components = pathComponents(to: target) else { return nil }
            for part in components {
                guard let next = node.childByName[part] else { return nil }
                node = next
            }
            return node
        }

        private func reveal(_ target: URL) {
            guard let outline, var node = root, let components = pathComponents(to: target) else {
                pendingReveal = false
                return
            }

            let previous = syncing
            syncing = true
            defer { syncing = previous }

            for part in components {
                outline.expandItem(node)
                guard node.loaded else {
                    load(node)
                    return
                }
                guard let next = node.childByName[part] else {
                    pendingReveal = false
                    return
                }
                node = next
            }

            pendingReveal = false
            let row = outline.row(forItem: node)
            guard row >= 0, outline.selectedRow != row else { return }
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outline.scrollRowToVisible(row)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let outline, outline.clickedRow >= 0,
                  let node = outline.item(atRow: outline.clickedRow) as? Node,
                  node.url != nil else { return }
            menuNode = node

            addItem("打开文件夹", action: #selector(openNode), to: menu)
            addItem("在新标签页打开", action: #selector(openNewTab), to: menu)
            menu.addItem(.separator())
            addItem("复制路径", action: #selector(copyPath), to: menu)
            addItem("在访达中显示", action: #selector(revealInFinder), to: menu)
        }

        private func addItem(_ title: String, action: Selector, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        @objc private func openNode() {
            guard let node = menuNode, let url = node.url else { return }
            model.openDirectory(url)
        }
        @objc private func openNewTab() { if let url = menuNode?.url { model.newTab(url) } }
        @objc private func copyPath() { if let url = menuNode?.url { model.copyPaths([url]) } }
        @objc private func revealInFinder() { if let url = menuNode?.url { model.reveal([url]) } }
    }
}

@MainActor
private final class ExplorerCell: NSTableCellView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: NSFont.systemFontSize - 1)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(icon)
        addSubview(label)
        imageView = icon
        textField = label

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -3),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func configure(title: String, url: URL?, isFolder: Bool) {
        label.stringValue = title
        if let url {
            icon.image = FileIconCache.icon(for: url, isDirectory: isFolder)
            label.textColor = .labelColor
        } else {
            icon.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
            label.textColor = .secondaryLabelColor
        }
        toolTip = url?.path ?? title
    }
}
#endif
