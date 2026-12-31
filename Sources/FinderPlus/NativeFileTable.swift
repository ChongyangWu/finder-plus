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
        private var nodes: [URL: Node] = [:]
        private var revision: UUID?
        private var treeRevision: UUID?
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
            if newLocation || revision != snapshot.revision || treeRevision != model.tree.revision {
                let previous = newLocation ? [:] : nodes
                // Reuse stable object identities so AppKit tracks expansion and
                // selection by item instead of fragile flattened row indexes.
                nodes.removeAll(keepingCapacity: true)
                roots = makeNodes(snapshot.rows, previous: previous)
                revision = snapshot.revision
                treeRevision = model.tree.revision
                location = model.location
                tabID = model.activeID

                table.reloadData()
                restoreExpansion(roots, in: table)
            }

            let descriptor = NSSortDescriptor(key: model.sortField.rawValue, ascending: model.sortAscending)
            if table.sortDescriptors.first?.key != descriptor.key ||
                table.sortDescriptors.first?.ascending != descriptor.ascending {
                table.sortDescriptors = [descriptor]
            }

            let indexes = IndexSet(model.selection.compactMap { url -> Int? in
                guard let node = nodes[url] else { return nil }
                let row = table.row(forItem: node)
                return row >= 0 ? row : nil
            })
            if table.selectedRowIndexes != indexes {
                table.selectRowIndexes(indexes, byExtendingSelection: false)
            }
        }

        private func makeNodes(_ entries: [FileEntry], previous: [URL: Node]) -> [Node] {
            entries.map { entry in
                let node = previous[entry.id] ?? Node(entry: entry)
                node.entry = entry
                nodes[entry.id] = node
                if expandable(entry) {
                    switch model.tree.branches[entry.url.path] {
                    case .loaded(let snapshot):
                        node.children = snapshot.rows.isEmpty ? [Node(message: "空文件夹")] :
                            makeNodes(snapshot.rows, previous: previous)
                    case .failed(let message):
                        node.children = [Node(message: message)]
                    case .loading, nil:
                        node.children = [Node(message: "正在读取…")]
                    }
                } else {
                    node.children = []
                }
                return node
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
            (item as? Node)?.children.count ?? roots.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? roots[index]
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
            guard !isUpdating, let table else { return }
            onActivate()
            model.selection = Set(table.selectedRowIndexes.compactMap {
                (table.item(atRow: $0) as? Node)?.entry?.id
            })
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating, let descriptor = outlineView.sortDescriptors.first,
                  let key = descriptor.key,
                  let field = FileSortField(rawValue: key) else { return }
            model.sortField = field
            model.sortAscending = descriptor.ascending
        }

        @objc func openClickedRow(_ sender: NSOutlineView) {
            guard sender.clickedRow >= 0,
                  let entry = (sender.item(atRow: sender.clickedRow) as? Node)?.entry else { return }
            model.open([entry.id])
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            if table.clickedRow >= 0, let clicked = (table.item(atRow: table.clickedRow) as? Node)?.entry?.id {
                menuTargets = model.selection.contains(clicked) ? model.visibleSelection : [clicked]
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
        @objc private func previewItem() { model.quickLook = menuTargets.first }
        @objc private func renameItem() {
            guard !model.busy, !model.loading, let url = menuTargets.first else { return }
            model.prompt = .rename(url)
        }
        @objc private func openTab() { if let url = menuTargets.first { model.newTab(url) } }
        @objc private func pinItem() { if let url = menuTargets.first { model.pin(url) } }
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
        NSLayoutConstraint.activate([
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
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
