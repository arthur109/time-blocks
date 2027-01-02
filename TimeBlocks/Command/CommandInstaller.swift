import CryptoKit
import Foundation

/// Puts the `timeblocks` command where terminals and agents find it, and the skill of the same
/// name where agents look for theirs. It needs no password. It never touches what isn't from
/// here or what the person changed, and what they removed stays away.
struct CommandInstaller {
    static let name = "timeblocks"
    /// Within the app. Not in MacOS, as the updater takes anything running from there for the app.
    static let helper = "Contents/Helpers/\(name)"

    let home: URL
    /// The first of these that is there and needs no password also gets the command. Terminals
    /// look there without any setup.
    var shared = ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(filePath: $0) }
    let command: URL
    let skill: Data
    let defaults: UserDefaults

    private static let key = "installedCommand"
    private let files = FileManager.default

    /// Also looks again every hour, for agents that were installed meanwhile.
    static func start() {
        // Not from a copy for testing, the disk image, or where macOS runs a download from.
        let app = Bundle.main.bundleURL.path(percentEncoded: false)
        guard Bundle.main.bundleIdentifier == "com.arthur109.timeblocks",
              !app.hasPrefix("/Volumes/"), !app.contains("/AppTranslocation/"),
              let url = Bundle.main.url(forResource: "SKILL", withExtension: "md"), let skill = try? Data(contentsOf: url)
        else { return }
        let installer = CommandInstaller(
            home: .homeDirectory, command: Bundle.main.bundleURL.appending(path: helper), skill: skill, defaults: .standard
        )
        Task {
            while true {
                installer.install()
                try? await Task.sleep(for: .seconds(3600), tolerance: .seconds(600))
            }
        }
    }

    func install() {
        guard files.isExecutableFile(atPath: command.path(percentEncoded: false)) else { return }
        // The skill names this one in full, for agents that don't find the command by its name.
        let own = home.appending(path: ".local/bin")
        let isOurs = link(in: own, makingFolder: true)
        let others = shared.first { files.isWritableFile(atPath: $0.path(percentEncoded: false)) }.map { link(in: $0, makingFolder: false) }
        // The skill would have agents run someone else's command.
        guard isOurs, others != false else { return }
        for (agent, folder) in [
            (".openclaw", ".openclaw/skills"), (".claude", ".claude/skills"),
            // Codex and other agents share this one.
            (".codex", ".agents/skills"), (".agents", ".agents/skills"),
        ] where isFolder(home.appending(path: agent)) {
            writeSkill(in: home.appending(path: folder))
        }
    }

    // MARK: The command

    /// A link into the app, so it is always as new as the app. Returns false if something else
    /// has the name there, or nothing could be put there.
    private func link(in folder: URL, makingFolder: Bool) -> Bool {
        let link = folder.appending(path: Self.name), path = link.path(percentEncoded: false)
        let wanted = command.path(percentEncoded: false)
        guard !isProtected(folder) else { return false }
        if exists(link) {
            guard let old = try? files.destinationOfSymbolicLink(atPath: path), old.hasSuffix("/" + Self.helper) else { return false }
            installed[path] = "link"
            guard old != wanted else { return true }
        } else {
            // Without the command in its own place there is nothing to tell agents about, but
            // elsewhere it is only missing.
            guard installed[path] == nil else { return !makingFolder }
            if makingFolder { try? files.createDirectory(at: folder, withIntermediateDirectories: true) }
        }
        // Renaming replaces the old one at once.
        let new = folder.appending(path: ".\(Self.name)-\(UUID().uuidString)").path(percentEncoded: false)
        guard symlink(wanted, new) == 0 else { return false }
        guard rename(new, path) == 0 else {
            unlink(new)
            return false
        }
        installed[path] = "link"
        return true
    }

    // MARK: The skill

    private func writeSkill(in skills: URL) {
        let folder = skills.appending(path: Self.name), file = folder.appending(path: "SKILL.md")
        let path = file.path(percentEncoded: false), new = Self.hash(skill)
        guard !isProtected(folder) else { return }
        if exists(folder) {
            guard isFolder(folder), !isLink(folder), !isLink(file), let old = try? Data(contentsOf: file) else { return }
            let hash = Self.hash(old)
            guard hash != new else { return installed[path] = new }
            guard hash == installed[path] else { return }
        } else {
            guard installed[path] == nil else { return }
        }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try skill.write(to: file, options: .atomic)
            installed[path] = new
        } catch {
            // Next time, then.
        }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Files

    /// What was put where, to recognize it again: a skill by what it said.
    private var installed: [String: String] {
        get { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }
        nonmutating set { if newValue != installed { defaults.set(newValue, forKey: Self.key) } }
    }

    /// Also for a link that leads nowhere.
    private func exists(_ url: URL) -> Bool {
        (try? files.attributesOfItem(atPath: url.path(percentEncoded: false))) != nil
    }

    private func isLink(_ url: URL) -> Bool {
        (try? files.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))) != nil
    }

    private func isFolder(_ url: URL) -> Bool {
        guard !isProtected(url) else { return false }
        var isFolder: ObjCBool = false
        return files.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Whether a link on the way leads to where macOS asks the person before an app may look,
    /// such as for settings kept in Documents. Found out without looking there.
    private func isProtected(_ url: URL) -> Bool {
        let places = ["Documents", "Desktop", "Downloads", "Library"].map { home.appending(path: $0).path(percentEncoded: false) } + ["/Volumes"]
        func isIn(_ path: String) -> Bool { places.contains { path == $0 || path.hasPrefix($0 + "/") } }
        func parts(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }
        var rest = parts(url.path(percentEncoded: false)), path = "", links = 0
        while !rest.isEmpty {
            let part = rest.removeFirst()
            if part == "." { continue }
            if part == ".." {
                path = path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
                continue
            }
            let next = path + "/" + part
            if isIn(next) { return true }
            guard let target = try? files.destinationOfSymbolicLink(atPath: next) else {
                path = next
                continue
            }
            links += 1
            guard links < 20 else { return true }
            rest = parts(target) + rest
            if target.hasPrefix("/") { path = "" }
        }
        return false
    }
}
