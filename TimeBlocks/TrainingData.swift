import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Saves what is on screen during tasks, to test recognizing them on real work. Only with the
/// setting on, only on this Mac, and only for a month.
@available(macOS 27.0, *)
final class TrainingData {
    static let key = "collectsTrainingData"

    private nonisolated struct Entry: Encodable {
        let date: Date
        let picture: String
        let app: String
        let title: String
        /// The running task, or the one that stopped last.
        let task: String
        /// Nil while it is running.
        let stoppedAt: Date?
        /// Everything on the list then, in its order.
        let tasks: [String]
        let secondsSinceInput: Int
    }

    private static let interval: TimeInterval = 60
    private static let afterTask: TimeInterval = 10 * 60
    private static let keptDays = 30
    /// Bytes that have to stay free on the disk.
    private static let spare: Int64 = 3_000_000_000
    /// These show passwords.
    private static let skipped: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.dashlane.Dashlane", "com.lastpass.LastPass",
    ]

    private static let folder = URL.applicationSupportDirectory.appending(path: "Time Blocks/training")

    private static let format = Date.ISO8601FormatStyle(timeZone: .current)

    private let store: TaskStore
    private var last: (task: TaskItem, stoppedAt: Date?)?

    init(store: TaskStore) {
        self.store = store
    }

    func start() {
        Task {
            while true {
                Self.deleteOld()
                await save()
                try? await Task.sleep(for: .seconds(Self.interval), tolerance: .seconds(3))
            }
        }
    }

    private func save() async {
        if let running = store.running {
            last = (running, nil)
        } else if let task = last?.task, last?.stoppedAt == nil {
            last = (task, Date())
        }
        guard UserDefaults.standard.bool(forKey: Self.key), let last,
              last.stoppedAt.map({ -$0.timeIntervalSinceNow < Self.afterTask }) ?? true,
              CGPreflightScreenCaptureAccess(), TaskStore.systemIsScreenInUse(), Self.hasRoom,
              let front = await ScreenReader.front(), let picture = front.picture,
              !Self.skipped.contains(front.bundle) else { return }
        let date = Date()
        let day = Self.folder.appending(path: date.formatted(Self.format.year().month().day()))
        let name = date.formatted(Self.format.time(includingFractionalSeconds: false).timeSeparator(.omitted)) + ".heic"
        let entry = Entry(
            date: date, picture: name, app: front.app, title: front.title, task: last.task.title,
            stoppedAt: last.stoppedAt, tasks: store.today.map(\.title), secondsSinceInput: Int(TaskStore.systemSecondsSinceInput())
        )
        await Self.write(picture, entry, to: day)
    }

    private static var hasRoom: Bool {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return (values?.volumeAvailableCapacityForImportantUsage ?? 0) > spare
    }

    @concurrent private static func write(_ picture: CGImage, _ entry: Entry, to day: URL) async {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        var folder = await folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let file = day.appending(path: entry.picture)
        guard let destination = CGImageDestinationCreateWithURL(
            file as CFURL, UTType.heic.identifier as CFString, 1, nil
        ) else { return }
        let quality = [kCGImageDestinationLossyCompressionQuality: 0.4] as CFDictionary
        CGImageDestinationAddImage(destination, picture, quality)
        guard CGImageDestinationFinalize(destination) else { return }

        let list = day.appending(path: "list.jsonl")
        if let handle = try? FileHandle(forWritingTo: list) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        } else {
            try? line.write(to: list)
        }
    }

    /// Also with the setting off, so nothing outlives the month.
    private static func deleteOld() {
        guard let limit = Calendar.current.date(byAdding: .day, value: -keptDays, to: Date()) else { return }
        let oldest = limit.formatted(Self.format.year().month().day())
        let days = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // Named by date, so they sort by it.
        for day in days where day.lastPathComponent.wholeMatch(of: /\d{4}-\d\d-\d\d/) != nil && day.lastPathComponent < oldest {
            try? FileManager.default.removeItem(at: day)
        }
    }
}
