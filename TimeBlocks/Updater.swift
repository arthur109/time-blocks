import AppKit
import Observation
import Security

/// Keeps the app up to date from its GitHub releases, without asking.
@Observable
final class Updater {
    enum Status { case idle, checking, upToDate, updating, failed }

    private struct Failure: Error {}

    private(set) var status = Status.idle

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private static let releases = URL(string: "https://github.com/arthur109/time-blocks/releases")!
    private static let interval = Duration.seconds(15 * 60)

    @ObservationIgnored private let prepareForRestart: () -> Void
    /// Ready to restart, as soon as nobody is in the app or asks for it.
    @ObservationIgnored private var isWaiting = false

    init(prepareForRestart: @escaping () -> Void) {
        self.prepareForRestart = prepareForRestart
        Task {
            try? await Task.sleep(for: .seconds(10))
            while true {
                await update(isManual: false)
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func update(isManual: Bool) async {
        if isWaiting, isManual { return isWaiting = false }
        guard !isWaiting, status != .checking, status != .updating else { return }
        status = .checking
        do {
            let manifest = try JSONDecoder().decode(
                UpdateManifest.self, from: await download("latest/download/update.json")
            )
            guard manifest.isSigned() else { throw Failure() }
            guard manifest.isNewer(than: Self.version) else {
                status = .upToDate
                return
            }
            status = .updating
            let zip = try await download("download/v\(manifest.version)/Time-Blocks.zip")
            guard manifest.matches(zip) else { throw Failure() }
            let app = try await unpack(zip, version: manifest.version)
            if !isManual, isInUse {
                status = .idle
                isWaiting = true
                while isWaiting, isInUse { try await Task.sleep(for: .seconds(1)) }
                isWaiting = false
                status = .updating
            }
            _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: app)
            restart()
        } catch {
            // Being offline is no reason to show anything until someone asks.
            status = isManual ? .failed : .idle
        }
    }

    /// Someone is in the panel or Settings, so a restart would be in their way.
    private var isInUse: Bool {
        NSApp.isActive || MenuBarItem.isPanelOpen
    }

    private func download(_ path: String) async throws -> Data {
        let request = URLRequest(
            url: Self.releases.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure() }
        return data
    }

    /// Unpacks next to where the app will go, and checks that it is this app and intact.
    private func unpack(_ zip: Data, version: String) async throws -> URL {
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: Bundle.main.bundleURL, create: true
        )
        let archive = folder.appending(path: "update.zip")
        try zip.write(to: archive)
        let status = try await withCheckedThrowingContinuation { continuation in
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", archive.path, folder.path]
            unzip.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try unzip.run() } catch { continuation.resume(throwing: error) }
        }
        let app = folder.appending(path: "Time Blocks.app")
        guard status == 0, let bundle = Bundle(url: app),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.infoDictionary?["CFBundleShortVersionString"] as? String == version
        else { throw Failure() }

        var code: SecStaticCode?
        let checks = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, checks, nil) == errSecSuccess
        else { throw Failure() }
        return app
    }

    /// Opens the new version in the background once this one has quit. macOS needs a moment
    /// to notice that it has, and refuses to open the app until then.
    private func restart() {
        let relaunch = Process()
        relaunch.executableURL = URL(filePath: "/bin/sh")
        relaunch.arguments = [
            "-c",
            """
            while kill -0 "$0" 2>/dev/null; do sleep 0.1; done
            for attempt in 1 2 3 4 5 6 7 8 9 10; do
                sleep 1
                pgrep -qf "^$1/Contents/MacOS/" && exit
                open -g "$1"
            done
            """,
            "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundleURL.path,
        ]
        do {
            try relaunch.run()
        } catch {
            // The new version is in place and starts the next time the app is opened.
            status = .failed
            return
        }
        prepareForRestart()
        NSApp.terminate(nil)
    }
}
