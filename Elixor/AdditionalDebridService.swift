import Foundation
import Security

enum AdditionalDebridProvider: String, CaseIterable, Identifiable {
    // Only providers approved for the initial Elixor release are exposed.
    static var allCases: [AdditionalDebridProvider] { [.realDebrid, .allDebrid, .premiumize] }
    case realDebrid = "Real-Debrid"
    case allDebrid = "AllDebrid"
    case premiumize = "Premiumize"
    case debridLink = "Debrid-Link"
    case offcloud = "Offcloud"

    var id: String { rawValue }

    var keychainService: String {
        "com.elixor.profile.\(ProfileManager.shared.activeProfileID.uuidString).\(storageSlug)"
    }

    private var storageSlug: String {
        switch self {
        case .realDebrid: return "realdebrid"
        case .allDebrid: return "alldebrid"
        case .premiumize: return "premiumize"
        case .debridLink: return "debridlink"
        case .offcloud: return "offcloud"
        }
    }

    var subtitle: String {
        switch self {
        case .realDebrid: return "Torrent cache and unrestricted links"
        case .allDebrid: return "Cached magnets and hoster links"
        case .premiumize: return "Cloud transfers and cached downloads"
        case .debridLink: return "Cached torrents and direct downloads"
        case .offcloud: return "Cloud and instant downloads"
        }
    }

    var icon: String {
        switch self {
        case .realDebrid: return "link"
        case .allDebrid: return "arrow.triangle.2.circlepath"
        case .premiumize: return "cloud"
        case .debridLink: return "link.circle"
        case .offcloud: return "cloud.arrow.down.fill"
        }
    }

    /// Real-Debrid requires OAuth for a public mobile app. The other providers
    /// currently accept a user-owned API key as a bearer credential.
    var credentialLabel: String {
        switch self {
        case .realDebrid: return "OAuth access token"
        case .allDebrid: return "API key"
        case .premiumize, .debridLink, .offcloud: return "API key"
        }
    }

    var credentialHint: String {
        switch self {
        case .realDebrid: return "Connect with Real-Debrid OAuth"
        case .allDebrid: return "Paste your AllDebrid API key"
        case .premiumize: return "Paste your Premiumize API key"
        case .debridLink: return "Paste your Debrid-Link API key"
        case .offcloud: return "Paste your Offcloud API key"
        }
    }
}

enum AdditionalDebridError: LocalizedError {
    case missingCredential
    case invalidResponse
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .missingCredential: return "Add this provider's credentials first."
        case .invalidResponse: return "The provider returned an unexpected response."
        case .rejected(let message): return message
        }
    }
}

/// Profile-scoped credential storage and provider account verification.
/// Playback resolution is deliberately kept behind a separate adapter API so
/// a provider failure can never interrupt the existing TorBox path.
final class AdditionalDebridService {
    static let shared = AdditionalDebridService()
    private init() {}

    func hasCredential(for provider: AdditionalDebridProvider) -> Bool {
        credential(for: provider) != nil
    }

    func saveCredential(_ value: String, for provider: AdditionalDebridProvider) -> Bool {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: provider.keychainService,
            kSecAttrAccount as String: "credential"
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: Data(cleaned.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var insert = query
        attributes.forEach { insert[$0.key] = $0.value }
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    func deleteCredential(for provider: AdditionalDebridProvider) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: provider.keychainService
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func credential(for provider: AdditionalDebridProvider) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: provider.keychainService,
            kSecAttrAccount as String: "credential",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func testConnection(for provider: AdditionalDebridProvider) async throws -> Bool {
        guard let token = credential(for: provider) else {
            throw AdditionalDebridError.missingCredential
        }

        let urlString: String
        switch provider {
        case .realDebrid:
            urlString = "https://api.real-debrid.com/rest/1.0/user"
        case .allDebrid:
            urlString = "https://api.alldebrid.com/v4/user"
        case .premiumize:
            urlString = "https://www.premiumize.me/api/account/info"
        case .debridLink:
            urlString = "https://debrid-link.com/api/v2/account/infos"
        case .offcloud:
            // Offcloud authenticates with the key query parameter, not Bearer auth.
            var components = URLComponents(string: "https://offcloud.com/api/cache")!
            components.queryItems = [URLQueryItem(name: "key", value: token)]
            guard let offcloudURL = components.url else { throw AdditionalDebridError.invalidResponse }
            var offcloudRequest = URLRequest(url: offcloudURL, timeoutInterval: 15)
            offcloudRequest.httpMethod = "POST"
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "hashes[]", value: String(repeating: "0", count: 40))]
            offcloudRequest.httpBody = form.percentEncodedQuery?.data(using: .utf8)
            offcloudRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            do {
                let (data, response) = try await URLSession.shared.data(for: offcloudRequest)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw AdditionalDebridError.rejected("Offcloud rejected the API key or is unavailable.")
                }
                guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
                    throw AdditionalDebridError.invalidResponse
                }
                return true
            } catch let error as AdditionalDebridError { throw error }
            catch { throw AdditionalDebridError.rejected(error.localizedDescription) }
        }

        guard let url = URL(string: urlString) else {
            throw AdditionalDebridError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AdditionalDebridError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw AdditionalDebridError.rejected("\(provider.rawValue) returned HTTP \(http.statusCode). Check the credential and account status.")
            }

            if provider == .debridLink {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["success"] as? Bool == true || json["value"] != nil else {
                    throw AdditionalDebridError.rejected("Debrid-Link did not accept the API key.")
                }
            } else if provider == .allDebrid || provider == .premiumize {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["status"] as? String == "success" else {
                    let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
                    throw AdditionalDebridError.rejected(message ?? "\(provider.rawValue) did not accept the credential.")
                }
            }
            return true
        } catch let error as AdditionalDebridError {
            throw error
        } catch {
            throw AdditionalDebridError.rejected(error.localizedDescription)
        }
    }

    /// Checks a torrent info hash against provider cache APIs.
    /// Returns nil when the provider does not expose a reliable cache answer.
    func checkCached(hash: String, for provider: AdditionalDebridProvider) async throws -> Bool? {
        let normalized = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.count == 40, normalized.allSatisfy({ $0.isHexDigit }),
              let token = credential(for: provider) else {
            throw AdditionalDebridError.missingCredential
        }

        var request: URLRequest
        switch provider {
        case .realDebrid:
            guard let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/instantAvailability/\(normalized)") else {
                throw AdditionalDebridError.invalidResponse
            }
            request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .debridLink:
            guard let url = URL(string: "https://debrid-link.com/api/v2/seedbox/cached") else {
                throw AdditionalDebridError.invalidResponse
            }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "url", value: "magnet:?xt=urn:btih:\(normalized)")]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .offcloud:
            var components = URLComponents(string: "https://offcloud.com/api/cache")!
            components.queryItems = [URLQueryItem(name: "key", value: token)]
            guard let url = components.url else { throw AdditionalDebridError.invalidResponse }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "hashes[]", value: normalized)]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .allDebrid, .premiumize:
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw AdditionalDebridError.rejected("\(provider.rawValue) cache lookup failed.")
            }
            let json = try JSONSerialization.jsonObject(with: data)
            if provider == .realDebrid {
                guard let root = json as? [String: Any] else { throw AdditionalDebridError.invalidResponse }
                return (root[normalized] as? [String: Any])?.isEmpty == false
            }
            if provider == .debridLink {
                let root = json as? [String: Any]
                let value = root?["value"] as? [String: Any]
                return (value?["cached"] as? Bool) ?? (root?["cached"] as? Bool)
            }
            if let array = json as? [[String: Any]], let first = array.first {
                return (first["cached"] as? Bool) ?? (first["available"] as? Bool)
            }
            if let root = json as? [String: Any] {
                return (root["cached"] as? Bool) ?? (root["available"] as? Bool)
            }
            return nil
        } catch let error as AdditionalDebridError { throw error }
        catch { throw AdditionalDebridError.rejected(error.localizedDescription) }
    }

    /// Resolves a provider-supported direct/hoster URL to a temporary playable URL.
    /// Torrent hash ingestion and file selection remain provider-specific follow-up work.
    func resolveDirectLink(_ sourceURL: URL, for provider: AdditionalDebridProvider) async throws -> URL {
        guard let token = credential(for: provider) else { throw AdditionalDebridError.missingCredential }
        var request: URLRequest

        switch provider {
        case .realDebrid:
            request = URLRequest(url: URL(string: "https://api.real-debrid.com/rest/1.0/unrestrict/link")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "link", value: sourceURL.absoluteString)]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .debridLink:
            request = URLRequest(url: URL(string: "https://debrid-link.com/api/v2/downloader/add")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "url", value: sourceURL.absoluteString)]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .offcloud:
            var components = URLComponents(string: "https://offcloud.com/api/instant")!
            components.queryItems = [URLQueryItem(name: "key", value: token)]
            guard let url = components.url else { throw AdditionalDebridError.invalidResponse }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "url", value: sourceURL.absoluteString)]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .allDebrid, .premiumize:
            throw AdditionalDebridError.rejected("This resolver is not implemented for this provider yet.")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AdditionalDebridError.invalidResponse
            }
            let value = root["data"] as? [String: Any] ?? root["value"] as? [String: Any] ?? root
            let candidates = ["download", "link", "url", "direct_link"]
            guard let raw = candidates.compactMap({ value[$0] as? String }).first,
                  let resolved = URL(string: raw), ["https", "http"].contains(resolved.scheme?.lowercased() ?? "") else {
                let message = root["error"] as? String ?? root["message"] as? String
                throw AdditionalDebridError.rejected(message ?? "\(provider.rawValue) did not return a playable URL.")
            }
            return resolved
        } catch let error as AdditionalDebridError { throw error }
        catch { throw AdditionalDebridError.rejected(error.localizedDescription) }
    }



    // MARK: - Torrent-to-MPV Resolution

    /// Resolves a scraper info-hash through each configured debrid account.
    /// A provider failure is isolated; callers can continue to the next provider.
    func resolveTorrent(hash: String, fileIndex: Int? = nil) async -> [(AdditionalDebridProvider, URL)] {
        let normalized = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.count == 40, normalized.allSatisfy({ $0.isHexDigit }) else { return [] }
        var results: [(AdditionalDebridProvider, URL)] = []
        for provider in AdditionalDebridProvider.allCases where hasCredential(for: provider) {
            do {
                if let url = try await resolveTorrent(normalized, fileIndex: fileIndex, provider: provider) {
                    results.append((provider, url))
                    ElixorDiagnostics.shared.log("DEBRID_TORRENT_RESOLVED provider=\(provider.rawValue)")
                }
            } catch {
                ElixorDiagnostics.shared.log("DEBRID_TORRENT_FAILED provider=\(provider.rawValue) error=\(error.localizedDescription)")
            }
        }
        return results
    }

    private func resolveTorrent(_ hash: String, fileIndex: Int?, provider: AdditionalDebridProvider) async throws -> URL? {
        guard let token = credential(for: provider) else { throw AdditionalDebridError.missingCredential }
        switch provider {
        case .premiumize:
            var request = URLRequest(url: URL(string: "https://www.premiumize.me/api/transfer/directdl")!, timeoutInterval: 35)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "apikey", value: token), URLQueryItem(name: "src", value: "magnet:?xt=urn:btih:\(hash)")]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
            let json = try await jsonResponse(for: request)
            guard let content = json["content"] as? [[String: Any]] else { return nil }
            let videos = content.compactMap { item -> (String, URL)? in
                guard let path = item["path"] as? String, let raw = item["link"] as? String,
                      let url = URL(string: raw), Self.isVideo(path) else { return nil }
                return (path, url)
            }
            return videos.first?.1

        case .allDebrid:
            let magnetID = try await allDebridUpload(hash, token: token)
            var ready = false
            for _ in 0..<12 {
                let status = try await allDebridPost("https://api.alldebrid.com/v4.1/magnet/status", token: token,
                                                     fields: [URLQueryItem(name: "id", value: String(magnetID))])
                let data = status["data"] as? [String: Any] ?? status
                let magnets = data["magnets"] as? [[String: Any]] ?? []
                if let item = magnets.first, (item["statusCode"] as? Int) == 4 { ready = true; break }
                if let item = magnets.first, let code = item["statusCode"] as? Int, code >= 5 {
                    throw AdditionalDebridError.rejected("AllDebrid could not prepare this torrent (status \(code)).")
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard ready else { return nil }
            let filesJSON = try await allDebridPost("https://api.alldebrid.com/v4/magnet/files", token: token,
                                                    fields: [URLQueryItem(name: "id", value: String(magnetID))])
            let root = filesJSON["data"] as? [String: Any] ?? filesJSON
            let magnets = root["magnets"] as? [[String: Any]] ?? []
            guard let first = magnets.first else { return nil }
            var links: [(String, String)] = []
            func walk(_ nodes: [[String: Any]]) {
                for node in nodes {
                    let name = node["n"] as? String ?? ""
                    if let link = node["l"] as? String { links.append((name, link)) }
                    if let children = node["e"] as? [[String: Any]] { walk(children) }
                }
            }
            if let files = first["files"] as? [[String: Any]] { walk(files) }
            guard let selected = links.first(where: { Self.isVideo($0.0) }),
                  let unlocked = try await allDebridPost("https://api.alldebrid.com/v4/link/unlock", token: token,
                                                         fields: [URLQueryItem(name: "link", value: selected.1)])["data"] as? [String: Any],
                  let raw = unlocked["link"] as? String else { return nil }
            return URL(string: raw)

        case .realDebrid:
            let magnet = "magnet:?xt=urn:btih:\(hash)"
            let added = try await rdPost("https://api.real-debrid.com/rest/1.0/torrents/addMagnet", token: token,
                                         fields: [URLQueryItem(name: "magnet", value: magnet)])
            guard let torrentID = added["id"] as? String else { return nil }
            let infoURL = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/info/\(torrentID)")!
            var info: [String: Any] = [:]
            for _ in 0..<12 {
                info = try await rdGet(infoURL, token: token)
                let status = info["status"] as? String ?? ""
                if status == "downloaded" { break }
                if status == "error" || status == "magnet_error" { throw AdditionalDebridError.rejected("Real-Debrid could not prepare this torrent.") }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard let files = info["files"] as? [[String: Any]] else { return nil }
            let videoFiles = files.filter { Self.isVideo($0["path"] as? String ?? "") }
            guard !videoFiles.isEmpty else { return nil }
            let chosen = videoFiles.first(where: { ($0["selected"] as? Int) == 1 }) ?? videoFiles.first!
            guard let fileID = chosen["id"] as? Int else { return nil }
            _ = try await rdPost("https://api.real-debrid.com/rest/1.0/torrents/selectFiles/\(torrentID)", token: token,
                                 fields: [URLQueryItem(name: "files", value: String(fileID))])
            // Selection can trigger the final file preparation; re-read info before extracting the link.
            info = try await rdGet(infoURL, token: token)
            guard let links = info["links"] as? [String], let link = links.first else { return nil }
            let unlocked = try await rdPost("https://api.real-debrid.com/rest/1.0/unrestrict/link", token: token,
                                            fields: [URLQueryItem(name: "link", value: link)])
            guard let raw = unlocked["download"] as? String else { return nil }
            return URL(string: raw)

        case .debridLink, .offcloud:
            // These providers currently have no verified, complete torrent-to-file
            // workflow in this adapter. Never report a cache check as playable.
            return nil
        }
    }

    private static func isVideo(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "mpeg", "mpg"].contains(ext)
    }

    private func formRequest(_ url: String, token: String, fields: [URLQueryItem], bearer: Bool = true) throws -> URLRequest {
        guard let endpoint = URL(string: url) else { throw AdditionalDebridError.invalidResponse }
        var request = URLRequest(url: endpoint, timeoutInterval: 35)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if bearer { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        var form = URLComponents()
        form.queryItems = fields
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    private func jsonResponse(for request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["status"] as? String == "success" || json["status"] as? String == "ok") else {
            throw AdditionalDebridError.invalidResponse
        }
        return json
    }

    private func rdGet(_ url: URL, token: String) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AdditionalDebridError.invalidResponse }
        return json
    }

    private func rdPost(_ url: String, token: String, fields: [URLQueryItem]) async throws -> [String: Any] {
        let request = try formRequest(url, token: token, fields: fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { throw AdditionalDebridError.invalidResponse }
        if data.isEmpty { return [:] }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func allDebridPost(_ url: String, token: String, fields: [URLQueryItem]) async throws -> [String: Any] {
        let request = try formRequest(url, token: token, fields: fields)
        return try await jsonResponse(for: request)
    }

    private func allDebridUpload(_ hash: String, token: String) async throws -> Int {
        let response = try await allDebridPost("https://api.alldebrid.com/v4/magnet/upload", token: token,
                                               fields: [URLQueryItem(name: "magnets[]", value: "magnet:?xt=urn:btih:\(hash)")])
        let data = response["data"] as? [String: Any] ?? response
        guard let magnets = data["magnets"] as? [[String: Any]], let id = magnets.first?["id"] as? Int else {
            throw AdditionalDebridError.invalidResponse
        }
        return id
    }

}
