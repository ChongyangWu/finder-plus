#if os(macOS)
import AppKit
import FinderCore
import SwiftUI
import QuickLook

/// A single pane owns presentation only. Navigation and filesystem state are
/// provided by its independent BrowserModel.
@MainActor
struct BrowserPane: View {
    @ObservedObject var model: BrowserModel
    let dualPane: Bool
    let isActive: Bool
    let onActivate: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            tabBar(model: model)
            Divider()
            HStack(spacing: 0) {
                content(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.inspector && (!dualPane || isActive) {
                    Divider()
                    inspector(model: model).frame(width: 220)
                }
            }
            Divider()
            statusBar(model: model)
        }
        .overlay(alignment: .top) {
            if dualPane && isActive {
                Rectangle().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false)
            }
        }
        .quickLookPreview($model.quickLook)
        .sheet(item: $model.prompt) { prompt in
            NameSheet(prompt: prompt) { value in
                model.submit(prompt, value: value)
            }
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("好", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog(
            "将 \(model.trashTargets.count) 个项目移到废纸篓？",
            isPresented: $model.confirmTrash,
            titleVisibility: .visible
        ) {
            Button("移到废纸篓", role: .destructive) { model.trash() }
            Button("取消", role: .cancel) { model.trashTargets = [] }
        } message: {
            Text("可以在系统废纸篓中恢复这些项目。")
        }
    }

    private func tabBar(model: BrowserModel) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { tab in
                        HStack(spacing: 8) {
                            Button { onActivate(); model.switchTab(tab.id) } label: {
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
                                Button { onActivate(); model.closeTab(tab.id) } label: {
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
            Button { onActivate(); model.newTab() } label: {
                Image(systemName: "plus").frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("新建标签页 (⌘T)")
            .padding(.trailing, 8)
        }
        .background(.bar)
    }

    @ViewBuilder private func content(model: BrowserModel) -> some View {
        if (model.loading || model.displaying) && model.displayed.isEmpty {
            ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.layout == .list {
            NativeFileTable(model: model, onActivate: onActivate)
                .overlay(alignment: .center) {
                    if model.displayed.isEmpty { emptyMessage(model: model).allowsHitTesting(false) }
                }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 10)], spacing: 18) {
                    ForEach(model.displayed) { entry in
                        VStack(spacing: 7) {
                            FileIcon(url: entry.url, size: 64, isDirectory: entry.isDirectory)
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
                        .onTapGesture(count: 2) { onActivate(); model.open([entry.id]) }
                        .onTapGesture { onActivate(); model.selectIcon(entry.id) }
                        .contextMenu { actionMenu(model.selection.contains(entry.id) ? model.visibleSelection : [entry.id], model: model) }
                        .accessibilityLabel(entry.name)
                        .accessibilityAddTraits(model.selection.contains(entry.id) ? .isSelected : [])
                    }
                }
                .padding(18)
                if model.displayed.isEmpty { emptyMessage(model: model).padding(36) }
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    private func emptyMessage(model: BrowserModel) -> some View {
        VStack(spacing: 8) {
            Image(systemName: model.query.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 30)).foregroundStyle(.tertiary)
            Text(model.query.isEmpty ? "此文件夹为空" : "没有匹配的文件")
                .font(.headline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func actionMenu(_ ids: Set<URL>, model: BrowserModel) -> some View {
        if ids.isEmpty {
            Button("新建文件夹") { onActivate(); model.askNewFolder() }
            Button("粘贴项目") { onActivate(); model.paste(move: false) }
        } else {
            Button("打开") { onActivate(); model.open(ids) }
            if ids.count == 1, let url = ids.first {
                Button("快速查看") { onActivate(); model.preview(url) }
                Button("重新命名") { onActivate(); model.askRename(url) }
                    .disabled(model.busy || !model.isReady)
                if model.entry(for: url)?.isDirectory == true {
                    Button("在新标签页中打开") { onActivate(); model.newTab(url) }
                    Button("添加到收藏") { onActivate(); model.pin(url) }
                }
            }
            Divider()
            Button("复制") { onActivate(); model.copy(ids) }
            Button("复制路径") { onActivate(); model.copyPaths(ids) }
            Button("在访达中显示") { onActivate(); model.reveal(ids) }
            Divider()
            Button("移到废纸篓…", role: .destructive) { onActivate(); model.askTrash(ids) }
                .disabled(model.busy || !model.isReady)
        }
    }

    private func inspector(model: BrowserModel) -> some View {
        let selected = model.selectedEntries
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let entry = selected.first, selected.count == 1 {
                    FileIcon(url: entry.url, size: 90, isDirectory: entry.isDirectory).frame(maxWidth: .infinity)
                    Text(entry.name).font(.headline).textSelection(.enabled)
                    infoRow("种类", entry.kind)
                    infoRow("大小", entry.displaySize)
                    infoRow("修改日期", entry.modified == .distantPast ? "—" : entry.modified.formatted())
                    Divider()
                    Text("位置").foregroundStyle(.secondary)
                    Text(entry.url.deletingLastPathComponent().path).font(.caption).textSelection(.enabled)
                    Button("快速查看") { onActivate(); model.preview(entry.url) }.frame(maxWidth: .infinity)
                } else {
                    Image(systemName: "info.circle").font(.largeTitle).foregroundStyle(.secondary)
                    Text(selected.isEmpty ? "选择一个项目以查看信息" : "已选择 \(selected.count) 个项目")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
        .background(.bar)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func statusBar(model: BrowserModel) -> some View {
        let selectedCount = model.visibleSelection.count
        let visibleCount = model.visibleCount
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(FileSystem.ancestors(of: model.location), id: \.self) { url in
                        if url.path != "/" {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button {
                            onActivate()
                            model.openDirectory(url)
                        } label: {
                            Label(url.path == "/" ? "Macintosh HD" : url.lastPathComponent,
                                  systemImage: url.path == "/" ? "internaldrive" : "folder")
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderless)
                        .help(url.path)
                    }
                    Button { onActivate(); model.askGoTo() } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless)
                        .help("输入文件夹路径")
                }
            }
            Spacer(minLength: 8)
            if model.loading || model.displaying || model.busy { ProgressView().controlSize(.small) }
            Text(selectedCount == 0 ? "\(visibleCount) 个项目" :
                    "已选择 \(selectedCount) / \(visibleCount) 个项目")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }
}

@MainActor
private struct FileIcon: View {
    let url: URL
    let size: CGFloat
    var isDirectory = false
    var body: some View {
        Image(nsImage: FileIconCache.icon(for: url, isDirectory: isDirectory))
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

#endif
