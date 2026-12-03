
import Foundation
import Security

final class TorBoxService {
    static let shared = TorBoxService()

    // Existing installs used this namespace. It is read only during the
    // one-time migration into the default profile and is never deleted.
    private let legacyService = "com.debridstream.torbox"
    private let baseURL = "https://api.torbox.app/v1/api"

    private init() {}

    // MARK: - Profile-scoped secure API key storage

    private func keychainService(for profileID: UUID) -> String {
        "com.elixor.profile.\(profileID.uuidString).torbox"
    }

    func saveAPIKey(_ key: String) -> Bool {
        saveAPIKey(key, for: ProfileManager.shared.activeProfileID)
    }

    @discardableResult
    private func saveAPIKey(_ key: String, for profileID: UUID) -> Bool {
        let cleanedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedKey.isEmpty else { return false }

        let data = Data(cleanedKey.utf8)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService(for: profileID),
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
        let profileID = ProfileManager.shared.activeProfileID
        if let key = readAPIKey(for: profileID) {
            return key
        }

        // Only the default profile may inherit the old install's key.
        // Secondary profiles must remain isolated from one another.
        let profiles = ProfileManager.shared
        guard profileID == profiles.defaultProfileID,
              let legacyKey = readLegacyAPIKey() else {
            return nil
        }

        _ = saveAPIKey(legacyKey, for: profileID)
        return legacyKey
    }

    private func readAPIKey(for profileID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService(for: profileID),
            kSecAttrAccount as String: "api-key",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func readLegacyAPIKey() -> String? {
        let accountQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: "api-key",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        if SecItemCopyMatching(accountQuery as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let key = String(data: data, encoding: .utf8),
           !key.isEmpty {
            return key
        }

        // Compatibility with the earliest service-only Keychain item.
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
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
        return legacyKey
    }

    /// Called once at launch. The original Keychain item is deliberately retained.
    func migrateLegacyAPIKeyToDefaultProfileIfNeeded() {
        let defaultID = ProfileManager.shared.defaultProfileID
        guard readAPIKey(for: defaultID) == nil,
              let legacyKey = readLegacyAPIKey() else {
            return
        }
        _ = saveAPIKey(legacyKey, for: defaultID)
    }

    func deleteAPIKey() {
        deleteAPIKey(for: ProfileManager.shared.activeProfileID)
    }

    /// Removes only the credential belonging to the deleted profile.
    func deleteAPIKey(for profileID: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService(for: profileID)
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
