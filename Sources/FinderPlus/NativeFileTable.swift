#if os(macOS)
import AppKit
import SwiftUI
import FinderCore

/// Use AppKit's outline on every supported macOS version for inline folders,
/// context menus, keyboard navigation, column resize and sort on Monterey and newer.
@MainActor
struct NativeFileTable: NSViewRepresentable {
    @ObservedObject var model: BrowserModel
    var onActivate: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, onActivate: onActivate)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileTableView()
        table.style = .inset
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 26
        table.indentationPerLevel = 18
        table.indentationMarkerFollowsCell = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.activationAction = onActivate
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openClickedRow(_:))

        for field in FileSortField.allCases {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(field.rawValue))
            column.title = field.title
            column.minWidth = field == .name ? 160 : 75
            column.width = field == .name ? 285 : (field == .modified ? 175 : 110)
            column.sortDescriptorPrototype = NSSortDescriptor(key: field.rawValue, ascending: true)
            table.addTableColumn(column)
            if field == .name { table.outlineTableColumn = column }
        }

        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        table.previewAction = { [weak coordinator = context.coordinator] in coordinator?.model.previewSelection() }
        table.renameAction = { [weak coordinator = context.coordinator] in coordinator?.model.askRename() }

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onActivate = onActivate
        if let table = scrollView.documentView as? FileTableView { table.activationAction = onActivate }
        context.coordinator.update()
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        let model: BrowserModel
        var onActivate: () -> Void
        private final class Node: NSObject {
            var entry: FileEntry?
            var children: [Node] = []
            let message: String
            lazy var loadingPlaceholder = Node(message: "正在读取…")

            init(entry: FileEntry) {
                self.entry = entry
                message = ""
            }

            init(message: String) {
                self.message = message
            }
        }

        weak var table: NSOutlineView?
        private var roots: [Node] = []
        private var nodes: [String: Node] = [:]
        private var revision: UUID?
        private var treeRevision: UUID?
        private var branchRevisions: [String: UUID] = [:]
        private var tabID: UUID?
        private var location: URL?
        private var isUpdating = false
        private var menuTargets: Set<URL> = []

        init(model: BrowserModel, onActivate: @escaping () -> Void) {
            self.model = model
            self.onActivate = onActivate
        }

        func update() {
            guard let table else { return }
            isUpdating = true
            defer { isUpdating = false }

            let snapshot = model.displaySnapshot
            let newLocation = location != model.location || tabID != model.activeID
            if newLocation || revision != snapshot.revision {
                let previous = newLocation ? [:] : nodes
                nodes.removeAll(keepingCapacity: true)
                roots = makeNodes(snapshot.rows, previous: previous)
                revision = snapshot.revision
                location = model.location
                tabID = model.activeID
                table.reloadData()
                restoreExpansion(roots, in: table)
            } else if treeRevision != model.tree.revision {
                updateChangedBranches(in: table)
            }
            treeRevision = model.tree.revision
            branchRevisions = model.tree.branchRevisions

            let descriptor = NSSortDescriptor(key: model.sortField.rawValue, ascending: model.sortAscending)
            if table.sortDescriptors.first?.key != descriptor.key ||
                table.sortDescriptors.first?.ascending != descriptor.ascending {
                table.sortDescriptors = [descriptor]
            }

            let indexes = IndexSet(model.selection.compactMap { url -> Int? in
                guard let node = nodes[url.path] else { return nil }
                let row = table.row(forItem: node)
                return row >= 0 ? row : nil
            })
            if table.selectedRowIndexes != indexes {
                table.selectRowIndexes(indexes, byExtendingSelection: false)
            }
        }

        private func makeNodes(_ entries: [FileEntry], previous: [String: Node]) -> [Node] {
            entries.map { entry in
                let path = entry.url.path
                let node = previous[path] ?? Node(entry: entry)
                node.entry = entry
                nodes[path] = node
                loadChildren(of: node, previous: previous)
                return node
            }
        }

        private func loadChildren(of node: Node, previous: [String: Node]) {
            guard let entry = node.entry, expandable(entry) else {
                node.children = []
                return
            }

            switch model.tree.branches[entry.url.path] {
            case .loaded(let snapshot):
                node.children = snapshot.rows.isEmpty ? [Node(message: "空文件夹")] :
                    makeNodes(snapshot.rows, previous: previous)
            case .failed(let message):
                node.children = [Node(message: message)]
            case .loading, nil:
                // The disclosure arrow has a lazily allocated placeholder;
                // thousands of collapsed folders need no extra child objects.
                node.children = []
            }
        }

        private func detachDescendants(of node: Node, previous: inout [String: Node]) {
            for child in node.children {
                if let path = child.entry?.url.path {
                    previous[path] = child
                    nodes.removeValue(forKey: path)
                }
                detachDescendants(of: child, previous: &previous)
            }
        }

        /// A branch load or collapse updates only that subtree. Full-table
        /// reloads are reserved for a different directory or root snapshot.
        private func updateChangedBranches(in table: NSOutlineView) {
            let current = model.tree.branchRevisions
            let changed = Set(branchRevisions.keys).union(current.keys)
                .filter { branchRevisions[$0] != current[$0] }
                .sorted { $0.count < $1.count }
            var handled: [String] = []
            for path in changed {
                guard !handled.contains(where: { path.hasPrefix($0 + "/") }),
                      let node = nodes[path] else { continue }

                if current[path] == nil && table.isItemExpanded(node) {
                    table.collapseItem(node, collapseChildren: true)
                }
                var previous: [String: Node] = [:]
                detachDescendants(of: node, previous: &previous)
                loadChildren(of: node, previous: previous)
                table.reloadItem(node, reloadChildren: true)
                restoreExpansion([node], in: table)
                handled.append(path)
            }
        }

        private func restoreExpansion(_ children: [Node], in table: NSOutlineView) {
            for node in children {
                guard let entry = node.entry, expandable(entry) else { continue }
                if model.tree.branches[entry.url.path] != nil {
                    table.expandItem(node)
                    restoreExpansion(node.children, in: table)
                } else if table.isItemExpanded(node) {
                    table.collapseItem(node, collapseChildren: true)
                }
            }
        }

        private func expandable(_ entry: FileEntry) -> Bool {
            model.query.isEmpty && entry.isDirectory && !entry.isSymbolicLink
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let node = item as? Node else { return roots.count }
            if node.children.isEmpty, let entry = node.entry, expandable(entry) { return 1 }
            return node.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let node = item as? Node else { return roots[index] }
            return node.children.isEmpty ? node.loadingPlaceholder : node.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let entry = (item as? Node)?.entry else { return false }
            return expandable(entry)
        }

        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
            guard let entry = (item as? Node)?.entry, expandable(entry) else { return false }
            if !isUpdating {
                guard !model.loading, !model.displaying else { return false }
                model.expandFolder(entry)
            }
            return true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            if !isUpdating, let entry = (item as? Node)?.entry {
                model.collapseFolder(entry.url)
            }
            return true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? Node)?.entry != nil
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node, let column = tableColumn,
                  let field = FileSortField(rawValue: column.identifier.rawValue) else { return nil }

            let cell: FileTableCell
            if let reused = outlineView.makeView(withIdentifier: column.identifier, owner: self) as? FileTableCell {
                cell = reused
            } else {
                cell = FileTableCell(showsIcon: field == .name)
                cell.identifier = column.identifier
            }
            if let entry = node.entry {
                cell.configure(entry: entry, field: field)
            } else {
                cell.configureMessage(field == .name ? node.message : "")
            }
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, model.isReady, let table else { return }
            onActivate()
            model.selection = Set(table.selectedRowIndexes.compactMap {
                (table.item(atRow: $0) as? Node)?.entry?.id
            })
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating, let descriptor = outlineView.sortDescriptors.first,
                  let key = descriptor.key,
                  let field = FileSortField(rawValue: key) else { return }
            model.setSort(field: field, ascending: descriptor.ascending)
        }

        @objc func openClickedRow(_ sender: NSOutlineView) {
            guard sender.clickedRow >= 0,
                  let entry = (sender.item(atRow: sender.clickedRow) as? Node)?.entry else { return }
            model.open([entry.id])
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuTargets = []
            guard model.isReady, let table else { return }
            if table.clickedRow >= 0, let clicked = (table.item(atRow: table.clickedRow) as? Node)?.entry?.id {
                menuTargets = model.validatedTargets(model.selection.contains(clicked) ? model.selection : [clicked])
            } else {
                menuTargets = []
            }

            if menuTargets.isEmpty {
                add("新建文件夹", action: #selector(newFolder), to: menu)
                add("粘贴项目", action: #selector(pasteItems), to: menu)
                return
            }

            add("打开", action: #selector(openItems), to: menu)
            if menuTargets.count == 1, let url = menuTargets.first {
                add("快速查看", action: #selector(previewItem), to: menu)
                add("重新命名", action: #selector(renameItem), to: menu)
                if model.entry(for: url)?.isDirectory == true {
                    add("在新标签页中打开", action: #selector(openTab), to: menu)
                    add("添加到收藏", action: #selector(pinItem), to: menu)
                }
            }
            menu.addItem(.separator())
            add("复制", action: #selector(copyItems), to: menu)
            add("复制路径", action: #selector(copyPaths), to: menu)
            add("在访达中显示", action: #selector(revealItems), to: menu)
            menu.addItem(.separator())
            add("移到废纸篓…", action: #selector(trashItems), to: menu)
        }

        private func add(_ title: String, action: Selector, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        @objc private func newFolder() { model.askNewFolder() }
        @objc private func pasteItems() { model.paste(move: false) }
        @objc private func openItems() { model.open(menuTargets) }
        @objc private func previewItem() { if let url = menuTargets.first { model.preview(url) } }
        @objc private func renameItem() {
            if let url = menuTargets.first { model.askRename(url) }
        }
        @objc private func openTab() { if let url = model.validatedTargets(menuTargets).first { model.newTab(url) } }
        @objc private func pinItem() { if let url = model.validatedTargets(menuTargets).first { model.pin(url) } }
        @objc private func copyItems() { model.copy(menuTargets) }
        @objc private func copyPaths() { model.copyPaths(menuTargets) }
        @objc private func revealItems() { model.reveal(menuTargets) }
        @objc private func trashItems() { model.askTrash(menuTargets) }
    }
}

private final class FileTableView: NSOutlineView {
    var activationAction: (() -> Void)?
    var previewAction: (() -> Void)?
    var renameAction: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        activationAction?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        activationAction?()
        super.rightMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, selectedRowIndexes.count == 1 {
            switch event.keyCode {
            case 49: previewAction?(); return
            case 36, 76: renameAction?(); return
            default: break
            }
        }
        super.keyDown(with: event)
    }
}

private final class FileTableCell: NSTableCellView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let showsIcon: Bool

    init(showsIcon: Bool) {
        self.showsIcon = showsIcon
        super.init(frame: .zero)

        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label

        if showsIcon {
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(icon)
            imageView = icon
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 22),
                icon.heightAnchor.constraint(equalToConstant: 22),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7)
            ])
        } else {
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5).isActive = true
        }
        let trailingConstraint = label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        trailingConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            trailingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func configureMessage(_ message: String) {
        label.stringValue = message
        label.textColor = .secondaryLabelColor
        icon.image = nil
        toolTip = message
    }

    func configure(entry: FileEntry, field: FileSortField) {
        label.textColor = .labelColor
        switch field {
        case .name:
            label.stringValue = entry.name
            if showsIcon { icon.image = FileIconCache.icon(for: entry.url, isDirectory: entry.isDirectory) }
        case .modified:
            label.stringValue = entry.modified == .distantPast ? "—" : entry.modified.formatted(date: .abbreviated, time: .shortened)
        case .kind: label.stringValue = entry.kind
        case .size: label.stringValue = entry.displaySize
        }
        toolTip = label.stringValue
    }
}
#endif
