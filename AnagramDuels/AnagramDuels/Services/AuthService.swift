import AuthenticationServices
import CryptoKit
import Foundation
import Supabase

/// Sign in with Apple, guest sessions, and the saved session.
final class AuthService {
    private let client: SupabaseClient
    /// Ties Apple's reply to the request we made, so a stolen token can't be reused.
    private var nonce = ""

    init(client: SupabaseClient) {
        self.client = client
    }

    enum SavedSession {
        case none, guest, member
    }

    /// Who used this device last. Known even without a network.
    var savedSession: SavedSession {
        guard let session = client.auth.currentSession else { return .none }
        return session.user.isAnonymous ? .guest : .member
    }

    /// Gives a guest a player on the server, so the server can time and score their rounds.
    func startGuestSession() async throws {
        do {
            try await client.auth.signInAnonymously()
        } catch let error as AuthError where error.errorCode == .anonymousProviderDisabled {
            throw AppError(message: "Guests can't play the Daily Challenge right now. Please sign in.")
        }
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Self.hex($0) }
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.hex(SHA256.hash(data: Data(nonce.utf8)))
    }

    /// Guests are deleted on the server after a long break. Forget such a session, so the
    /// next daily round can start a new one.
    func discardExpiredGuestSession() async {
        let gone: Set<ErrorCode> = [.refreshTokenNotFound, .sessionNotFound, .userNotFound]
        do {
            _ = try await client.auth.session
        } catch let error as AuthError where gone.contains(error.errorCode) {
            await signOut()
        } catch {
            // Probably offline. Keep the session.
        }
    }

    /// Returns the player's name, which Apple only shares the first time.
    /// A guest becomes a member and keeps their streak and today's result.
    func signIn(with authorization: ASAuthorization) async throws -> String? {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken else {
            throw AppError(message: "Apple didn't confirm the sign-in. Please try again.", isTemporary: true)
        }
        let credentials = OpenIDConnectCredentials(
            provider: .apple, idToken: String(decoding: tokenData, as: UTF8.self), nonce: nonce
        )
        if savedSession == .guest {
            do {
                try await client.auth.linkIdentityWithIdToken(credentials: credentials)
                return credential.fullName?.givenName
            } catch is AuthError {
                // Most likely this Apple account already has a player. Use that one instead.
            }
        }
        try await client.auth.signInWithIdToken(credentials: credentials)
        return credential.fullName?.givenName
    }

    func signOut() async {
        // The local session is gone even if telling the server fails.
        try? await client.auth.signOut(scope: .local)
    }

    /// Calls back when the server ends the session, for example after the account was deleted.
    func observeSignOut(_ onSignOut: @escaping () -> Void) async {
        for await (event, _) in client.auth.authStateChanges where event == .signedOut {
            onSignOut()
        }
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
