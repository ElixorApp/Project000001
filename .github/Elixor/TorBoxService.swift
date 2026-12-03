
import Foundation
import Security

final class TorBoxService {
    static let shared = TorBoxService()

    // Legacy Keychain namespace retained for existing installs; migrate before ever changing this value.
    private let service = "com.debridstream.torbox"
    private let baseURL = "https://api.torbox.app/v1/api"

    private init() {}

    // MARK: - Secure API Key Storage

    func saveAPIKey(_ key: String) -> Bool {
        let cleanedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedKey.isEmpty else { return false }

        let data = Data(cleanedKey.utf8)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "api-key"
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }

        var insert = identity
        attributes.forEach { insert[$0.key] = $0.value }
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    var hasSavedAPIKey: Bool {
        getAPIKey() != nil
    }

    func getAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "api-key",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?

        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }

        // Backward compatibility: earlier Elixor builds stored this item
        // without an account attribute. Read it and write the new schema.
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var legacyResult: AnyObject?
        guard SecItemCopyMatching(legacyQuery as CFDictionary, &legacyResult) == errSecSuccess,
              let legacyData = legacyResult as? Data,
              let legacyKey = String(data: legacyData, encoding: .utf8),
              !legacyKey.isEmpty else {
            return nil
        }

        // Keep the legacy item intact; saveAPIKey creates/updates the
        // account-scoped item without risking deletion of the migrated key.
        _ = saveAPIKey(legacyKey)
        return legacyKey
    }

    func deleteAPIKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Shared Request Helpers

    private func authorizedRequest(
        url: URL,
        method: String = "GET"
    ) throws -> URLRequest {
        guard let apiKey = getAPIKey() else {
            throw TorBoxError.missingAPIKey
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(
            "Bearer \(apiKey)",
            forHTTPHeaderField: "Authorization"
        )

        return request
    }

    private func validateResponse(
        data: Data,
        response: URLResponse
    ) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TorBoxError.invalidResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let message = String(
                data: data,
                encoding: .utf8
            ) ?? "Unknown TorBox error"

            throw TorBoxError.requestFailed(
                "TorBox HTTP \(httpResponse.statusCode): \(message)"
            )
        }

        if let json = try? JSONSerialization.jsonObject(with: data)
            as? [String: Any] {
            if let success = json["success"] as? Bool,
               !success {
                throw TorBoxError.requestFailed(
                    json["error"] as? String ??
                    json["detail"] as? String ??
                    "TorBox request failed."
                )
            }
        }
    }

    // MARK: - Connection

    func testConnection() async throws -> Bool {
        let url = URL(string: "\(baseURL)/user/me")!
        let request = try authorizedRequest(url: url)

        let (_, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TorBoxError.invalidResponse
        }

        return httpResponse.statusCode == 200
    }

    // MARK: - Cached Torrent Search

    func checkCachedHashes(
        _ hashes: [String]
    ) async throws -> Set<String> {
        let uniqueHashes = Array(
            Set(hashes.map { $0.lowercased() })
        )

        guard !uniqueHashes.isEmpty else {
            return []
        }

        var components = URLComponents(
            string: "\(baseURL)/torrents/checkcached"
        )!

        var queryItems = uniqueHashes.map {
            URLQueryItem(name: "hash", value: $0)
        }

        queryItems.append(
            URLQueryItem(name: "format", value: "object")
        )

        components.queryItems = queryItems

        guard let url = components.url else {
            throw TorBoxError.invalidResponse
        }

        var request = try authorizedRequest(url: url)
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(
            for: request
        )

        try validateResponse(data: data, response: response)

        guard let json = try JSONSerialization.jsonObject(with: data)
            as? [String: Any],
              let dataObject = json["data"] as? [String: Any] else {
            throw TorBoxError.invalidResponse
        }

        var cachedHashes = Set<String>()

        for hash in uniqueHashes {
            if let value = dataObject[hash] {
                if !(value is NSNull) {
                    if let available = value as? Bool {
                        if available {
                            cachedHashes.insert(hash)
                        }
                    } else {
                        cachedHashes.insert(hash)
                    }
                }
            }
        }

        return cachedHashes
    }

    // MARK: - Add Cached Torrent Only

    func addTorrentIfCached(
        infoHash: String,
        name: String
    ) async throws {
        guard let apiKey = getAPIKey() else {
            throw TorBoxError.missingAPIKey
        }

        let hash = infoHash.lowercased()

        guard hash.count == 40,
              hash.allSatisfy({ $0.isHexDigit }) else {
            throw TorBoxError.invalidHash
        }

        let magnet = "magnet:?xt=urn:btih:\(hash)"

        let boundary = UUID().uuidString

        var request = URLRequest(
            url: URL(string: "\(baseURL)/torrents/createtorrent")!
        )

        request.httpMethod = "POST"
        request.timeoutInterval = 30

        request.setValue(
            "Bearer \(apiKey)",
            forHTTPHeaderField: "Authorization"
        )

        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )

        var body = Data()

        func appendField(_ field: String, value: String) {
            body.append(
                Data("--\(boundary)\r\n".utf8)
            )
            body.append(
                Data(
                    "Content-Disposition: form-data; name=\"\(field)\"\r\n\r\n".utf8
                )
            )
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("magnet", value: magnet)
        appendField("name", value: name)
        appendField("add_only_if_cached", value: "true")

        body.append(Data("--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(
            for: request
        )

        try validateResponse(data: data, response: response)
    }

    // MARK: - Torrent Library

    func getTorrents(
        bypassCache: Bool = false
    ) async throws -> [TorBoxTorrent] {
        guard getAPIKey() != nil else {
            throw TorBoxError.missingAPIKey
        }

        var allTorrents: [TorBoxTorrent] = []
        var offset = 0
        let limit = 1000

        while true {
            var components = URLComponents(
                string: "\(baseURL)/torrents/mylist"
            )!

            var queryItems = [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "files", value: "true")
            ]

            if bypassCache {
                queryItems.append(
                    URLQueryItem(name: "bypass_cache", value: "true")
                )
            }

            components.queryItems = queryItems

            let request = try authorizedRequest(
                url: components.url!
            )

            let (data, response) = try await URLSession.shared.data(
                for: request
            )

            try validateResponse(data: data, response: response)

            let decoded = try JSONDecoder().decode(
                TorBoxTorrentResponse.self,
                from: data
            )

            let page = decoded.data ?? []
            allTorrents.append(contentsOf: page)

            if page.count < limit {
                break
            }

            offset += limit
        }

        return allTorrents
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
            string: "\(baseURL)/torrents/requestdl"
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
    case invalidHash
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Please enter your TorBox API key in Settings."
        case .invalidResponse:
            return "TorBox returned an invalid response."
        case .invalidHash:
            return "The stream provider returned an invalid torrent hash."
        case .requestFailed(let message):
            return message
        }
    }
}
