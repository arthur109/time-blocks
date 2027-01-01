import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(Updater.self) private var updater
    @State private var status = SMAppService.mainApp.status
    @State private var errorMessage: String?
    @AppStorage(SwitchTiming.clearKey) private var minutesOffTask = SwitchTiming.clearDefault
    @AppStorage(SwitchTiming.unsureKey) private var minutesUnsure = SwitchTiming.unsureDefault
    @AppStorage(TrainingData.key) private var isCollecting = false
    @AppStorage(DevMode.key) private var isDevMode = false
    @State private var isScreenAllowed = ScreenAccess.isAllowed
    /// What recognizing tasks on screen still needs on this Mac.
    @State private var missing = Self.missing

    var body: some View {
        Form {
            Toggle("Start on login", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: setStartOnLogin
            ))
            if status == .requiresApproval {
                Button("Allow in System Settings") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }

            timing
            Toggle(isOn: $isCollecting) {
                Text("Collect training data locally")
                Text("Saves a screenshot every minute during tasks, for a month")
            }
            .onChange(of: isCollecting) { if isCollecting { ScreenAccess.ask() } }
            if !isScreenAllowed, isCollecting || missing == nil {
                Button("Allow screen recording") { ScreenAccess.allow() }
            }

            Toggle("Dev mode", isOn: $isDevMode)

            AccountSettings()

            LabeledContent("Version \(Updater.version)") {
                Button(updateTitle) { Task { await updater.update(isManual: true) } }
                    .disabled(updater.status == .checking || updater.status == .updating)
            }
        }
        .formStyle(.grouped)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refresh)
        // These can also be changed in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    @ViewBuilder private var timing: some View {
        Stepper(value: $minutesOffTask, in: SwitchTiming.range, format: .number) {
            Text("Minutes off task before asking")
            if let missing { Text(missing) }
        }
        .disabled(missing != nil)
        Stepper(value: $minutesUnsure, in: SwitchTiming.range, format: .number) {
            Text("Minutes if unsure")
        }
        .disabled(missing != nil)
    }

    private static var missing: String? {
        if #available(macOS 27.0, *) { ScreenReader.missing } else { "Needs macOS 27" }
    }

    private func refresh() {
        status = SMAppService.mainApp.status
        isScreenAllowed = ScreenAccess.isAllowed
        missing = Self.missing
    }

    private var updateTitle: String {
        switch updater.status {
        case .idle: "Update"
        case .checking: "Checking"
        case .upToDate: "Up to date"
        case .updating: "Updating"
        case .failed: "Try again"
        }
    }

    private func setStartOnLogin(_ on: Bool) {
        errorMessage = nil
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
