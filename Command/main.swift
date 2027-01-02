import AppKit

// The `timeblocks` command. It only passes on what it is asked to the running app, which has the
// tasks, and opens that first if it isn't running.

let help = """
Manage your tasks in Time Blocks.

  timeblocks list                                 Today's and tomorrow's tasks
  timeblocks add <name> [--time 30m]              Add a task for today, 45m if no time is given
  timeblocks edit <task> [--title <name>] [--time 1h]
  timeblocks complete <task>                      Mark a task as done
  timeblocks remove <task>                        Delete a task for good
  timeblocks start <task>                         Start its timer, pausing any other
  timeblocks stop [<task>]                        Pause the running timer

<task> is an id from the list, or the task's exact name. Times look like 45m, 2h or 1h 30m.
Add --json for output that programs can read.
"""

struct Problem: Error {
    let text: String
    /// 1 if it didn't work, 2 if it was asked the wrong way.
    var code: Int32 = 1
}

// MARK: Reading the arguments

func parse(_ arguments: [String]) throws -> (request: CommandRequest, isJSON: Bool)? {
    var words: [String] = [], options: [String: String] = [:], isJSON = false
    var rest = arguments[...]
    while let argument = rest.popFirst() {
        switch argument {
        case "--":
            words += rest
            rest = []
        case "--json": isJSON = true
        case "--help", "-h": return nil
        case _ where argument.hasPrefix("--"):
            let parts = argument.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard ["title", "time"].contains(parts[0]) else { throw Problem(text: "There is no option \(argument).", code: 2) }
            guard let value = parts.count > 1 ? parts[1] : rest.popFirst() else {
                throw Problem(text: "--\(parts[0]) needs a value.", code: 2)
            }
            guard options.updateValue(value, forKey: parts[0]) == nil else {
                throw Problem(text: "--\(parts[0]) is there twice.", code: 2)
            }
        default: words.append(argument)
        }
    }
    guard let name = words.first, name != "help" else { return nil }
    guard let action = CommandRequest.Action(rawValue: name) else {
        throw Problem(text: "There is no command “\(name)”. `timeblocks help` shows them all.", code: 2)
    }
    // Also without quotes around a name of several words.
    let text = words.count > 1 ? words.dropFirst().joined(separator: " ") : nil
    let allowed: [String] = switch action {
    case .add: ["time"]
    case .edit: ["title", "time"]
    default: []
    }
    if let option = options.keys.first(where: { !allowed.contains($0) }) {
        throw Problem(text: "`timeblocks \(name)` has no option --\(option).", code: 2)
    }
    var request = CommandRequest(action: action)
    request.minutes = try options["time"].map(minutes)
    switch action {
    case .list: if text != nil { throw Problem(text: "`timeblocks list` takes nothing else.", code: 2) }
    case .add:
        guard let text else { throw Problem(text: "Say what the task is called: timeblocks add \"Write report\" --time 30m", code: 2) }
        request.title = text
    case .stop: request.task = text
    case .edit, .complete, .remove, .start:
        guard let text else { throw Problem(text: "Say which task, by its id or name: timeblocks \(name) <task>", code: 2) }
        request.task = text
        request.title = options["title"]
        if action == .edit, options.isEmpty { throw Problem(text: "Say what to change, with --title, --time or both.", code: 2) }
    }
    return (request, isJSON)
}

/// Stricter than the app's own field, which drops what doesn't belong while it is typed. Here,
/// "2 days" would silently become two minutes.
func minutes(from text: String) throws -> Int {
    let text = text.lowercased().trimmingCharacters(in: .whitespaces)
    let whole = /(\d+([.,]\d+)?\s*(h|hr|hrs|hour|hours))?\s*(\d+\s*(m|min|mins|minute|minutes)?)?|\d+:\d{2}/
    guard text.wholeMatch(of: whole) != nil, let minutes = DurationText.minutes(from: text) else {
        throw Problem(text: "“\(text)” isn’t a time from 1 minute to 24 hours. Use 45m, 2h or 1h 30m.", code: 2)
    }
    return minutes
}

// MARK: Reaching the app

/// The app that this command is in, also when it was called through a link.
func findApp() throws -> (url: URL, id: String) {
    let url = (Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let app = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app", let id = Bundle(url: app)?.bundleIdentifier else {
        throw Problem(text: "This command only works from inside the Time Blocks app.")
    }
    return (app, id)
}

func connect(to address: sockaddr_un) throws -> Int32? {
    let socket = CommandSocket.make()
    guard socket >= 0 else { throw Problem(text: "Time Blocks can’t be reached: \(String(cString: strerror(errno))).") }
    if CommandSocket.use(address, { connect(socket, $0, $1) }) == 0 { return socket }
    let reason = errno
    close(socket)
    // A sandbox around the agent says no. Opening the app wouldn't help.
    if reason == EPERM || reason == EACCES {
        throw Problem(text: "This program isn’t allowed to reach Time Blocks. If it runs in a sandbox, run timeblocks outside of it.")
    }
    return nil
}

func connectOpeningApp() throws -> Int32 {
    let app = try findApp()
    guard let address = CommandSocket.address(of: CommandSocket.url(bundleID: app.id)) else {
        throw Problem(text: "The path to your home folder is too long for this command.")
    }
    if let socket = try connect(to: address) { return socket }

    func isRunning() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty }
    let end = Date(timeIntervalSinceNow: 15)
    var openedAt = Date.distantPast
    while Date() < end {
        // While it updates itself, it is gone for a few seconds, and macOS may refuse at first.
        if !isRunning(), openedAt.timeIntervalSinceNow < -3 {
            openedAt = Date()
            let open = Process()
            open.executableURL = URL(filePath: "/usr/bin/open")
            // In the background, so it takes nobody's focus.
            open.arguments = ["-g", app.url.path(percentEncoded: false)]
            open.standardOutput = FileHandle.nullDevice
            open.standardError = FileHandle.nullDevice
            try? open.run()
        }
        // What is running is only looked at again while this runs.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        if let socket = try connect(to: address) { return socket }
    }
    throw Problem(text: isRunning()
        ? "Time Blocks is open but doesn’t answer. Quit and reopen it, as it may be an older version."
        : "Time Blocks couldn’t be opened. Open it yourself and try again.")
}

func ask(_ request: CommandRequest) throws -> CommandAnswer {
    let socket = try connectOpeningApp()
    defer { close(socket) }
    CommandSocket.setTimeout(15, of: socket)
    guard CommandSocket.send(request, to: socket), let line = CommandSocket.receive(from: socket),
          let answer = try? JSONDecoder().decode(CommandAnswer.self, from: line) else {
        throw Problem(text: "Time Blocks didn’t answer. Look at `timeblocks list` before trying again, as it may have worked.")
    }
    return answer
}

// MARK: Showing the answer

func text(_ answer: CommandAnswer) -> String {
    if let message = answer.message { return message }
    let tasks = answer.tasks ?? []
    guard !tasks.isEmpty else { return "No open tasks." }
    return [("Today", CommandAnswer.Entry.Day.today), ("Tomorrow", .tomorrow)].compactMap { heading, day in
        let rows = tasks.filter { $0.day == day }
        return rows.isEmpty ? nil : ([heading] + rows.map(line)).joined(separator: "\n")
    }.joined(separator: "\n\n")
}

func line(_ task: CommandAnswer.Entry) -> String {
    let planned = DurationText.string(minutes: task.plannedMinutes)
    let left = task.remainingSeconds
    // Minutes left are rounded up and those over down, as in the app.
    let time = task.status == .notStarted ? planned
        : left >= 0 ? "\(DurationText.string(minutes: (left + 59) / 60)) left of \(planned)"
        : "\(DurationText.string(minutes: -left / 60)) over \(planned)"
    return "  \(task.id.prefix(8))  \(task.title) (\(time)\(task.status == .notStarted ? "" : ", \(task.status.rawValue)"))"
}

/// A name could hold something that a terminal takes for an instruction.
func plain(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\n" || $0.properties.generalCategory != .control }))
}

do {
    guard let (request, isJSON) = try parse(Array(CommandLine.arguments.dropFirst())) else {
        print(help)
        exit(0)
    }
    let answer = try ask(request)
    if let error = answer.error { throw Problem(text: error) }
    if isJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(answer), as: UTF8.self))
    } else {
        print(plain(text(answer)))
    }
} catch {
    let problem = error as? Problem ?? Problem(text: error.localizedDescription)
    FileHandle.standardError.write(Data((plain(problem.text) + "\n").utf8))
    exit(problem.code)
}
