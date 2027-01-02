import Foundation

/// What the `timeblocks` command asks the running app to do. The command and the app share this file.
nonisolated struct CommandRequest: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable { case list, add, edit, complete, remove, start, stop }

    var action: Action
    /// A task's name, its id or the beginning of that.
    var task: String?
    var title: String?
    var minutes: Int?
}

nonisolated struct CommandAnswer: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        enum Day: String, Codable, Sendable { case today, tomorrow }
        enum Status: String, Codable, Sendable { case notStarted = "not started", running, paused, completed, removed }

        var id: String
        var title: String
        var day: Day
        var status: Status
        var plannedMinutes: Int
        var spentSeconds: Int
        /// Below zero once it takes longer than planned.
        var remainingSeconds: Int
    }

    /// All open tasks for `list`, and otherwise the one that was changed.
    var tasks: [Entry]?
    var message: String?
    var error: String?
}

/// Where the command and the app meet: a file that only programs of the same person can use.
/// Nothing listens on the network.
nonisolated enum CommandSocket {
    /// Far more than any request needs.
    static let mostBytes = 64 * 1024

    /// A copy with another bundle id, such as one for testing, has its own.
    static func url(bundleID: String) -> URL {
        let name = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return .applicationSupportDirectory.appending(path: "Time Blocks/\(name).sock")
    }

    /// Nil if the path is longer than macOS allows for these.
    static func address(of url: URL) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path(percentEncoded: false).utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        return address
    }

    /// Calls `bind` or `connect`, which both want the address in the same odd form.
    static func use(_ address: sockaddr_un, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func make() -> Int32 {
        let socket = socket(AF_UNIX, SOCK_STREAM, 0)
        if socket >= 0 { prepare(socket) }
        return socket
    }

    /// Programs started from here don't get it, and someone hanging up doesn't end this one.
    static func prepare(_ socket: Int32) {
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setTimeout(_ seconds: Int, of socket: Int32) {
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(socket, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    /// Each message is one line of JSON.
    static func send(_ message: some Encodable, to socket: Int32) -> Bool {
        guard var data = try? JSONEncoder().encode(message) else { return false }
        data.append(UInt8(ascii: "\n"))
        return data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(socket, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }

    /// The next line, or nil if it doesn't come, or never ends.
    static func receive(from socket: Int32, atMost limit: Int = .max) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while data.count <= limit {
            let count = read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let end = buffer[..<count].firstIndex(of: UInt8(ascii: "\n")) { return data + buffer[..<end] }
            data.append(contentsOf: buffer[..<count])
        }
        return nil
    }
}
