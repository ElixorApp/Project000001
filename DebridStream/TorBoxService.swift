
import Foundation
import Security

final class TorBoxService {
    static let shared = TorBoxService()

    private let service = "com.debridstream.torbox"

    private init() {}

    // MARK: - Secure API Key Storage

    func saveAPIKey(_ key: String) -> Bool {
        let data = Data(key.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecValueData as String: data
        ]

        SecItemDelete(query as CFDictionary)

        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func getAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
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

    func deleteAPIKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: - TorBox API

    func testConnection() async throws -> Bool {
        guard let apiKey = getAPIKey() else {
            throw TorBoxError.missingAPIKey
        }

        var request = URLRequest(
            url: URL(string: "https://api.torbox.app/v1/api/user/me")!
        )

        request.setValue(
            "Bearer \(apiKey)",
            forHTTPHeaderField: "Authorization"
        )

        let (_, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TorBoxError.invalidResponse
        }

        return httpResponse.statusCode == 200
    }
}

enum TorBoxError: Error {
    case missingAPIKey
    case invalidResponse
}
