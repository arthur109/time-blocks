import SwiftUI

/// The three dots: everything that isn't about today's tasks. What surrounds it is redrawn
/// every second while a task runs. Comparing only what matters here keeps it out of that,
/// because a menu that is rebuilt while it is open closes its submenu.
struct MoreMenu: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.hasTasks == b.hasTasks }

    @Environment(TaskStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    @Environment(DevMode.self) private var devMode
    @Environment(Onboarding.self) private var onboarding
    @AppStorage(DevMode.key) private var isDevMode = false
    let hasTasks: Bool
    /// Nil while there is nothing but signing in.
    let showHistory: (() -> Void)?

    var body: some View {
        Menu {
            if let showHistory, !store.history.isEmpty {
                Button("History", systemImage: "clock.arrow.circlepath", action: showHistory)
            }
            Button("Settings", systemImage: "gearshape") {
                openSettings()
                // Menu bar apps are never frontmost by themselves.
                NSApp.activate()
            }
            if isDevMode {
                Menu("Dev mode", systemImage: "hammer") {
                    if onboarding.trial == nil {
                        Button("Start onboarding", action: onboarding.startTrial)
                    } else {
                        Button("Stop onboarding", action: onboarding.stopTrial)
                    }
                    if showHistory != nil {
                        ForEach(devMode.triggers) { trigger in
                            Button(trigger.name, action: trigger.run)
                                .disabled(trigger.needsTask && !hasTasks)
                        }
                    }
                }
            }
            Button("Quit") { NSApp.terminate(nil) }
        } label: {
            // There is no upright version of this symbol.
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .medium))
                .rotationEffect(.degrees(90))
                .frame(width: 3, height: 28)
                .frame(width: 28, alignment: .trailing)
                .contentShape(.rect)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }
}
