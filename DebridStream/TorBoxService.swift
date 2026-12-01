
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

    // MARK: - TorBox Connection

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

    // MARK: - Torrent Library

    func getTorrents() async throws -> [TorBoxTorrent] {
        guard let apiKey = getAPIKey() else {
            throw TorBoxError.missingAPIKey
        }

        var components = URLComponents(
            string: "https://api.torbox.app/v1/api/torrents/mylist"
        )!

        components.queryItems = [
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "files", value: "true")
        ]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"

        request.setValue(
            "Bearer \(apiKey)",
            forHTTPHeaderField: "Authorization"
        )

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TorBoxError.invalidResponse
        }

        guard httpResponse.statusCode == 200 else {
            throw TorBoxError.requestFailed(
                "TorBox returned HTTP \(httpResponse.statusCode)"
            )
        }

        let decoded = try JSONDecoder().decode(
            TorBoxTorrentResponse.self,
            from: data
        )

        guard decoded.success else {
            throw TorBoxError.requestFailed(
                decoded.error ?? decoded.detail ?? "TorBox request failed"
            )
        }

        return decoded.data ?? []
    }

    // MARK: - Streaming

    func makeStreamingURL(
        torrentID: Int,
        fileID: Int
    ) throws -> URL {
        guard let apiKey = getAPIKey() else {
            throw TorBoxError.missingAPIKey
        }

        var components = URLComponents(
            string: "https://api.torbox.app/v1/api/torrents/requestdl"
        )!

        components.queryItems = [
            URLQueryItem(name: "token", value: apiKey),
            URLQueryItem(name: "torrent_id", value: String(torrentID)),
            URLQueryItem(name: "file_id", value: String(fileID)),
            URLQueryItem(name: "redirect", value: "true")
        ]

        guard let url = components.url else {
            throw TorBoxError.invalidResponse
        }

        return url
    }
}

enum TorBoxError: LocalizedError {
    case missingAPIKey
    case invalidResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Please enter your TorBox API key in Settings."
        case .invalidResponse:
            return "TorBox returned an invalid response."
        case .requestFailed(let message):
            return message
        }
    }
}
