import Foundation
import Supabase

/// An error with a message that makes sense to a player.
nonisolated struct AppError: LocalizedError, Equatable {
    let message: String
    /// Another try could work, for example because the network dropped.
    var isTemporary = false

    var errorDescription: String? { message }

    init(message: String, isTemporary: Bool = false) {
        self.message = message
        self.isTemporary = isTemporary
    }

    init(_ error: any Error) {
        switch error {
        case let error as AppError:
            self = error
        case let error as PostgrestError:
            self.init(message: Self.message(for: error))
        case is URLError:
            self.init(message: "You seem to be offline. Check your connection and try again.", isTemporary: true)
        default:
            self.init(message: "Something went wrong. Please try again.", isTemporary: true)
        }
    }

    /// Codes raised by Database/schema.sql, plus two standard Postgres codes.
    private static func message(for error: PostgrestError) -> String {
        switch error.message {
        case "account_required": return "Sign in to play with friends."
        case "not_signed_in": return "Please sign in again."
        case "match_not_found": return "That duel no longer exists."
        case "match_closed": return "That duel has ended."
        case "already_played": return "You've already played this one."
        case "not_friends": return "You can only challenge friends."
        case "too_many_open_matches": return "Finish your open duels with this friend first."
        case "too_many_requests": return "You have too many open friend requests."
        case "player_unavailable": return "That player isn't available."
        case "request_not_found": return "That request is no longer open."
        default: break
        }
        switch error.code {
        case "23505": return "That username is taken."
        case "23514": return "That name isn't allowed."
        default: return "Something went wrong. Please try again."
        }
    }
}

extension Error {
    /// True when a task was stopped on purpose, which is not worth telling anyone.
    nonisolated var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
