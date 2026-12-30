import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(Updater.self) private var updater
    @State private var status = SMAppService.mainApp.status
    @State private var errorMessage: String?
    @AppStorage(Sensitivity.key) private var sensitivity = Sensitivity.medium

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

            if #available(macOS 27.0, *), ScreenReader.isAvailable {
                Picker("Switch sensitivity", selection: $sensitivity) {
                    ForEach(Sensitivity.allCases, id: \.self) { Text($0.title) }
                }
                CollectToggle()
            }

            LabeledContent("Version \(Updater.version)") {
                Button(updateTitle) { Task { await updater.update(isManual: true) } }
                    .disabled(updater.status == .checking || updater.status == .updating)
            }
        }
        .formStyle(.grouped)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { status = SMAppService.mainApp.status }
        // It can also be changed in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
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

@available(macOS 27.0, *)
private struct CollectToggle: View {
    @AppStorage(TrainingData.key) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("Collect training data locally")
            Text("Saves a screenshot every minute during tasks, for a month")
        }
    }
}
