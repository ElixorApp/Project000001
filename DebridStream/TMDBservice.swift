
import Foundation
import Security

final class TMDBService {
    static let shared = TMDBService()

    private let keychainService = "com.elixor.tmdb"

    private init() {}

    // MARK: - Secure Token Storage

    func saveAccessToken(_ token: String) -> Bool {
        let cleanedToken = token.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !cleanedToken.isEmpty else {
            return false
        }

        let data = Data(cleanedToken.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecValueData as String: data
        ]

        SecItemDelete(query as CFDictionary)

        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func getAccessToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?

        guard SecItemCopyMatching(
            query as CFDictionary,
            &result
        ) == errSecSuccess,
        let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    func deleteAccessToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Connection Test

    func testConnection() async throws -> Bool {
        guard let token = getAccessToken() else {
            throw TMDBError.missingToken
        }

        var request = URLRequest(
            url: URL(
                string: "https://api.themoviedb.org/3/configuration"
            )!
        )

        request.setValue(
            "Bearer \(token)",
            forHTTPHeaderField: "Authorization"
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        let (_, response) = try await URLSession.shared.data(
            for: request
        )

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TMDBError.invalidResponse
        }

        guard httpResponse.statusCode == 200 else {
            throw TMDBError.requestFailed(
                "TMDB returned HTTP \(httpResponse.statusCode)"
            )
        }

        return true
    }
}

enum TMDBError: LocalizedError {
    case missingToken
    case invalidResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Please enter your TMDB Read Access Token."

        case .invalidResponse:
            return "TMDB returned an invalid response."

        case .requestFailed(let message):
            return message
        }
    }
}
