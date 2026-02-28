import SwiftUI

struct SSHMenuView: View {
    @EnvironmentObject var monitor: SSHMonitor

    var body: some View {
        Group {
            if monitor.connections.isEmpty {
                Text("No active SSH connections")
                    .foregroundColor(.secondary)
            } else {
                ForEach(monitor.connections) { conn in
                    connectionMenu(conn)
                }
            }
        }

        Divider()

        Button("Refresh") { monitor.refresh() }
            .keyboardShortcut("r")

        Text("Updated \(monitor.lastRefresh, style: .time)")
            .foregroundColor(.secondary)
            .font(.caption)

        Divider()

        Button("Quit SSHMenuBar") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    @ViewBuilder
    func connectionMenu(_ conn: SSHConnection) -> some View {
        Menu {
            // --- Info section ---
            Text(conn.displayName)
                .font(.headline)

            if let pid = conn.pid {
                Text("PID: \(pid)")
            }
            if let port = conn.port {
                Text("Port: \(port)")
            }
            if conn.isControlMaster {
                Text("⚡ Control Master")
            }
            if conn.socketPath != nil {
                Text("🔌 Has control socket")
            }

            Divider()

            // --- Actions ---
            Button("Open New Shell (Terminal)") {
                monitor.reuseInTerminal(conn)
            }

            Button("Copy Reuse Command") {
                monitor.copyReuseCommand(conn)
            }

            if let socket = conn.socketPath {
                Button("Copy Socket Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(socket, forType: .string)
                }
                Button("Check Master Status") {
                    let result = SSHMonitor.shell("ssh -S '\(socket)' -O check x 2>&1")
                    showAlert(title: "Control Master Status", message: result.isEmpty ? "No response" : result)
                }
            }

            Divider()

            Button("Kill Session", role: .destructive) {
                monitor.killConnection(conn)
            }

        } label: {
            Label {
                Text(conn.displayName)
                    .font(.system(.body, design: .monospaced))
            } icon: {
                Image(systemName: conn.isControlMaster ? "server.rack" : "terminal")
            }
        }
    }

    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
