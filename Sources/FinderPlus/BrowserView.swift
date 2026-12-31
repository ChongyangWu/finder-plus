#if os(macOS)
import AppKit
import SwiftUI
import FinderCore
import QuickLook

@MainActor
struct BrowserView: View {
    @StateObject private var primaryModel = BrowserModel()
    @StateObject private var secondaryModel = BrowserModel()
    @State private var dualPane = false
    @State private var activeRight = false
    @State private var secondaryInitialized = false
    @State private var sidebarVisible = true
    @State private var treeRoot = FileManager.default.homeDirectoryForCurrentUser
    @State private var treeRefreshID = UUID()

    private var model: BrowserModel { dualPane && activeRight ? secondaryModel : primaryModel }
    private var otherModel: BrowserModel { activeRight ? primaryModel : secondaryModel }
    private var canTransfer: Bool {
        dualPane && !model.busy && !model.loading && !model.displaying &&
            !otherModel.busy && !otherModel.loading && !otherModel.displaying &&
            !model.visibleSelection.isEmpty &&
            model.location.path != otherModel.location.path
    }

    private func activate(_ pane: BrowserModel) {
        activeRight = dualPane && pane === secondaryModel
    }

    private func toggleDualPane() {
        dualPane.toggle()
        if dualPane && !secondaryInitialized {
            secondaryInitialized = true
            if secondaryModel.location.path == primaryModel.location.path {
                secondaryModel.reload()
            } else {
                secondaryModel.openDirectory(primaryModel.location)
            }
        }
        if !dualPane { activeRight = false }
    }

    private func transferToOtherPane(move: Bool) {
        guard canTransfer else { return }
        let source = model
        let target = otherModel
        let destination = target.location
        let urls = source.visibleSelection
        if move {
            let alert = NSAlert()
            alert.messageText = "将 \(urls.count) 个项目移动到另一侧？"
            alert.informativeText = destination.path
            alert.addButton(withTitle: "移动")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        source.transfer(urls, to: destination, move: move) {
            if target.location.path == destination.path && !target.loading {
                target.reload()
            }
        }
    }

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
        HSplitView {
            if sidebarVisible {
                sidebar.frame(minWidth: 168, idealWidth: 210, maxWidth: 320)
            }
            if dualPane {
                HSplitView {
                    browserDetail(primaryModel).frame(minWidth: 250, maxWidth: .infinity)
                    browserDetail(secondaryModel).frame(minWidth: 250, maxWidth: .infinity)
                }
            } else {
                browserDetail(primaryModel).frame(minWidth: 440, maxWidth: .infinity)
            }
        }
        .navigationTitle(model.tabs[model.activeIndex].title)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { sidebarVisible.toggle() } label: { Label("显示侧边栏", systemImage: "sidebar.left") }
                    .help("显示或隐藏侧边栏")
                Button { model.goBack() } label: { Label("后退", systemImage: "chevron.left") }
                    .disabled(!model.canGoBack)
                    .help("后退 (⌘[)")
                Button { model.goForward() } label: { Label("前进", systemImage: "chevron.right") }
                    .disabled(!model.canGoForward)
                    .help("前进 (⌘])")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { toggleDualPane() } label: {
                    Label("双窗格", systemImage: "rectangle.split.2x1")
                }
                .help(dualPane ? "返回单窗格" : "显示双窗格")
                if dualPane {
                    Menu {
                        Button("复制到另一侧") { transferToOtherPane(move: false) }
                        Button("移动到另一侧…") { transferToOtherPane(move: true) }
                        Divider()
                        Text(otherModel.location.path)
                    } label: {
                        Label("传输文件", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(!canTransfer)
                    .help("在两个窗格之间传输选中文件")
                }
                Picker("显示方式", selection: Binding(get: { model.layout }, set: { model.layout = $0 })) {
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
                    Picker("排序方式", selection: Binding(get: { model.sortField }, set: { model.sortField = $0 })) {
                        ForEach(FileSortField.allCases) { field in Text(field.title).tag(field) }
                    }
                    Toggle("升序", isOn: Binding(get: { model.sortAscending }, set: { model.sortAscending = $0 }))
                    Divider()
                    Toggle("显示隐藏文件", isOn: Binding(get: { model.showHidden }, set: { model.showHidden = $0 }))
                    Button("刷新") { model.reload() }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .help("更多操作")
            }
        }
        .searchable(text: Binding(get: { model.query }, set: { model.setSearch($0) }), placement: .toolbar, prompt: "搜索此文件夹")
        .focusedSceneValue(\.browserModel, model)
        .quickLookPreview(Binding(get: { model.quickLook }, set: { model.quickLook = $0 }))
        .onAppear {
            model.reload()
            #if DEBUG
            DemoCapture.schedule(model: model)
            #endif
        }
        .onChange(of: model.location) { location in
            // Keep the selected folder discoverable when navigation leaves the
            // currently displayed root (e.g. via sidebar favorites or Go To).
            if ExplorerPath.relativeComponents(root: treeRoot, target: location) == nil {
                treeRoot = location
            }
        }
        .sheet(item: Binding(get: { model.prompt }, set: { model.prompt = $0 })) { prompt in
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
                            isPresented: Binding(get: { model.confirmTrash }, set: { model.confirmTrash = $0 }), titleVisibility: .visible) {
            Button("移到废纸篓", role: .destructive) { model.trash() }
            Button("取消", role: .cancel) { model.trashTargets = [] }
        } message: { Text("可以在系统废纸篓中恢复这些项目。") }
    }

    private func browserDetail(_ pane: BrowserModel) -> some View {
        BrowserPane(
            model: pane,
            dualPane: dualPane,
            isActive: model === pane,
            onActivate: { activate(pane) }
        )
    }

    private var sidebar: some View {
        VSplitView {
            favoritesList
                .frame(minHeight: 124, idealHeight: 200, maxHeight: 275)
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Text("文件夹")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        treeRefreshID = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("刷新目录树")
                    Menu {
                        Button("当前文件夹作为根目录") { treeRoot = model.location }
                        Button("个人文件夹") { treeRoot = home }
                        Button("Macintosh HD") { treeRoot = URL(fileURLWithPath: "/", isDirectory: true) }
                        Divider()
                        Button("选择文件夹…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            panel.directoryURL = treeRoot
                            if panel.runModal() == .OK, let url = panel.url {
                                treeRoot = url
                                model.openDirectory(url)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .help("选择目录树根目录")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                ExplorerOutlineView(model: model, rootURL: treeRoot, refreshID: treeRefreshID)
            }
            .frame(minHeight: 110, maxHeight: .infinity)
        }
        .background(.bar)
    }

    private var favoritesList: some View {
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

        }
        .listStyle(.sidebar)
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
