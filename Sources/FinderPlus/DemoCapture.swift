#if os(macOS) && DEBUG
import AppKit
import Foundation

/// Development-only documentation capture. It never runs unless both demo and
/// output paths are explicitly provided, and is excluded from the release app.
@MainActor
enum DemoCapture {
    static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["FINDERPLUS_DEMO_DIRECTORY"],
              ProcessInfo.processInfo.environment["FINDERPLUS_CAPTURE_PATH"] != nil else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static var started = false

    static func schedule(model: BrowserModel) {
        guard directory != nil, !started,
              let output = ProcessInfo.processInfo.environment["FINDERPLUS_CAPTURE_PATH"] else { return }
        started = true

        Task {
            NSApp.setActivationPolicy(.regular)
            if ProcessInfo.processInfo.environment["FINDERPLUS_CAPTURE_APPEARANCE"] == "dark" {
                NSApp.appearance = NSAppearance(named: .darkAqua)
                model.layout = .icons
            } else {
                NSApp.appearance = NSAppearance(named: .aqua)
                model.layout = .list
            }
            for _ in 0..<30 {
                if !model.loading && !model.entries.isEmpty && NSApp.windows.contains(where: { $0.isVisible }) {
                    break
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }

            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let view = window.contentView?.superview ?? window.contentView else {
                NSApp.terminate(nil)
                return
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            window.displayIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if let png = bitmap.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: output), options: .atomic)
                }
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
