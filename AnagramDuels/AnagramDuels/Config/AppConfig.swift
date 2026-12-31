import Foundation

/// Settings that only affect this app. Anything that affects scoring, timing or
/// fairness lives in game_rules.json, because the server has to agree with it.
enum AppConfig {

    /// How often a running game checks the clock.
    static let clockInterval: Duration = .milliseconds(100)
    /// How long "+300" or "Not a word" stays on screen.
    static let feedbackDuration: Duration = .milliseconds(1200)
    /// The timer turns red for the last few seconds.
    static let urgentSeconds = 10

    /// How often the words found so far are saved during a duel or daily round. If the
    /// app or the network dies, the last save is the result.
    static let checkpointInterval: Duration = .seconds(15)
    /// Waits between attempts to save a finished round. Together they stay well
    /// inside the server's submit_grace_seconds.
    static let saveRetryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8)]

    /// Pause after the last keystroke before searching for players.
    static let searchDelay: Duration = .milliseconds(300)
    /// Missed words listed after a round, longest first.
    static let missedWordsShown = 12

    /// These match the checks on the `profiles` table.
    static let usernameLength = 3...20
    static let displayNameMaxLength = 40

    static let apnsEnvironment: String = {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }()

    enum StorageKey {
        static let isGuest = "is_guest"
        static let profile = "profile"
        static let gameRules = "game_rules"
        static let deviceToken = "device_token"
    }
}
