import FoundationModels
import ScreenCaptureKit

/// What the person is doing, as far as the window in front shows it.
nonisolated struct Look: Sendable {
    let app: String
    let title: String
    var activity: String?
    var subject: String?
    /// Videos, games, music or social feeds.
    var isEntertainment = false

    var window: String { "\(app)\n\(title)" }
}

/// Looks at the window in front and matches it to tasks. All of it happens on this Mac, with
/// Apple's own model. The picture only exists in memory and is gone after the look.
///
/// The model describes the window before it hears of any task. Asked directly whether the
/// window is work on a task, it says yes to almost anything.
@available(macOS 27.0, *)
nonisolated enum ScreenReader {
    static var isAvailable: Bool {
        let model = SystemLanguageModel.default
        return model.isAvailable && model.capabilities.contains(.vision)
    }

    // MARK: Looking

    /// Nil without a window to look at. Only call this with permission to record the screen,
    /// or macOS asks for it.
    static func look() async -> Look? {
        guard let front = await front() else { return nil }
        var look = Look(app: front.app, title: front.title)
        guard let picture = front.picture else { return look }
        if let seen = await describe(picture, app: look.app, title: look.title) {
            look.activity = seen.activity
            look.subject = seen.subject
            look.isEntertainment = seen.kind == .entertainment
        }
        return look
    }

    struct Front {
        let app: String
        let bundle: String
        let title: String
        let picture: CGImage?
    }

    /// The window in front, with the same permission needed as for a look.
    static func front() async -> Front? {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = frontWindow(of: app.processIdentifier, in: content.windows) else { return nil }
        return Front(
            app: app.localizedName ?? "", bundle: app.bundleIdentifier ?? "",
            title: String((window.title ?? "").prefix(200)), picture: await picture(of: window)
        )
    }

    private static func frontWindow(of pid: pid_t, in windows: [SCWindow]) -> SCWindow? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        // From front to back. Small ones are tooltips, palettes and the like.
        let front = (list as? [[CFString: Any]] ?? []).compactMap { $0[kCGWindowNumber] as? CGWindowID }
        let own = windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0
                && $0.frame.width >= 300 && $0.frame.height >= 200
        }
        return front.lazy.compactMap { id in own.first { $0.windowID == id } }.first ?? own.first
    }

    private static func picture(of window: SCWindow) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = CGSize(
            width: filter.contentRect.width * Double(filter.pointPixelScale),
            height: filter.contentRect.height * Double(filter.pointPixelScale)
        )
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 1536 / max(size.width, size.height))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width * scale)
        configuration.height = Int(size.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    @Generable enum Kind: String {
        case work = "work or study"
        case life = "life admin, such as travel, money or shopping"
        case entertainment = "entertainment, such as videos, music, games or social feeds"
        case social = "chatting with friends or family"
        case idle = "nothing in particular"
    }

    @Generable struct Seen {
        @Guide(description: "One plain sentence of at most 25 words: what the person is making, reading, watching or doing, and what it is about")
        var activity: String
        @Guide(description: "The project, file, person, place or topic, in at most 8 words")
        var subject: String
        @Guide(description: "What sort of activity it is")
        var kind: Kind
    }

    static func describe(_ picture: CGImage, app: String, title: String) async -> Seen? {
        let session = session("""
            You see the window a person is using on their Mac. Say plainly what they are doing right now and what \
            it is about. Use the words you can read in the window. Do not guess at things you cannot see.
            """)
        return try? await session.respond(generating: Seen.self, options: options(tokens: 160)) {
            "App: \(app)\nWindow title: \(title)"
            Attachment(picture)
            "What is the person doing?"
        }.content
    }

    // MARK: Matching

    /// How many times out of three each of these was chosen, with the names in another order
    /// every time. Nil if that didn't work out. The names have to differ from each other.
    static func votes(for names: [String], in look: Look) async -> [Int]? {
        let none = "none of these"
        guard !names.isEmpty else { return nil }
        let session = """
            You match what a person is doing on their Mac to their to-do list. Task names are short and informal, so match on meaning.
            A task fits when its topic, project or file is the one on screen, or when it names the kind of work being done, such as "Email" for reading mail or "Edit video" for a video editor.
            Sharing a single word, or both being computer work, is not enough. When nothing fits, choose "none of these". That is common.
            """
        var now = "App: \(look.app)\nWindow title: \(look.title)\n"
        if let activity = look.activity { now += "Doing: \(activity)\n" }
        if let subject = look.subject { now += "About: \(subject)\n" }
        let turned = names.indices.map { names[($0 + 2) % names.count] }
        var votes = names.map { _ in 0 }
        for order in [names, names.reversed(), turned] {
            let list = "To-do list:\n" + (order + [none]).map { "- \($0)" }.joined(separator: "\n")
            guard let choice = await choose(
                from: order + [none], as: "The task being worked on", instructions: session, prompt: now + "\n" + list
            ) else { return nil }
            if let index = names.firstIndex(of: choice) { votes[index] += 1 }
        }
        return votes
    }

    /// The one of these details that will tell the task apart next time.
    static func keyDetail(of details: [String], task: String, in look: Look) async -> String? {
        if details.count < 2 { return details.first }
        let choice = await choose(
            from: details, as: "The detail to remember",
            instructions: """
                A person has a task with a short private name. This window was part of that task, but nothing on it matched the name. Choose the one detail to remember, so the task is recognized next time it is on screen.
                Best is the name of the project, client, document or folder, because it stays the same when they open another file. Next best is a specialist app used for this one kind of work.
                Never choose a menu, a button, a date, one of many files in a project, or an app used for everything.
                """,
            prompt: "Task: \(task)\nApp: \(look.app)\nWindow title: \(look.title)\nDoing: \(look.activity ?? "")\nDetails:\n"
                + details.map { "- \($0)" }.joined(separator: "\n")
        )
        return choice ?? details.first
    }

    private static func choose(
        from choices: [String], as description: String, instructions: String, prompt: String
    ) async -> String? {
        let choice = DynamicGenerationSchema(name: "Choice", anyOf: choices)
        let answer = DynamicGenerationSchema(
            name: "Answer", properties: [.init(name: "choice", description: description, schema: choice)]
        )
        guard let schema = try? GenerationSchema(root: answer, dependencies: []) else { return nil }
        let response = try? await session(instructions).respond(to: prompt, schema: schema, options: options(tokens: 80))
        return try? response?.content.value(String.self, forProperty: "choice")
    }

    private static func session(_ instructions: String) -> LanguageModelSession {
        // It only sorts what is already on screen, which may well be about something unpleasant.
        LanguageModelSession(
            model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions
        )
    }

    /// Without a limit, an answer sometimes never ends.
    private static func options(tokens: Int) -> GenerationOptions {
        GenerationOptions(temperature: 0, maximumResponseTokens: tokens)
    }
}
