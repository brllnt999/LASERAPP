import SwiftUI
import AppKit

/// Nút X (và ⌘W) chỉ ẩn cửa sổ: job, kết nối máy, gốc và file đang mở được giữ nguyên.
/// Bấm biểu tượng trên Dock thì hiện lại đúng cửa sổ đó.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    var mainWindow: NSWindow? { window }

    private var hideAfterFullScreen = false

    func attach(_ w: NSWindow) {
        if window !== w {
            NotificationCenter.default.addObserver(self, selector: #selector(didExitFullScreen),
                                                   name: NSWindow.didExitFullScreenNotification, object: w)
        }
        window = w
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true                  // thanh tiêu đề liền màu với nền app
        w.backgroundColor = NSColor(Hero.background)
        let x = w.standardWindowButton(.closeButton)
        x?.target = self
        x?.action = #selector(hideWindow)
    }

    @objc func hideWindow() {
        // hộp thoại đang mở thì phải trả lời trước
        guard let w = window, w.attachedSheet == nil else { NSSound.beep(); return }
        if w.styleMask.contains(.fullScreen) {
            // thoát toàn màn hình xong mới ẩn, nếu không sẽ còn lại một màn hình đen
            hideAfterFullScreen = true
            w.toggleFullScreen(nil)
            return
        }
        w.orderOut(nil)
    }

    @objc private func didExitFullScreen() {
        guard let w = window else { return }
        attach(w)                       // nút X có thể được tạo lại khi đổi chế độ màn hình
        if hideAfterFullScreen { hideAfterFullScreen = false; w.orderOut(nil) }
    }

    func showWindow() {
        guard let w = window else { return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard window != nil else { return true }
        if window?.isVisible != true { showWindow() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Lấy cửa sổ AppKit chứa view SwiftUI.
struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    final class Probe: NSView {
        var found: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found?(window) }
        }
    }
    func makeNSView(context: Context) -> NSView { let v = Probe(); v.found = found; return v }
    func updateNSView(_ v: NSView, context: Context) { }
}
