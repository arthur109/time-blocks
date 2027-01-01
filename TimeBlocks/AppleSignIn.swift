import AuthenticationServices
import CryptoKit

extension Sync {
    /// Returns false if the person closed Apple's page.
    func signInOnWeb() async throws -> Bool {
        guard let server else { return false }
        do {
            let answer = try await AppleSignIn(server: server)()
            try await signIn(code: answer.code, verifier: answer.verifier)
            return true
        } catch AppleSignIn.Problem.cancelled {
            return false
        }
    }
}

/// Signs in on Apple's web page, as Apple has no sign-in button for apps from outside the App Store.
final class AppleSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum Problem: Error { case cancelled, failed }

    private let server: URL
    private var session: ASWebAuthenticationSession?

    init(server: URL) { self.server = server }

    /// The code for the server, and the secret that proves it was asked for here.
    func callAsFunction() async throws -> (code: String, verifier: String) {
        let verifier = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
        let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
        let start = server.appending(path: "v1/apple/start").appending(queryItems: [.init(name: "challenge", value: challenge)])

        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            // Called on some other thread, so this must not belong to the main one.
            let session = ASWebAuthenticationSession(url: start, callback: .customScheme("timeblocks")) { @Sendable url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    let isCancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    continuation.resume(throwing: isCancelled ? Problem.cancelled : Problem.failed)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { continuation.resume(throwing: Problem.failed) }
        }
        session = nil
        let answer = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let code = answer.first(where: { $0.name == "code" })?.value { return (code, verifier) }
        throw answer.contains { $0.value == "cancelled" } ? Problem.cancelled : Problem.failed
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MenuBarItem.window ?? NSApp.keyWindow ?? ASPresentationAnchor()
    }
}
