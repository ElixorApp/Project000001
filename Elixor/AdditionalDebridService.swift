import Foundation
import Security

enum AdditionalDebridProvider: String, CaseIterable, Identifiable {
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
            guard let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/instantAvailability/\\(normalized)") else {
                throw AdditionalDebridError.invalidResponse
            }
            request = URLRequest(url: url)
            request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
        case .debridLink:
            guard let url = URL(string: "https://debrid-link.com/api/v2/seedbox/cached") else {
                throw AdditionalDebridError.invalidResponse
            }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "url", value: "magnet:?xt=urn:btih:\\(normalized)")]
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
                throw AdditionalDebridError.rejected("\\(provider.rawValue) cache lookup failed.")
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
            request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "link", value: sourceURL.absoluteString)]
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        case .debridLink:
            request = URLRequest(url: URL(string: "https://debrid-link.com/api/v2/downloader/add")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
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
                throw AdditionalDebridError.rejected(message ?? "\\(provider.rawValue) did not return a playable URL.")
            }
            return resolved
        } catch let error as AdditionalDebridError { throw error }
        catch { throw AdditionalDebridError.rejected(error.localizedDescription) }
    }


}
