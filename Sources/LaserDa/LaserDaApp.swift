import SwiftUI
import AppKit

@main
@MainActor
struct LaserDaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var grbl = GrblController()
    @StateObject private var project = ProjectModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    /// ⌘Z / ⇧⌘Z: đang gõ trong ô nhập thì hoàn tác chữ trong ô đó, còn lại hoàn tác thay đổi của dự án.
    private func editUndo(redo: Bool) {
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, let um = tv.undoManager,
           redo ? um.canRedo : um.canUndo {
            redo ? um.redo() : um.undo()
            return
        }
        redo ? project.redo() : project.undo()
    }

    var body: some Scene {
        WindowGroup("LASERAPP – Sculpfun S10") {
            ContentView()
                .environmentObject(grbl)
                .environmentObject(project)
                .frame(minWidth: 1180, minHeight: 760)
                .background(WindowReader { appDelegate.attach($0) })
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Mở…") { NotificationCenter.default.post(name: .openFile, object: nil) }.keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Lưu dự án") { project.saveProject() }.keyboardShortcut("s", modifiers: .command)
                Button("Lưu dự án thành…") { project.saveProject(ask: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Ẩn cửa sổ") {
                    // cửa sổ phụ (nếu có) thì đóng bình thường
                    if let k = NSApp.keyWindow, k !== appDelegate.mainWindow { k.performClose(nil) } else { appDelegate.hideWindow() }
                }.keyboardShortcut("w", modifiers: .command)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Hoàn tác") { editUndo(redo: false) }.keyboardShortcut("z", modifiers: .command)
                Button("Làm lại") { editUndo(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }
    }
}
