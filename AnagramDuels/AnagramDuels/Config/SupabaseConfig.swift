import Foundation
import Supabase

/// Reads the connection details that Supabase.xcconfig puts into Info.plist.
enum SupabaseConfig {

    static func makeClient() -> SupabaseClient {
        guard let url = URL(string: "https://" + value(for: "SupabaseHost")) else {
            fatalError("SUPABASE_HOST in Supabase.xcconfig is not a valid host name.")
        }
        return SupabaseClient(
            supabaseURL: url,
            supabaseKey: value(for: "SupabasePublishableKey"),
            options: SupabaseClientOptions(
                db: .init(decoder: .server),
                // Use the saved session straight away, so the app opens without a network.
                auth: .init(emitLocalSessionAsInitialSession: true)
            )
        )
    }

    private static func value(for key: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
            fatalError("\(key) is missing. Check Config/Supabase.xcconfig.")
        }
        return value
    }
}

extension JSONDecoder {
    /// Matches how the database and the bundled JSON files write names and times.
    nonisolated static let server: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
