import Foundation

/// Lets the `timeblocks` command reach the running app.
nonisolated enum CommandServer {
    /// Whoever asks gets an answer for as long as the app runs.
    static func start(at url: URL, answer: @escaping @Sendable (CommandRequest) async -> CommandAnswer) {
        guard let listener = listen(at: url) else { return }
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                guard client >= 0 else {
                    if errno != EINTR, errno != ECONNABORTED { sleep(1) }
                    continue
                }
                DispatchQueue.global(qos: .userInitiated).async { serve(client, answer: answer) }
            }
        }
    }

    private static func listen(at url: URL) -> Int32? {
        guard let address = CommandSocket.address(of: url) else { return nil }
        let path = url.path(percentEncoded: false)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let listener = CommandSocket.make()
        guard listener >= 0 else { return nil }
        // Left over from the last time the app ran.
        unlink(path)
        // Nobody can connect before `listen`, so there is no moment when others could.
        guard CommandSocket.use(address, { bind(listener, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              Darwin.listen(listener, SOMAXCONN) == 0 else {
            close(listener)
            return nil
        }
        return listener
    }

    private static func serve(_ client: Int32, answer: @escaping @Sendable (CommandRequest) async -> CommandAnswer) {
        CommandSocket.prepare(client)
        CommandSocket.setTimeout(5, of: client)
        var user = uid_t.max, group = gid_t.max
        // The file's permissions say the same. This also turns away the administrator.
        guard getpeereid(client, &user, &group) == 0, user == getuid(),
              let line = CommandSocket.receive(from: client, atMost: CommandSocket.mostBytes) else {
            close(client)
            return
        }
        let request = try? JSONDecoder().decode(CommandRequest.self, from: line)
        Task {
            let reply = if let request { await answer(request) } else {
                CommandAnswer(error: "Time Blocks didn’t understand that. It may be another version than this command, so quit and reopen it.")
            }
            _ = CommandSocket.send(reply, to: client)
            close(client)
        }
    }
}
