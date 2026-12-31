#if os(macOS)
import AppKit
import SwiftUI
import FinderCore
import Combine

@MainActor
struct BrowserView: View {
    @StateObject private var primaryModel = BrowserModel()
    @StateObject private var secondaryModel = BrowserModel()
    @State private var dualPane = false
    @State private var activeRight = false
    @State private var secondaryInitialized = false
    @State private var sidebarVisible = true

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
                secondaryModel.reload(recordVisit: true)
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
        source.transfer(urls, to: destination, move: move)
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
                    Image(systemName: "list.bullet.indent").help("树形列表").tag(BrowserLayout.list)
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
        .onAppear {
            primaryModel.reload(recordVisit: true)
            #if DEBUG
            DemoCapture.schedule(model: model)
            #endif
        }
        .onReceive(FileMutationCoordinator.shared.changes) { folders in
            primaryModel.filesDidChange(folders)
            if secondaryInitialized { secondaryModel.filesDidChange(folders) }
        }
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
        SidebarView(model: model)
            .background(.bar)
    }

}

struct NameSheet: View {
    let prompt: NamePrompt
    var action: (String) -> Void
    @State private var text: String
    @State private var submitted = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    init(prompt: NamePrompt, action: @escaping (String) -> Void) {
        self.prompt = prompt
        self.action = action
        switch prompt {
        case .folder: _text = State(initialValue: "未命名文件夹")
        case .rename(let url): _text = State(initialValue: url.lastPathComponent)
        case .goTo(let base): _text = State(initialValue: base.path)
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
    private func finish() {
        guard !submitted, !text.isEmpty else { return }
        submitted = true
        dismiss()
        action(text)
    }
}
#endif
