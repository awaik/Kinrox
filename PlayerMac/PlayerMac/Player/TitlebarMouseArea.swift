import AppKit
import SwiftUI

/// What macOS does on a title bar double-click: System Settings → Desktop & Dock.
enum TitlebarDoubleClickAction: Equatable {
    case zoom, minimize, none

    static let defaultsKey = "AppleActionOnDoubleClick"

    /// "Fill" has no public API. Zoom gives this window the same frame, because the window
    /// has no maximum size. A missing value means the user kept the system default.
    init(setting: String?) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .none
        default: self = .zoom
        }
    }

    static var current: Self {
        Self(setting: UserDefaults.standard.string(forKey: defaultsKey))
    }

    @MainActor func perform(on window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        switch self {
        case .zoom: window.zoom(nil)
        case .minimize: window.miniaturize(nil)
        case .none: break
        }
    }
}

/// Background of a header drawn over the transparent system title bar. SwiftUI content
/// covers the native bar, so its empty space handles dragging and double-clicks here.
struct TitlebarMouseArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarMouseView { TitlebarMouseView() }
    func updateNSView(_ nsView: TitlebarMouseView, context: Context) {}
}

final class TitlebarMouseView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // The second press waits for mouseUp, where macOS performs the title bar action.
        if event.clickCount == 1 { window?.performDrag(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2, let window else { return }
        TitlebarDoubleClickAction.current.perform(on: window)
    }
}
