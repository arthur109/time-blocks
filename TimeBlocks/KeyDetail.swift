import Foundation

/// The detail that gives a task away, such as a project, client or file, taken from the title
/// of a window the person said was part of it.
nonisolated enum KeyDetail {
    /// What this window could be remembered by, the best kind only: a name, or else a file,
    /// or else a specialist app. Empty if all of it is too common to tell anything.
    static func candidates(app: String, title: String) -> [String] {
        let parts = parts(of: title).filter {
            $0.count >= 4 && $0.count <= 80 && $0.contains(where: \.isLetter)
                && !isCommon($0) && $0.lowercased() != app.lowercased()
        }
        let names = parts.filter { !isFile($0) }
        if !names.isEmpty { return unique(names) }
        if !parts.isEmpty { return unique(parts) }
        return app.count >= 4 && !isCommon(app) ? [app] : []
    }

    /// Only a whole part of the title counts, so "art" isn't found in "Start".
    static func isShown(_ detail: String, app: String, title: String) -> Bool {
        let detail = detail.lowercased()
        return app.lowercased() == detail || parts(of: title).contains { $0.lowercased() == detail }
    }

    private static func parts(of title: String) -> [String] {
        title.replacing(/\s+[—–|·•:-]\s+|:\s+/, with: "\u{1}")
            .split(separator: "\u{1}")
            // Slack's "general (Channel)", and counts such as "Inbox (12)".
            .map { $0.replacing(/\s*\((Channel|DM|\d[^)]*)\)/, with: "").trimmingCharacters(in: .whitespaces) }
    }

    private static func isFile(_ text: String) -> Bool {
        text.contains(/\.[A-Za-z][A-Za-z0-9]{0,8}$/)
    }

    private static func unique(_ texts: [String]) -> [String] {
        var seen = Set<String>()
        return texts.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func isCommon(_ text: String) -> Bool {
        let text = text.lowercased()
        return common.contains(text) || text.contains(/^(untitled|book|document|presentation|inbox|sheet)\W*\d*\W*$/)
    }

    /// Used for everything, so remembering one of these would hide that the person moved on.
    private static let common: Set<String> = [
        "google chrome", "chrome", "safari", "firefox", "arc", "brave browser", "microsoft edge", "finder", "code",
        "visual studio code", "cursor", "xcode", "terminal", "iterm2", "preview", "textedit", "word", "excel",
        "microsoft word", "microsoft excel", "microsoft powerpoint", "microsoft outlook", "pages", "numbers",
        "keynote", "notes", "reminders", "slack", "mail", "messages", "whatsapp", "telegram", "discord", "zoom",
        "zoom.us", "zoom workplace", "zoom meeting", "microsoft teams", "facetime", "calendar", "chatgpt", "claude",
        "codex", "gemini", "gmail", "google docs", "google sheets", "google slides", "google drive",
        "google calendar", "google meet", "google search", "google flights", "google maps", "linkedin", "youtube",
        "github", "reddit", "netflix", "wikipedia", "notion", "jira", "figma", "canva", "twitter", "facebook",
        "instagram", "tiktok", "amazon", "steam", "spotify", "music", "photos", "system settings", "untitled project",
        "untitled design", "new tab", "home", "settings", "downloads", "desktop", "documents", "start page", "overview",
    ]
}
