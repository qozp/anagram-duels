import AuthenticationServices
import Foundation
import Observation

nonisolated enum AppTab: Hashable {
    case play, profile
}

/// Screens that open on top of the Play tab.
nonisolated enum PlayRoute: Hashable {
    case daily
    case dailyHistory
    case dailyResult(DailyResult)
    case duels
    case duel(UUID)
}

/// State the whole app shares: who is playing, the rules, and the game on screen.
@Observable
final class AppModel {

    enum Account {
        case loading
        case signedOut
        case guest
        case signedIn(Profile)
        /// Signed in before, but the profile couldn't be loaded.
        case unavailable(AppError)
    }

    private(set) var account: Account = .loading
    private(set) var rules: GameRules
    /// Nil for a moment at launch, while the word list loads.
    private(set) var content: GameContent?

    var selectedTab: AppTab = .play
    var playPath: [PlayRoute] = []
    /// The game covering the screen, if any.
    var activeGame: GameMode?
    /// Goes up when a game closes or a duel changes, so screens know to refresh.
    private(set) var gamesRevision = 0
    /// Duels waiting for this player. Shown on the tab.
    var duelsToPlay = 0

    let api: GameAPI
    let notifications: NotificationService
    private let auth: AuthService
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let client = SupabaseConfig.makeClient()
        let api = GameAPI(client: client)
        self.api = api
        auth = AuthService(client: client)
        notifications = NotificationService(api: api, defaults: defaults)
        rules = defaults.data(forKey: AppConfig.StorageKey.gameRules)
            .flatMap { try? JSONDecoder().decode(GameRules.self, from: $0) } ?? GameContent.bundledRules()
    }

    var profile: Profile? {
        if case .signedIn(let profile) = account { profile } else { nil }
    }

    var isSignedIn: Bool { profile != nil }

    /// True once the server knows this player. Guests get there with their first daily round.
    var hasServerPlayer: Bool { auth.savedSession != .none }

    // MARK: - Launch

    func start() async {
        async let loadedContent = GameContent.load()
        async let accountRestored: Void = restoreAccount()
        async let rulesRefreshed: Void = refreshRules()
        content = await loadedContent
        _ = await (accountRestored, rulesRefreshed)
    }

    func observeSignOut() async {
        await auth.observeSignOut { [weak self] in self?.didSignOut() }
    }

    private func refreshRules() async {
        // Offline is fine: the saved or bundled rules still work.
        guard let latest = try? await api.fetchRules() else { return }
        rules = latest
        defaults.set(try? JSONEncoder().encode(latest), forKey: AppConfig.StorageKey.gameRules)
    }

    private func restoreAccount() async {
        if auth.savedSession == .member {
            // Open with the last known profile, so practice works without a network.
            if let saved = savedProfile { account = .signedIn(saved) }
            await loadProfile()
        } else if auth.savedSession == .guest || defaults.bool(forKey: AppConfig.StorageKey.isGuest) {
            account = .guest
            if auth.savedSession == .guest { await auth.discardExpiredGuestSession() }
        } else {
            account = .signedOut
        }
    }

    // MARK: - Account

    func loadProfile() async {
        if !isSignedIn { account = .loading }
        do {
            setProfile(try await api.fetchProfile())
        } catch {
            if auth.savedSession != .member {
                account = .signedOut
            } else if !isSignedIn {
                account = .unavailable(AppError(error))
            }
            return
        }
        await notifications.refreshRegistration()
    }

    private var savedProfile: Profile? {
        defaults.data(forKey: AppConfig.StorageKey.profile)
            .flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }
    }

    private func setProfile(_ profile: Profile) {
        account = .signedIn(profile)
        defaults.set(try? JSONEncoder().encode(profile), forKey: AppConfig.StorageKey.profile)
    }

    func continueAsGuest() {
        defaults.set(true, forKey: AppConfig.StorageKey.isGuest)
        account = .guest
    }

    func prepareSignIn(_ request: ASAuthorizationAppleIDRequest) {
        auth.prepare(request)
    }

    func completeSignIn(_ result: Result<ASAuthorization, any Error>) async throws {
        let givenName: String?
        do {
            givenName = try await auth.signIn(with: result.get())
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        }
        defaults.removeObject(forKey: AppConfig.StorageKey.isGuest)
        await loadProfile()

        if let givenName, !givenName.isEmpty, var profile, profile.displayName == nil {
            profile.displayName = String(givenName.prefix(AppConfig.displayNameMaxLength))
            // A nicety. They can set it later in their profile.
            try? await updateProfile(profile)
        }
    }

    /// Shows the change straight away and takes it back if saving fails.
    func updateProfile(_ newProfile: Profile) async throws {
        guard let previous = profile else { return }
        setProfile(newProfile)
        do {
            try await api.updateProfile(newProfile)
        } catch {
            if isSignedIn { setProfile(previous) }
            throw error
        }
    }

    func signOut() async {
        await notifications.unregister()
        await auth.signOut()
        didSignOut()
    }

    func deleteAccount() async throws {
        try await api.deleteAccount()
        await auth.signOut()
        didSignOut()
    }

    /// The guest session stays on the device, so coming back continues the same streak.
    func leaveGuestMode() {
        defaults.removeObject(forKey: AppConfig.StorageKey.isGuest)
        account = .signedOut
    }

    private func didSignOut() {
        // Also called by the session observer, possibly after someone chose to be a guest.
        if case .guest = account { return }
        defaults.removeObject(forKey: AppConfig.StorageKey.profile)
        playPath = []
        duelsToPlay = 0
        selectedTab = .play
        account = .signedOut
    }

    /// Call before a guest's first server round. Nothing is created for guests who only practise.
    func ensureServerPlayer() async throws {
        if !hasServerPlayer { try await auth.startGuestSession() }
    }

    // MARK: - Games

    func gamesChanged() {
        gamesRevision += 1
    }

    /// A small hint on the Play tab. Not worth an error message.
    func refreshDuelsToPlay() async {
        guard isSignedIn, let matches = try? await api.listMatches() else { return }
        duelsToPlay = matches.count(where: \.isMyTurn)
    }

    func openDuel(_ matchID: UUID) {
        // Don't pull someone out of a running game.
        guard activeGame == nil else { return }
        selectedTab = .play
        playPath = [.duels, .duel(matchID)]
    }
}
