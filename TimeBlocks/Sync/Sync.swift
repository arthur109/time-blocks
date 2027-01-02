import Foundation
import Network
import Observation

/// Keeps a store the same as on the person's other devices, once they have signed in.
/// Everything works without it, and it catches up after being offline.
@Observable
final class Sync {
    /// Where the server is. Nothing about syncing shows or happens until there is one.
    static let server = URL(string: "https://sync-production-4231c19d.up.railway.app")

    private struct Saved: Codable {
        struct Push: Codable {
            var id = UUID().uuidString.lowercased()
            var since: Int64
            var records: [SyncRecords.Record]
        }

        var account: String?
        /// The same again after deleting the account and making a new one.
        var person: String?
        /// What the server had at that revision, as far as this device knows.
        var revision: Int64 = 0
        var base = SyncRecords()
        /// Sent, or about to be, and not answered yet.
        var push: Push?
        /// Learned while that was waiting, which writes over the base once it is accepted.
        var learned: SyncRecords.Shown?
        /// The timer was put to rest here only, so the base no longer says what the server has.
        var needsAll: Bool?
    }

    private struct Arrival: Decodable { var token, account, person: String }

    /// Someone's tasks, put away while this device is signed in as someone else.
    private struct Stash: Codable {
        var saved: Saved
        var state: TaskStore.State
    }

    enum Problem: Error { case signedOut, server(Int) }

    private static let key = "sync"
    private static let mostRecords = 500

    /// Waits longer after every failure, unless there is a reason to try again right away.
    private final class Patience {
        private var pause: Duration = .seconds(2)
        private var sleep: Task<Void, Never>?

        func wait() async {
            let sleep = Task { [pause] in _ = try? await Task.sleep(for: pause) }
            pause = min(pause * 2, .seconds(60))
            self.sleep = sleep
            await withTaskCancellationHandler { await sleep.value } onCancel: { sleep.cancel() }
        }

        func end() {
            pause = .seconds(2)
            sleep?.cancel()
        }
    }

    private let store: TaskStore
    let server: URL?
    private let deviceType: String
    private let deviceID: String
    private let defaults: UserDefaults
    private let tokens: SyncToken
    private let session: URLSession
    /// Whether someone is using this Mac. Phones leave it out.
    private let isActive: (() -> Bool)?

    private var token: String?
    /// The keychain couldn't be read, on a device that was signed in before.
    private var isTokenUnknown = false
    private var arrival: Arrival?
    private var saved = Saved() { didSet { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key) } }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// Set when something may be new here or there, and the next round has to look.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var wantsFetch = false
    @ObservationIgnored private var wake: CheckedContinuation<Void, Never>?
    private let sending = Patience(), listeningAgain = Patience()
    private let connection = NWPathMonitor()
    @ObservationIgnored private var network: String?
    @ObservationIgnored private var hasNetwork = false
    /// How many records go into the next push.
    @ObservationIgnored private var atOnce = Sync.mostRecords
    /// What the server said no to, as it was then.
    @ObservationIgnored private var refused: [String: SyncRecords.Record] = [:]

    var isAvailable: Bool { server != nil }
    var isSignedIn: Bool { token != nil }
    /// Nobody is signed in, for certain. Nothing but signing in shows then.
    var needsSignIn: Bool { isAvailable && token == nil && !isTokenUnknown }
    /// As of the last time the server was reached.
    var hasPhone: Bool { isSignedIn && saved.base.devices.values.contains { $0.type == "iphone" } }
    /// The tasks here are from another account than the one that was just signed in to. Until
    /// `finishSignIn` or `cancelSignIn`, nothing happens with either.
    var asksAboutTasks: Bool { arrival != nil }

    init(
        store: TaskStore, deviceType: String, deviceID: String = TaskStore.deviceID, server: URL? = Sync.server, defaults: UserDefaults = .standard,
        tokens: SyncToken = .keychain, isActive: (() -> Bool)? = nil
    ) {
        self.store = store
        self.deviceType = deviceType
        self.deviceID = deviceID
        self.server = server
        self.defaults = defaults
        self.tokens = tokens
        self.isActive = isActive
        let configuration = URLSessionConfiguration.ephemeral
        // Longer than the server takes to say that nothing is new.
        configuration.timeoutIntervalForRequest = 70
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        if let data = defaults.data(forKey: Self.key), let old = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = old
        }
        // Without a server there is nothing to ask the keychain for.
        if server != nil {
            // A Mac's keychain can move along with the preferences.
            if DeviceID.isCopied { try? tokens.save(nil) }
            loadToken()
        }
        store.onChange = { [weak self] in self?.storeChanged() }
        if needsSignIn { rest() }
        if server != nil { followConnection() }
    }

    deinit { connection.cancel() }

    private func loadToken() {
        do {
            token = try tokens.load()
            isTokenUnknown = false
        } catch {
            isTokenUnknown = saved.account != nil
        }
    }

    /// Nothing counts on while nobody can see it. What was started on another device goes on there.
    private func rest() {
        store.ignoreOffer()
        guard store.running != nil else { return }
        guard store.isStartedElsewhere else { return store.pause() }
        let state = store.state
        store.replace(
            tasks: state.tasks, activeID: state.activeID, startedAt: nil,
            startedOn: state.startedOn, timerChangedAt: state.timerChangedAt
        )
        saved.base.timer = store.records(deviceType: deviceType, deviceID: deviceID).timer
        saved.needsAll = true
    }

    // MARK: Signing in and out

    /// With what Apple's own button gives. Look at `asksAboutTasks` after either of these.
    func signIn(identityToken: String, nonce: String, authorizationCode: String? = nil) async throws {
        var proof = ["identityToken": identityToken, "nonce": nonce]
        proof["authorizationCode"] = authorizationCode
        try await signIn(with: proof)
    }

    /// With what comes back from Apple's web page.
    func signIn(code: String, verifier: String) async throws {
        try await signIn(with: ["code": code, "verifier": verifier])
    }

    private func signIn(with proof: [String: String]) async throws {
        let arrival: Arrival = try await request("POST", "v1/session", body: proof, needsToken: false)
        if let known = saved.person, known != arrival.person, !store.state.tasks.isEmpty {
            self.arrival = arrival
        } else {
            try enter(arrival)
        }
    }

    /// Either adds the tasks that are here to the account, or puts them away until the person
    /// they are from signs in here again.
    func finishSignIn(addingTasks: Bool) throws {
        guard let arrival else { return }
        self.arrival = nil
        guard !addingTasks, let person = saved.person else { return try enter(arrival) }
        // Before anything is taken away, so a failure leaves everything as it was.
        try tokens.save(arrival.token)
        store.pause()
        defaults.set(try JSONEncoder().encode(Stash(saved: saved, state: store.state)), forKey: Self.stashKey(person))
        saved = Saved()
        store.replace(tasks: [], activeID: nil, startedAt: nil, startedOn: nil, timerChangedAt: nil)
        try enter(arrival)
    }

    /// Brings back what was put away when this person left, next to what is here now.
    private func unpack(for person: String) {
        let key = Self.stashKey(person)
        guard let data = defaults.data(forKey: key), let old = try? JSONDecoder().decode(Stash.self, from: data) else { return }
        let here = store.records(deviceType: deviceType, deviceID: deviceID)
        let there = SyncRecords(old.state, deviceID: deviceID, deviceType: deviceType)
        let known = Set(store.state.tasks.map(\.id)), state = store.state
        store.replace(
            tasks: state.tasks + old.state.tasks.filter { !known.contains($0.id) }, activeID: state.activeID,
            startedAt: state.startedAt, startedOn: state.startedOn, timerChangedAt: state.timerChangedAt
        )
        store.apply(SyncRecords.merged(base: SyncRecords(), mine: here, theirs: there))
        saved = old.saved
        defaults.removeObject(forKey: key)
    }

    func cancelSignIn() async {
        guard let arrival else { return }
        self.arrival = nil
        _ = try? await data("DELETE", "v1/session", token: arrival.token)
    }

    private static func stashKey(_ person: String) -> String { "\(key).\(person)" }

    private func enter(_ arrival: Arrival) throws {
        pause()
        try tokens.save(arrival.token)
        unpack(for: arrival.person)
        if saved.account != arrival.account { saved = Saved() }
        saved.account = arrival.account
        saved.person = arrival.person
        token = arrival.token
        resume()
    }

    /// The tasks stay, here and on the server.
    func signOut() async {
        // While the other devices can still be told.
        if !store.isStartedElsewhere { store.pause() }
        // What doesn't get through is sent after signing in again.
        await flush(within: .seconds(3))
        let left = token
        forgetSession()
        exchanging?.cancel()
        Task {
            for wait in [0, 5, 30, 120] {
                try? await Task.sleep(for: .seconds(wait))
                do {
                    _ = try await data("DELETE", "v1/session", token: left)
                    return
                } catch Problem.signedOut { return } catch {}
            }
        }
    }

    private func flush(within limit: Duration) async {
        let (finished, continuation) = AsyncStream.makeStream(of: Void.self)
        let sending = Task {
            await flush()
            continuation.finish()
        }
        let waiting = Task {
            try? await Task.sleep(for: limit)
            continuation.finish()
        }
        for await _ in finished {}
        sending.cancel()
        waiting.cancel()
    }

    /// Deletes everything on the server. The tasks on the devices stay.
    func deleteAccount() async throws {
        try await send("DELETE", "v1/account")
        forgetSession()
        let person = saved.person
        saved = Saved()
        saved.person = person
    }

    private func forgetSession() {
        pause()
        token = nil
        isTokenUnknown = false
        try? tokens.save(nil)
        rest()
    }

    // MARK: Keeping up

    /// Syncs now and from here on. Call it at launch, and when the app is opened or the device wakes.
    func resume() {
        guard server != nil else { return }
        // The keychain may have been locked before.
        if token == nil { loadToken() }
        guard isSignedIn else { return }
        wantsFetch = true
        isDue = true
        listening?.cancel()
        listening = Task { [weak self] in await self?.listen() }
        if work == nil {
            work = Task { [weak self] in
                await self?.keepUp()
            }
        }
        ring()
    }

    /// The same after the device slept, when nothing from before that will be answered anymore.
    ///
    /// Returns whether the server answered.
    func wake() async -> Bool {
        exchanging?.cancel()
        sending.end()
        listeningAgain.end()
        resume()
        return await flush()
    }

    /// Stops until `resume`, such as when a phone app goes to the background.
    func pause() {
        work?.cancel()
        listening?.cancel()
        work = nil
        listening = nil
        ring()
    }

    /// Sends what changed right away, for when there may be no time later. Fails silently, as
    /// it is caught up on next time.
    ///
    /// Returns whether the server answered.
    @discardableResult
    func flush() async -> Bool {
        guard isSignedIn else { return false }
        do {
            try await exchange()
            return true
        } catch {
            return false
        }
    }

    #if os(macOS)
    /// Holds up going to sleep or quitting until the pause is sent, or else a phone would go on
    /// counting. macOS waits for whoever it tells about either.
    func flushBeforeLeaving() {
        guard isSignedIn else { return }
        var isDone = false
        Task {
            await flush()
            isDone = true
        }
        let end = Date(timeIntervalSinceNow: 3)
        while !isDone, Date() < end { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
    }
    #endif

    func sendPushTokens(start: String? = nil, activity: String? = nil, sandbox: Bool) async throws {
        struct Body: Encodable {
            var device: String
            var startToken, activityToken: String?
            var sandbox: Bool
            /// This version can have Live Activities on a broadcast channel.
            var channels = true
        }
        try await send("PUT", "v1/session/push", body: Body(device: deviceID, startToken: start, activityToken: activity, sandbox: sandbox))
    }

    /// Emails it to the developer. Besides the text, only the versions of the app and macOS are sent.
    func sendFeedback(_ text: String, id: UUID) async throws {
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        try await send("POST", "v1/feedback", body: [
            "id": id.uuidString.lowercased(), "text": text, "app": app,
            "system": "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
        ])
    }

    /// Call it with what a Live Activity shows, before changing what someone pressed there.
    func learn(_ shown: SyncRecords.Shown) {
        guard !needsSignIn else { return }
        var mine = store.records(deviceType: deviceType, deviceID: deviceID), next = saved
        if SyncRecords.learn(shown, base: &next.base, mine: &mine) {
            if next.push != nil { next.learned = shown }
            saved = next
        }
        store.apply(mine)
    }

    private func storeChanged() {
        isDue = true
        ring()
        sending.end()
    }

    /// Requests from before the connection changed may never be answered.
    private func followConnection() {
        connection.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            let network = isOnline ? path.availableInterfaces.first?.name : nil
            Task { @MainActor in
                guard let self else { return }
                let isNew = network != nil && network != self.network
                // The first one is how it was all along.
                if isNew, self.hasNetwork { self.reconnect() }
                self.network = network
                self.hasNetwork = true
            }
        }
        connection.start(queue: .main)
    }

    private func reconnect() {
        // Not while it is paused.
        guard work != nil else { return }
        resume()
        listeningAgain.end()
        sending.end()
    }

    private func ring() {
        wake?.resume()
        wake = nil
    }

    private func keepUp() async {
        while !Task.isCancelled {
            if !isDue { await withCheckedContinuation { wake = $0 } }
            guard !Task.isCancelled else { return }
            // One press can change several things. They go together.
            try? await Task.sleep(for: .milliseconds(200))
            do {
                try await exchange()
                sending.end()
            } catch Problem.signedOut {
                // Only when this is the current round: signing out cancels it first.
                if !Task.isCancelled { forgetSession() }
                return
            } catch {
                guard !Task.isCancelled else { return }
                isDue = true
                await sending.wait()
            }
        }
    }

    /// Waits for the server to have something new, again and again.
    private func listen() async {
        struct Answer: Decodable { var revision: Int64 }
        while !Task.isCancelled {
            let isActive = isActive?()
            var query = [URLQueryItem(name: "since", value: String(saved.revision))]
            if isActive != nil { query.append(URLQueryItem(name: "device", value: deviceID)) }
            if isActive == true { query.append(URLQueryItem(name: "active", value: "true")) }
            let request = Task { [query] in
                try await self.data("GET", "v1/changes", query: query)
            }
            // Tells the server soon after someone comes or goes.
            let watch = Task { [weak self] in
                while isActive != nil, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10), tolerance: .seconds(3))
                    if self?.isActive?() != isActive { return request.cancel() }
                }
            }
            defer { watch.cancel() }
            do {
                let data = try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
                watch.cancel()
                listeningAgain.end()
                if !data.isEmpty, try JSONDecoder().decode(Answer.self, from: data).revision != saved.revision {
                    wantsFetch = true
                    isDue = true
                    ring()
                    // The next request needs the new revision.
                    try? await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                watch.cancel()
                guard !Task.isCancelled else { return }
                if error is CancellationError || (error as? URLError)?.code == .cancelled { continue }
                if case Problem.signedOut = error {
                    // The next round finds out too, and signs out here.
                    wantsFetch = true
                    isDue = true
                    return ring()
                }
                await listeningAgain.wait()
            }
        }
    }

    // MARK: Exchanging

    private struct SyncRequest: Encodable {
        struct Push: Encodable {
            var id: String
            var records: [SyncRecords.Record]
        }
        var since: Int64
        var push: Push?
    }

    private struct SyncAnswer: Decodable {
        var revision: Int64
        var applied: Bool
        var restart: Bool?
        var records: [SyncRecords.Record]
    }

    /// Sends and gets until both sides are the same. One at a time.
    private func exchange() async throws {
        while let exchanging { _ = await exchanging.result }
        let task = Task {
            defer { exchanging = nil }
            try await exchangeAll()
        }
        exchanging = task
        try await task.value
    }

    @ObservationIgnored private var exchanging: Task<Void, Error>?

    private func exchangeAll() async throws {
        while true {
            if saved.push == nil {
                isDue = false
                if saved.needsAll == true {
                    saved.needsAll = nil
                    saved.revision = 0
                    wantsFetch = true
                }
                let changes = sendable().keepingAlerts(of: saved.base).changes(from: saved.base)
                if changes.isEmpty, !wantsFetch { return }
                if !changes.isEmpty {
                    saved.push = .init(since: saved.revision, records: Array(changes.prefix(atOnce)))
                }
            }
            wantsFetch = false
            let push = saved.push
            let sentWith = token
            let answer: SyncAnswer
            do {
                answer = try await request("POST", "v1/sync", body: SyncRequest(
                    since: push?.since ?? saved.revision, push: push.map { .init(id: $0.id, records: $0.records) }
                ))
            } catch {
                wantsFetch = true
                if case Problem.server(let status) = error, [400, 413].contains(status), let push, token == sentWith {
                    split(push)
                    continue
                }
                throw error
            }
            // Signed out meanwhile, or in as someone else.
            guard token == sentWith else { throw CancellationError() }
            var next = saved
            next.push = nil
            next.revision = answer.revision
            next.learned = nil
            if answer.applied, let push {
                next.base.apply(push.records)
                if let learned = saved.learned { next.base.learn(learned) }
                saved = next
                atOnce = min(atOnce * 2, Self.mostRecords)
                continue
            }
            if answer.restart == true { next.base = SyncRecords() }
            let base = next.base
            next.base.apply(answer.records)
            // Nothing can change in the store between these two.
            let mine = store.records(deviceType: deviceType, deviceID: deviceID).keepingAlerts(of: base)
            var merged = SyncRecords.merged(base: base, mine: mine, theirs: next.base)
            saved = next
            // The store doesn't keep the other devices.
            merged.devices = mine.devices
            if merged != mine { store.apply(merged) }
        }
    }

    /// The server would say no to this push forever. Smaller ones find out which record it is
    /// about, and that one waits until it changes, or for the next launch.
    private func split(_ push: Saved.Push) {
        saved.push = nil
        if push.records.count > 1 {
            atOnce = push.records.count / 2
        } else if let record = push.records.first {
            refused[record.id] = record
        }
    }

    /// What is here, without what the server refused. Nothing else may mention that either, as
    /// other devices would take it for deleted.
    private func sendable() -> SyncRecords {
        var records = store.records(deviceType: deviceType, deviceID: deviceID)
        for (id, record) in refused {
            let name = String(id.drop { $0 != ":" }.dropFirst())
            switch record.value {
            case .task(let task) where records.tasks[name] == task:
                records.tasks[name] = saved.base.tasks[name]
                if records.tasks[name] == nil {
                    records.order?.tasks.removeAll { $0 == name }
                    if records.timer?.task == name { records.timer = saved.base.timer }
                }
            case .order(let order) where records.order == order: records.order = saved.base.order
            case .timer(let timer) where records.timer == timer: records.timer = saved.base.timer
            default: refused[id] = nil
            }
        }
        return records
    }

    // MARK: Requests

    private func request<Answer: Decodable>(
        _ method: String, _ path: String, body: some Encodable, needsToken: Bool = true
    ) async throws -> Answer {
        try JSONDecoder().decode(Answer.self, from: await data(method, path, body: JSONEncoder().encode(body), needsToken: needsToken))
    }

    private func send(_ method: String, _ path: String) async throws {
        _ = try await data(method, path)
    }

    private func send(_ method: String, _ path: String, body: some Encodable) async throws {
        _ = try await data(method, path, body: JSONEncoder().encode(body))
    }

    private func data(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, needsToken: Bool = true,
        token: String? = nil
    ) async throws -> Data {
        guard let server else { throw URLError(.badURL) }
        var request = URLRequest(url: server.appending(path: path).appending(queryItems: query))
        request.httpMethod = method
        request.httpBody = body
        // Only waiting for changes takes long.
        if path != "v1/changes" { request.timeoutInterval = 20 }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if needsToken {
            guard let token = token ?? self.token else { throw Problem.signedOut }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, needsToken { throw Problem.signedOut }
        guard (200..<300).contains(status) else { throw Problem.server(status) }
        return data
    }
}
