#if os(macOS)
import AppKit
import SwiftUI
import FinderCore
import QuickLook

@MainActor
struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var folderTree = false

    private var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    private var locations: [(String, String, URL)] {
        [
            ("个人文件夹", "house", home),
            ("桌面", "desktopcomputer", home.appendingPathComponent("Desktop", isDirectory: true)),
            ("文稿", "doc", home.appendingPathComponent("Documents", isDirectory: true)),
            ("下载", "arrow.down.circle", home.appendingPathComponent("Downloads", isDirectory: true)),
            ("图片", "photo", home.appendingPathComponent("Pictures", isDirectory: true)),
            ("应用程序", "app", URL(fileURLWithPath: "/Applications", isDirectory: true))
        ]
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 168, ideal: 210, max: 320)
        } detail: {
            VStack(spacing: 0) {
                tabBar
                Divider()
                HStack(spacing: 0) {
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.inspector {
                        Divider()
                        inspector
                            .frame(width: 240)
                    }
                }
                Divider()
                statusBar
            }
            .navigationTitle(model.tabs[model.activeIndex].title)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.goBack() } label: { Label("后退", systemImage: "chevron.left") }
                    .disabled(!model.canGoBack)
                    .help("后退 (⌘[)")
                Button { model.goForward() } label: { Label("前进", systemImage: "chevron.right") }
                    .disabled(!model.canGoForward)
                    .help("前进 (⌘])")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("显示方式", selection: $model.layout) {
                    Image(systemName: "square.grid.2x2").help("图标").tag(BrowserLayout.icons)
                    Image(systemName: "list.bullet").help("列表").tag(BrowserLayout.list)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("显示方式")
                Button { model.inspector.toggle() } label: { Label("显示详细信息", systemImage: "sidebar.right") }
                    .help("显示详细信息")
                Menu {
                    Button("新建文件夹") { model.askNewFolder() }
                    Button("前往文件夹…") { model.askGoTo() }
                    Button("添加到收藏") { model.pin(model.location) }
                    Divider()
                    Toggle("显示隐藏文件", isOn: $model.showHidden)
                    Button("刷新") { model.reload() }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .help("更多操作")
            }
        }
        .searchable(text: Binding(get: { model.query }, set: { model.setSearch($0) }), placement: .toolbar, prompt: "搜索此文件夹")
        .focusedSceneValue(\.browserModel, model)
        .quickLookPreview($model.quickLook)
        .onAppear { model.reload() }
        .onChange(of: model.showHidden) { _, _ in model.reload() }
        .sheet(item: $model.prompt) { prompt in
            NameSheet(prompt: prompt, path: model.location.path) { value in
                model.submit(prompt, value: value)
            }
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("好", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog("将 \(model.trashTargets.count) 个项目移到废纸篓？",
                            isPresented: $model.confirmTrash, titleVisibility: .visible) {
            Button("移到废纸篓", role: .destructive) { model.trash() }
            Button("取消", role: .cancel) { model.trashTargets = [] }
        } message: { Text("可以在系统废纸篓中恢复这些项目。") }
    }

    private var sidebar: some View {
        List(selection: Binding<URL?>(
            get: { model.location }, set: { if let url = $0 { model.openDirectory(url) } }
        )) {
            Section("个人收藏") {
                ForEach(locations, id: \.2) { item in
                    Label(item.0, systemImage: item.1).tag(item.2.standardizedFileURL)
                }
                ForEach(model.favorites, id: \.self) { url in
                    Label(url.lastPathComponent, systemImage: "folder")
                        .tag(url)
                        .contextMenu {
                            Button("从收藏移除") { model.unpin(url) }
                        }
                }
            }
            Section("位置") {
                Label("Macintosh HD", systemImage: "internaldrive")
                    .tag(URL(fileURLWithPath: "/", isDirectory: true))
                Label("用户", systemImage: "person.2")
                    .tag(URL(fileURLWithPath: "/Users", isDirectory: true))
                Label("宗卷", systemImage: "externaldrive")
                    .tag(URL(fileURLWithPath: "/Volumes", isDirectory: true))
            }
            Section("目录树") {
                DisclosureGroup("浏览目录", isExpanded: $folderTree) {
                    if folderTree { TreeFolder(url: home, model: model) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { tab in
                        HStack(spacing: 8) {
                            Button { model.switchTab(tab.id) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder")
                                    Text(tab.title).lineLimit(1)
                                }
                                .frame(maxWidth: 153, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(model.activeID == tab.id ? .isSelected : [])
                            if model.tabs.count > 1 {
                                Button { model.closeTab(tab.id) } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                        .frame(width: 16, height: 18)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("关闭标签页")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background {
                            if model.activeID == tab.id {
                                RoundedRectangle(cornerRadius: 7).fill(.quaternary)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            Button { model.newTab() } label: {
                Image(systemName: "plus").frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("新建标签页 (⌘T)")
            .padding(.trailing, 8)
        }
        .background(.bar)
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.entries.isEmpty {
            ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.layout == .list {
            Table(model.displayed, selection: $model.selection, sortOrder: $model.sortOrder) {
                TableColumn("名称", value: \.name) { entry in
                    HStack(spacing: 8) {
                        FileIcon(url: entry.url, size: 22)
                        Text(entry.name).lineLimit(1)
                    }
                    .help(entry.name)
                }
                .width(min: 180, ideal: 300)
                TableColumn("修改日期", value: \.modified) { entry in
                    Text(entry.modified == .distantPast ? "—" : entry.modified.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                .width(min: 125, ideal: 170)
                TableColumn("种类", value: \.kind) { entry in
                    Text(entry.kind).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 75, ideal: 125)
                TableColumn("大小", value: \.size) { entry in
                    Text(entry.displaySize).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 85)
            }
            .contextMenu(forSelectionType: URL.self) { ids in
                actionMenu(ids)
            } primaryAction: { ids in
                model.open(ids)
            }
            .onKeyPress(.return) {
                guard model.visibleSelection.count == 1 else { return .ignored }
                model.askRename(); return .handled
            }
            .onKeyPress(.space) {
                guard model.visibleSelection.count == 1 else { return .ignored }
                model.previewSelection(); return .handled
            }
            .overlay(alignment: .center) {
                if model.displayed.isEmpty { emptyMessage.allowsHitTesting(false) }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 10)], spacing: 18) {
                    ForEach(model.displayed) { entry in
                        VStack(spacing: 7) {
                            FileIcon(url: entry.url, size: 64)
                            Text(entry.name)
                                .font(.callout)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                
                        }
                        .frame(maxWidth: .infinity, minHeight: 106)
                        .padding(5)
                        .background {
                            if model.selection.contains(entry.id) {
                                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18))
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { model.open([entry.id]) }
                        .onTapGesture { model.selectIcon(entry.id) }
                        .contextMenu { actionMenu(model.selection.contains(entry.id) ? model.visibleSelection : [entry.id]) }
                        .accessibilityLabel(entry.name)
                        .accessibilityAddTraits(model.selection.contains(entry.id) ? .isSelected : [])
                    }
                }
                .padding(18)
                if model.displayed.isEmpty { emptyMessage.padding(36) }
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    private var emptyMessage: some View {
        VStack(spacing: 8) {
            Image(systemName: model.query.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 30)).foregroundStyle(.tertiary)
            Text(model.query.isEmpty ? "此文件夹为空" : "没有匹配的文件")
                .font(.headline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func actionMenu(_ ids: Set<URL>) -> some View {
        if ids.isEmpty {
            Button("新建文件夹") { model.askNewFolder() }
            Button("粘贴项目") { model.paste(move: false) }
        } else {
            Button("打开") { model.open(ids) }
            if ids.count == 1, let url = ids.first {
                Button("快速查看") { model.quickLook = url }
                Button("重新命名") { model.prompt = .rename(url) }
                if model.entries.first(where: { $0.id == url })?.isDirectory == true {
                    Button("在新标签页中打开") { model.newTab(url) }
                    Button("添加到收藏") { model.pin(url) }
                }
            }
            Divider()
            Button("复制") { model.copy(ids) }
            Button("复制路径") { model.copyPaths(ids) }
            Button("在访达中显示") { model.reveal(ids) }
            Divider()
            Button("移到废纸篓…", role: .destructive) { model.askTrash(ids) }
                .disabled(model.busy)
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let entry = model.selectedEntries.first, model.selectedEntries.count == 1 {
                    FileIcon(url: entry.url, size: 90).frame(maxWidth: .infinity)
                    Text(entry.name).font(.headline).textSelection(.enabled)
                    LabeledContent("种类", value: entry.kind)
                    LabeledContent("大小", value: entry.displaySize)
                    LabeledContent("修改日期", value: entry.modified == .distantPast ? "—" : entry.modified.formatted())
                    Divider()
                    Text("位置").foregroundStyle(.secondary)
                    Text(entry.url.deletingLastPathComponent().path).font(.caption).textSelection(.enabled)
                    Button("快速查看") { model.quickLook = entry.url }.frame(maxWidth: .infinity)
                } else {
                    Image(systemName: "info.circle").font(.largeTitle).foregroundStyle(.secondary)
                    Text(model.visibleSelection.isEmpty ? "选择一个项目以查看信息" : "已选择 \(model.visibleSelection.count) 个项目")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
        .background(.bar)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(FileSystem.ancestors(of: model.location), id: \.self) { url in
                        if url.path != "/" {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button {
                            model.openDirectory(url)
                        } label: {
                            Label(url.path == "/" ? "Macintosh HD" : url.lastPathComponent,
                                  systemImage: url.path == "/" ? "internaldrive" : "folder")
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderless)
                        .help(url.path)
                    }
                    Button { model.askGoTo() } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless)
                        .help("输入文件夹路径")
                }
            }
            Spacer(minLength: 8)
            if model.loading || model.busy { ProgressView().controlSize(.small) }
            Text(model.visibleSelection.isEmpty ? "\(model.displayed.count) 个项目" :
                    "已选择 \(model.visibleSelection.count) / \(model.displayed.count) 个项目")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }
}

private struct FileIcon: View {
    let url: URL
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

@MainActor
private struct TreeFolder: View {
    let url: URL
    @ObservedObject var model: BrowserModel
    @State private var expanded = false
    @State private var children: [FileEntry] = []
    @State private var loaded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(children) { child in
                TreeFolder(url: child.url, model: model)
            }
            if loaded && children.isEmpty { Text("无子文件夹").font(.caption).foregroundStyle(.secondary) }
        } label: {
            Button { model.openDirectory(url) } label: {
                Label(url.lastPathComponent, systemImage: "folder")
                    .lineLimit(1)
            }.buttonStyle(.plain)
        }
        .task(id: expanded) {
            guard expanded else { return }
            let directory = url
            let items = await Task.detached(priority: .utility) {
                (try? FileSystem.directory(directory)) ?? []
            }.value
            guard !Task.isCancelled else { return }
            children = items.filter(\.isDirectory).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            loaded = true
        }
    }
}

private struct NameSheet: View {
    let prompt: NamePrompt
    var action: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    init(prompt: NamePrompt, path: String, action: @escaping (String) -> Void) {
        self.prompt = prompt; self.action = action
        switch prompt {
        case .folder: _text = State(initialValue: "未命名文件夹")
        case .rename(let url): _text = State(initialValue: url.lastPathComponent)
        case .goTo: _text = State(initialValue: path)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(prompt.title).font(.headline)
            TextField("名称或路径", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { finish() }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("好") { finish() }.keyboardShortcut(.defaultAction)
                    .disabled(text.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear { focused = true }
    }
    private func finish() { guard !text.isEmpty else { return }; dismiss(); action(text) }
}
#endif
