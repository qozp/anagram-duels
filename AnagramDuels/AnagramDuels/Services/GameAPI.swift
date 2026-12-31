import Foundation
import Supabase

/// Every call the app makes to the database. Matches section 6 of Database/schema.sql.
final class GameAPI {
    private let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    // MARK: - Rules

    func fetchRules() async throws -> GameRules {
        struct Row: Decodable, Sendable { let rules: GameRules }
        let row: Row = try await client.from("game_config").select("rules").single().execute().value
        return row.rules
    }

    // MARK: - Profile

    func fetchProfile() async throws -> Profile {
        try await client.from("profiles")
            .select("id,username,display_name,theme_mode,notifications_enabled")
            .single().execute().value
    }

    func updateProfile(_ profile: Profile) async throws {
        let changes: [String: AnyJSON] = [
            "username": .string(profile.username),
            "display_name": profile.displayName.map(AnyJSON.string) ?? .null,
            "theme_mode": .string(profile.themeMode.rawValue),
            "notifications_enabled": .bool(profile.notificationsEnabled),
        ]
        try await client.from("profiles").update(changes).eq("id", value: profile.id).execute()
    }

    func fetchStats() async throws -> PlayerStats {
        try await call("my_stats")
    }

    func deleteAccount() async throws {
        try await run("delete_account")
    }

    // MARK: - Rounds

    func startMatchRound(matchID: UUID) async throws -> ServerRound {
        try await call("start_match_round", ["p_match_id": id(matchID)])
    }

    func startDailyRound() async throws -> ServerRound {
        try await call("start_daily_round")
    }

    /// Safe to call more than once. The server ignores changes to a finished round.
    func saveRound(id roundID: UUID, words: [String], isFinished: Bool) async throws -> ServerRound {
        try await call("save_round", [
            "p_round_id": id(roundID),
            "p_words": list(words),
            "p_finished": .bool(isFinished),
        ])
    }

    // MARK: - Matches

    func listMatches() async throws -> [Match] {
        try await call("list_matches")
    }

    func matchDetail(id matchID: UUID) async throws -> Match {
        try await call("match_detail", ["p_match_id": id(matchID)])
    }

    /// Returns the new match's ID.
    func createMatch(opponentID: UUID) async throws -> UUID {
        try await call("create_match", ["p_opponent_id": id(opponentID)])
    }

    func closeMatch(id matchID: UUID) async throws {
        try await run("close_match", ["p_match_id": id(matchID)])
    }

    // MARK: - Daily

    func dailyStatus() async throws -> DailyStatus {
        try await call("daily_status")
    }

    /// Finished puzzles, newest first.
    func dailyHistory() async throws -> [DailyResult] {
        try await call("daily_history")
    }

    func dailyLeaderboard(friendsOnly: Bool) async throws -> [LeaderboardEntry] {
        try await call("daily_leaderboard", ["p_friends_only": .bool(friendsOnly)])
    }

    // MARK: - Friends

    func listFriends() async throws -> [Player] {
        try await call("list_friends")
    }

    func searchPlayers(query: String) async throws -> [Player] {
        try await call("search_players", ["p_query": .string(query)])
    }

    func sendFriendRequest(to playerID: UUID) async throws {
        try await run("send_friend_request", ["p_user_id": id(playerID)])
    }

    func acceptFriendRequest(from playerID: UUID) async throws {
        try await run("accept_friend_request", ["p_user_id": id(playerID)])
    }

    /// Also declines or withdraws a request, and lifts a block you made.
    func removeFriend(_ playerID: UUID) async throws {
        try await run("remove_friend", ["p_user_id": id(playerID)])
    }

    func blockPlayer(_ playerID: UUID) async throws {
        try await run("block_player", ["p_user_id": id(playerID)])
    }

    // MARK: - Push

    func registerDevice(token: String) async throws {
        try await run("register_device", [
            "p_token": .string(token),
            "p_environment": .string(AppConfig.apnsEnvironment),
        ])
    }

    func unregisterDevice(token: String) async throws {
        try await run("unregister_device", ["p_token": .string(token)])
    }

    // MARK: - Helpers

    private func call<Response: Decodable & Sendable>(
        _ function: String,
        _ parameters: [String: AnyJSON] = [:]
    ) async throws -> Response {
        try await client.rpc(function, params: parameters).execute().value
    }

    private func run(_ function: String, _ parameters: [String: AnyJSON] = [:]) async throws {
        try await client.rpc(function, params: parameters).execute()
    }

    private func id(_ id: UUID) -> AnyJSON {
        .string(id.uuidString)
    }

    private func list(_ words: [String]) -> AnyJSON {
        .array(words.map(AnyJSON.string))
    }
}
