import Foundation

struct SSHConnection: Identifiable, Equatable {
    let id: UUID = UUID()
    let pid: Int?
    let host: String
    let user: String?
    let port: Int?
    let isControlMaster: Bool
    let socketPath: String?
    let rawCommand: String

    var displayName: String {
        var name = ""
        if let u = user { name += u + "@" }
        name += host
        if let p = port, p != 22 { name += ":\(p)" }
        return name
    }

    var statusIcon: String {
        if isControlMaster { return "⚡" }
        if socketPath != nil { return "🔌" }
        return "→"
    }

    static func == (lhs: SSHConnection, rhs: SSHConnection) -> Bool {
        lhs.pid == rhs.pid && lhs.socketPath == rhs.socketPath
    }
}
