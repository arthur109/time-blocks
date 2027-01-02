import Foundation

// Where the `timeblocks` command and skill end up, in a home folder made for this.

setlinebuf(stdout)
var failures = 0
func check(_ isTrue: Bool, _ what: String) {
    if !isTrue { failures += 1 }
    print(isTrue ? "ok  " : "FAIL", what)
}

let files = FileManager.default
// Without the link that /var is, as a home folder has none on the way.
let root = URL(filePath: String(cString: realpath(files.temporaryDirectory.path, nil)!)).appending(path: "installer-\(UUID().uuidString)")
let suite = "installer-test-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!

/// A new home with these folders, and nothing remembered.
@MainActor func home(_ name: String, _ folders: [String]) -> URL {
    defaults.removePersistentDomain(forName: suite)
    let home = root.appending(path: name)
    for folder in folders + ["Applications"] { try! files.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true) }
    return home
}
@MainActor func installer(_ home: URL, app: String = "Time Blocks", skill: String = "one") -> CommandInstaller {
    let command = home.appending(path: "Applications/\(app).app/\(CommandInstaller.helper)")
    try! files.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
    files.createFile(atPath: command.path, contents: Data(), attributes: [.posixPermissions: 0o755])
    return CommandInstaller(home: home, shared: [home.appending(path: "brew")], command: command, skill: Data(skill.utf8), defaults: defaults)
}
func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func target(_ url: URL) -> String? { try? files.destinationOfSymbolicLink(atPath: url.path) }
func write(_ text: String, _ url: URL) {
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: url)
}

let skillPath = "skills/timeblocks/SKILL.md", link = ".local/bin/timeblocks"

var h = home("empty", [])
var i = installer(h)
i.install()
check(target(h.appending(path: link)) == i.command.path, "a new Mac gets the command")
check(try! files.contentsOfDirectory(atPath: h.path).sorted() == [".local", "Applications"], "no folders for agents that aren't there")

h = home("all", [".openclaw", ".claude/skills/other", ".codex", "brew"])
i = installer(h)
i.install()
check(target(h.appending(path: "brew/timeblocks")) == i.command.path, "also where terminals look")
for folder in [".openclaw", ".claude", ".agents"] { check(text(h.appending(path: "\(folder)/\(skillPath)")) == "one", "skill in \(folder)") }
installer(h, app: "Moved", skill: "two").install()
check(target(h.appending(path: link))!.contains("Moved.app"), "the command follows the app")
for folder in [".openclaw", ".claude", ".agents"] { check(text(h.appending(path: "\(folder)/\(skillPath)")) == "two", "new skill in \(folder)") }
check(try! files.contentsOfDirectory(atPath: h.appending(path: ".local/bin").path) == ["timeblocks"], "nothing left lying around")

write("mine", h.appending(path: ".claude/\(skillPath)"))
try! files.removeItem(at: h.appending(path: ".openclaw/skills/timeblocks"))
try! files.removeItem(at: h.appending(path: "brew/timeblocks"))
installer(h, skill: "three").install()
check(text(h.appending(path: ".claude/\(skillPath)")) == "mine", "a changed skill stays")
check(text(h.appending(path: ".openclaw/\(skillPath)")) == nil, "a removed skill stays away")
check(target(h.appending(path: "brew/timeblocks")) == nil, "a removed command stays away")
check(text(h.appending(path: ".agents/\(skillPath)")) == "three", "the others go on")

h = home("foreign skill", [".claude"])
write("theirs", h.appending(path: ".claude/\(skillPath)"))
installer(h).install()
check(text(h.appending(path: ".claude/\(skillPath)")) == "theirs", "someone else's skill stays")

h = home("foreign command", [".claude"])
write("theirs", h.appending(path: link))
installer(h).install()
check(text(h.appending(path: link)) == "theirs", "someone else's command stays")
check(text(h.appending(path: ".claude/\(skillPath)")) == nil, "no skill for someone else's command")

h = home("foreign link", [".claude", "brew"])
try! files.createSymbolicLink(atPath: h.appending(path: "brew/timeblocks").path, withDestinationPath: "/somewhere/timeblocks")
installer(h).install()
check(target(h.appending(path: "brew/timeblocks")) == "/somewhere/timeblocks", "someone else's link stays, even a dead one")
check(text(h.appending(path: ".claude/\(skillPath)")) == nil, "no skill then either")

h = home("forgotten", [".claude"])
installer(h).install()
defaults.removePersistentDomain(forName: suite)
installer(h).install()
installer(h, skill: "two").install()
check(text(h.appending(path: ".claude/\(skillPath)")) == "two", "the same skill is recognized without remembering it")

h = home("protected", ["Documents/dotfiles/claude", "Documents/dotfiles/local", "elsewhere/agents"])
try! files.createSymbolicLink(atPath: h.appending(path: ".claude").path, withDestinationPath: "Documents/dotfiles/claude")
try! files.createSymbolicLink(at: h.appending(path: ".agents"), withDestinationURL: h.appending(path: "elsewhere/agents"))
installer(h).install()
check(try! files.contentsOfDirectory(atPath: h.appending(path: "Documents/dotfiles/claude").path).isEmpty, "nothing in Documents, through a link")
check(text(h.appending(path: "elsewhere/agents/\(skillPath)")) == "one", "other links are followed")
h = home("protected command", ["Documents/local", ".claude"])
try! files.createSymbolicLink(at: h.appending(path: ".local"), withDestinationURL: h.appending(path: "Documents/local"))
installer(h).install()
check(try! files.contentsOfDirectory(atPath: h.appending(path: "Documents/local").path).isEmpty, "nor the command")

h = home("linked skill", [".claude/skills", "repo"])
write("one", h.appending(path: "repo/SKILL.md"))
try! files.createSymbolicLink(at: h.appending(path: ".claude/skills/timeblocks"), withDestinationURL: h.appending(path: "repo"))
installer(h).install()
installer(h, skill: "two").install()
check(text(h.appending(path: "repo/SKILL.md")) == "one", "a skill that is a link stays")

defaults.removePersistentDomain(forName: suite)
try? files.removeItem(at: root)
print(failures == 0 ? "All passed." : "\(failures) failed.")
exit(failures == 0 ? 0 : 1)
