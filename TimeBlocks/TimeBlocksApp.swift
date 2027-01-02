import SwiftUI

@main
struct TimeBlocksApp: App {
    @State private var store: TaskStore
    @State private var updater: Updater
    @State private var sync: Sync
    @State private var request: PanelRequest
    @State private var devMode: DevMode
    @State private var onboarding: Onboarding
    @State private var phoneOffer: PhoneOffer
    private let hoverOpener = HoverOpener()
    private let dayPlan: DayPlan
    private let returnReminder: ReturnReminder
    /// A ScreenWatcher, which needs macOS 27.
    private let watcher: AnyObject?

    init() {
        let bubble = Bubble()
        let onboarding = Onboarding(bubble: bubble)
        let store = TaskStore()
        bubble.follow(store)
        // Before anything that looks at the tasks, as they rest while nobody is signed in.
        let sync = Sync(store: store, deviceType: "mac") {
            TaskStore.systemSecondsSinceInput() < TaskStore.idleLimit && TaskStore.systemIsScreenInUse()
        }
        if #available(macOS 27.0, *) {
            let screenWatcher = ScreenWatcher(
                store: store, ask: { bubble.ask($0, yes: $1, no: $2, onIgnore: $3) },
                askIfStillWorking: { bubble.askIfStillWorking(on: $0, in: store, isOver: $1, onEnd: $2) },
                // Nor while another popup is up, such as the one that time is up.
                isPresent: { !sync.needsSignIn && !bubble.isBusy && ScreenWatcher.systemIsPresent() },
                isAtMac: { !bubble.isBusy && ScreenWatcher.systemIsAtMac() }
            )
            screenWatcher.start()
            watcher = screenWatcher
        } else {
            watcher = nil
        }
        Task { if !sync.needsSignIn { ScreenAccess.continueAfterReopening(store) } }
        TrainingData(store: store).start()
        sync.resume()
        let workspace = NSWorkspace.shared.notificationCenter
        let freshness = Freshness(isNeeded: sync.isSignedIn)
        store.isUpToDate = { freshness.isFresh }
        freshness.renew { await sync.flush() }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                freshness.expire(isNeeded: sync.isSignedIn)
                freshness.renew { await sync.wake() }
            }
        }
        // After the store, which pauses at the same news.
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                sync.flushBeforeLeaving()
                freshness.expire(isNeeded: sync.isSignedIn)
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { sync.flushBeforeLeaving() }
        }
        let request = PanelRequest()
        dayPlan = DayPlan(store: store) {
            guard !sync.needsSignIn, !MenuBarItem.isPanelOpen, !bubble.isBusy else { return false }
            bubble.askForPlan(add: request.add)
            return true
        }
        dayPlan.start()
        store.onLeftElsewhere = { task in
            guard !sync.needsSignIn, TaskStore.systemIsScreenInUse(), TaskStore.systemSecondsSinceInput() < 2 * 60 else { return }
            bubble.offerToContinue(task, in: store, onPress: { store.startIfNothingRuns(task) })
        }
        returnReminder = ReturnReminder(store: store) { task in
            guard !sync.needsSignIn, !MenuBarItem.isPanelOpen, !bubble.isBusy else { return false }
            bubble.offerToContinue(task, in: store, onPress: { store.start(task) })
            return true
        } showRunning: {
            // The panel shows it anyway.
            guard !MenuBarItem.isPanelOpen else { return true }
            guard !bubble.isBusy else { return false }
            bubble.showRunning(in: store, edit: request.edit)
            return true
        }
        returnReminder.start()
        let phoneOffer = PhoneOffer(hasPhone: { sync.hasPhone })
        _phoneOffer = State(initialValue: phoneOffer)
        _devMode = State(initialValue: DevMode(store: store, bubble: bubble, request: request, phoneOffer: phoneOffer))
        _onboarding = State(initialValue: onboarding)
        _request = State(initialValue: request)
        _store = State(initialValue: store)
        _sync = State(initialValue: sync)
        _updater = State(initialValue: Updater { store.prepareForRestart() })
        // For the command that terminals and agents use.
        let commands = CommandRunner(store: store, needsSignIn: { sync.needsSignIn })
        CommandServer.start(at: CommandSocket.url(bundleID: Bundle.main.bundleIdentifier ?? "")) { await commands.run($0) }
        CommandInstaller.start()
    }

    var body: some Scene {
        MenuBarExtra {
            OnboardedPanel(store: store)
                .environment(request)
                .environment(devMode)
                .environment(onboarding)
                .environment(sync)
                .environment(phoneOffer)
        } label: {
            MenuBarLabel(store: store, onboarding: onboarding, sync: sync)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(updater).environment(sync)
        }
    }
}
