import Foundation
import AppKit
import Combine

class SSHMonitor: ObservableObject {
    @Published var connections: [SSHConnection] = []
    @Published var lastRefresh: Date = Date()

    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        timer?.invalidate()
    }

    func refresh() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let conns = Self.detectConnections()
            DispatchQueue.main.async {
                self?.connections = conns
                self?.lastRefresh = Date()
            }
        }
    }

    // MARK: - Detection

    static func detectConnections() -> [SSHConnection] {
        var connections: [SSHConnection] = []
        var knownSockets = Set<String>()

        // 1. Parse running ssh processes
        let psOutput = shell("ps -eo pid,args")
        for line in psOutput.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let parts = trimmed.components(separatedBy: .whitespaces)
            guard parts.count >= 2, let pid = Int(parts[0]) else { continue }

            let args = Array(parts.dropFirst())
            guard let exe = args.first else { continue }

            // Must be the ssh binary (not sshd, git, rsync over ssh, etc.)
            let basename = URL(fileURLWithPath: exe).lastPathComponent
            guard basename == "ssh" else { continue }

            if let conn = parseSSHArgs(args: args, pid: pid) {
                connections.append(conn)
                if let sp = conn.socketPath { knownSockets.insert(sp) }
            }
        }

        // 2. Scan ~/.ssh for orphan control master sockets
        let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if let entries = try? FileManager.default.contentsOfDirectory(at: sshDir, includingPropertiesForKeys: [.fileResourceTypeKey]) {
            for entry in entries {
                guard !knownSockets.contains(entry.path) else { continue }
                // Check if it's a socket file
                guard let rtype = try? entry.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType,
                      rtype == .socket else { continue }

                // Verify it's an alive control master
                let check = shell("ssh -o BatchMode=yes -S '\(entry.path)' -O check x 2>&1")
                guard check.contains("Master running") else { continue }

                // Best-effort host extraction from socket filename
                // Common patterns: ~/.ssh/cm_user@host:port or ~/.ssh/controlmaster-host-user
                let filename = entry.lastPathComponent
                let host = guessHostFromSocketName(filename)

                connections.append(SSHConnection(
                    pid: nil,
                    host: host ?? filename,
                    user: nil,
                    port: nil,
                    isControlMaster: true,
                    socketPath: entry.path,
                    rawCommand: "ssh -S \(entry.path)"
                ))
            }
        }

        return connections
    }

    static func parseSSHArgs(args: [String], pid: Int) -> SSHConnection? {
        var host = ""
        var user: String? = nil
        var port: Int? = nil
        var socketPath: String? = nil
        var isControlMaster = false

        let singleFlags: Set<String> = ["-A","-a","-C","-f","-G","-g","-K","-k","-M",
                                         "-N","-n","-q","-s","-T","-t","-V","-v","-X","-x","-Y","-y"]
        let paramFlags: Set<String> = ["-b","-c","-D","-E","-e","-F","-I","-i","-J",
                                        "-L","-l","-m","-O","-o","-p","-Q","-R","-S",
                                        "-w","-W"]

        var i = 1
        while i < args.count {
            let arg = args[i]

            if singleFlags.contains(arg) {
                if arg == "-M" { isControlMaster = true }
                i += 1
                continue
            }

            if paramFlags.contains(arg) {
                i += 1
                guard i < args.count else { break }
                let val = args[i]
                switch arg {
                case "-l": user = val
                case "-p": port = Int(val)
                case "-S": socketPath = val
                default: break
                }
                i += 1
                continue
            }

            // Compound flags like -p22
            if arg.hasPrefix("-") && arg.count > 2 {
                let flag = String(arg.prefix(2))
                let val = String(arg.dropFirst(2))
                switch flag {
                case "-p": port = Int(val)
                case "-l": user = val
                case "-S": socketPath = val
                default: break
                }
                i += 1
                continue
            }

            // Non-flag: first one is [user@]host, rest may be remote command
            if !arg.hasPrefix("-") && host.isEmpty {
                if arg.contains("@") {
                    let s = arg.components(separatedBy: "@")
                    user = s[0]
                    host = s.dropFirst().joined(separator: "@")
                } else {
                    host = arg
                }
            }

            i += 1
        }

        guard !host.isEmpty else { return nil }

        return SSHConnection(
            pid: pid,
            host: host,
            user: user,
            port: port,
            isControlMaster: isControlMaster,
            socketPath: socketPath,
            rawCommand: args.joined(separator: " ")
        )
    }

    static func guessHostFromSocketName(_ name: String) -> String? {
        // patterns: user@host:port, host, controlmaster-host-22-user
        if name.contains("@") {
            return name.components(separatedBy: "@").last?.components(separatedBy: ":").first
        }
        return nil
    }

    // MARK: - Actions

    func killConnection(_ conn: SSHConnection) {
        if let pid = conn.pid {
            Self.shell("kill \(pid)")
        }
        if let socket = conn.socketPath {
            // Ask control master to exit gracefully
            Self.shell("ssh -S '\(socket)' -O exit x 2>/dev/null || true")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.refresh()
        }
    }

    func reuseInTerminal(_ conn: SSHConnection) {
        let cmd = buildReuseCommand(conn)
        // Open a new Terminal window with the command
        let script = "tell application \"Terminal\" to do script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\""
        Self.shell("osascript -e '\(script)'")
    }

    func copyReuseCommand(_ conn: SSHConnection) {
        let cmd = buildReuseCommand(conn)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
    }

    func buildReuseCommand(_ conn: SSHConnection) -> String {
        var parts = ["ssh"]
        if let socket = conn.socketPath {
            parts += ["-S", socket]
        }
        if let port = conn.port, port != 22 {
            parts += ["-p", "\(port)"]
        }
        if let user = conn.user {
            parts.append("\(user)@\(conn.host)")
        } else {
            parts.append(conn.host)
        }
        return parts.joined(separator: " ")
    }

    @discardableResult
    static func shell(_ cmd: String) -> String {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd]
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
