import SwiftUI
import AppKit

@main
@MainActor
struct LaserDaApp: App {
    @StateObject private var grbl = GrblController()
    @StateObject private var project = ProjectModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("LASERAPP – Sculpfun S10") {
            ContentView()
                .environmentObject(grbl)
                .environmentObject(project)
                .frame(minWidth: 1180, minHeight: 760)
        }
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
