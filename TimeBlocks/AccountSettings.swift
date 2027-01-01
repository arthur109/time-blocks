import SwiftUI

/// Signing in and out, in Settings. Shows nothing while there is no server to sign in to.
struct AccountSettings: View {
    @Environment(Sync.self) private var sync
    @State private var isBusy = false
    @State private var hasFailed = false
    @State private var isDeleting = false
    /// Signing in from the panel asks there.
    @State private var hasAskedApple = false

    var body: some View {
        if sync.isAvailable {
            rows
                .disabled(isBusy)
                .alert("Add this Mac’s tasks to this account?", isPresented: .constant(hasAskedApple && sync.asksAboutTasks)) {
                    Button("Add") { attempt { try sync.finishSignIn(addingTasks: true) } }
                    Button("Don’t add") { attempt { try sync.finishSignIn(addingTasks: false) } }
                    Button("Cancel", role: .cancel) { attempt { await sync.cancelSignIn() } }
                } message: {
                    Text("They’re from another account.")
                }
                .alert("Delete account?", isPresented: $isDeleting) {
                    Button("Delete", role: .destructive) { attempt { try await sync.deleteAccount() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your tasks are erased from the server. This Mac keeps them for when you sign in again.")
                }
        }
    }

    @ViewBuilder private var rows: some View {
        if sync.isSignedIn {
            Button("Sign out") { attempt { await sync.signOut() } }
            Button("Delete account", role: .destructive) { isDeleting = true }
        } else {
            Button("Sign in with Apple", systemImage: "apple.logo") {
                hasAskedApple = true
                attempt { _ = try await sync.signInOnWeb() }
            }
        }
        if hasFailed {
            Text("That didn’t work. Try again.").foregroundStyle(.red)
        }
        if let server = sync.server {
            HStack(spacing: 16) {
                Link("Privacy policy", destination: server.appending(path: "privacy"))
                Link("Terms of use", destination: server.appending(path: "terms"))
            }
        }
    }

    private func attempt(_ action: @escaping () async throws -> Void) {
        isBusy = true
        hasFailed = false
        Task {
            defer { isBusy = false }
            do {
                try await action()
            } catch {
                hasFailed = true
            }
        }
    }
}
