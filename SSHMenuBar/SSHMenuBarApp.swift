import SwiftUI

@main
struct SSHMenuBarApp: App {
    @StateObject private var monitor = SSHMonitor()

    var body: some Scene {
        MenuBarExtra {
            SSHMenuView()
                .environmentObject(monitor)
        } label: {
            HStack(spacing: 2) {
                Image(systemName: monitor.connections.isEmpty ? "terminal" : "terminal.fill")
                if !monitor.connections.isEmpty {
                    Text("\(monitor.connections.count)")
                        .font(.system(size: 11, weight: .medium))
                }
            }
        }
        .menuBarExtraStyle(.menu)
    }
}
