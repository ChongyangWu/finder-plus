#if os(macOS)
import SwiftUI
import AppKit

@main
struct FinderPlusApp: App {
    var body: some Scene {
        WindowGroup("FinderPlus") {
            BrowserView()
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 1080, height: 680)
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified)
        .commands { BrowserCommands() }
    }
}

private struct BrowserFocusKey: FocusedValueKey {
    typealias Value = BrowserModel
}
extension FocusedValues {
    var browserModel: BrowserModel? {
        get { self[BrowserFocusKey.self] }
        set { self[BrowserFocusKey.self] = newValue }
    }
}

@MainActor
struct BrowserCommands: Commands {
    @FocusedValue(\.browserModel) private var model
    private var isTextEditing: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("新建标签页") { model?.newTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(model == nil)
            Button("关闭当前标签页") { model?.closeActiveTab() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled((model?.tabs.count ?? 0) < 2)
            Button("新建文件夹") { model?.askNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("打开") { model?.openSelection() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(model?.selection.isEmpty ?? true)
            Button("快速查看") { model?.previewSelection() }
                .keyboardShortcut(.space, modifiers: .command)
                .disabled(model?.selection.count != 1)
        }
        CommandMenu("前往") {
            Button("后退") { model?.goBack() }.keyboardShortcut("[", modifiers: .command)
                .disabled(!(model?.canGoBack ?? false))
            Button("前进") { model?.goForward() }.keyboardShortcut("]", modifiers: .command)
                .disabled(!(model?.canGoForward ?? false))
            Button("上一级文件夹") { model?.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model == nil)
            Button("前往文件夹…") { model?.askGoTo() }.keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("剪切") { if isTextEditing { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) } }
                .keyboardShortcut("x", modifiers: .command).disabled(!isTextEditing)
            Button("复制") {
                if isTextEditing { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                else { model?.copySelection() }
            }.keyboardShortcut("c", modifiers: .command)
            Button("粘贴") {
                if isTextEditing { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                else { model?.paste(move: false) }
            }.keyboardShortcut("v", modifiers: .command)
            Button("全选") {
                if isTextEditing { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                else if let model { model.selection = Set(model.displayed.map(\.id)) }
            }.keyboardShortcut("a", modifiers: .command)
            Button("将项目移动到此处") { model?.paste(move: true) }.keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(model == nil)
            Divider()
            Button("重新命名") { model?.askRename() }
                .disabled(model?.selection.count != 1)
            Button("移到废纸篓…") { model?.askTrash() }.keyboardShortcut(.delete, modifiers: .command)
                .disabled(model?.selection.isEmpty ?? true)
        }
        CommandGroup(after: .toolbar) {
            Button("显示或隐藏隐藏项目") { model?.toggleHidden() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("刷新") { model?.reload() }.keyboardShortcut("r", modifiers: .command)
                .disabled(model == nil)
        }
    }
}
#else
import Foundation
@main struct FinderPlusCLI {
    static func main() { print("FinderPlus requires macOS 14 or later.") }
}
#endif
