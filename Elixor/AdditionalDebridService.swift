import Foundation
import Security

enum AdditionalDebridProvider: String, CaseIterable, Identifiable {
    case realDebrid = "Real-Debrid"
    case allDebrid = "AllDebrid"
    case premiumize = "Premiumize"

    var id: String { rawValue }

    var keychainService: String {
        "com.elixor.profile.\(ProfileManager.shared.activeProfileID.uuidString).\(storageSlug)"
    }

    private var storageSlug: String {
        switch self {
        case .realDebrid: return "realdebrid"
        case .allDebrid: return "alldebrid"
        case .premiumize: return "premiumize"
        }
    }

    var subtitle: String {
        switch self {
        case .realDebrid: return "Torrent cache and unrestricted links"
        case .allDebrid: return "Cached magnets and hoster links"
        case .premiumize: return "Cloud transfers and cached downloads"
        }
    }

    var icon: String {
        switch self {
        case .realDebrid: return "link"
        case .allDebrid: return "arrow.triangle.2.circlepath"
        case .premiumize: return "cloud"
        }
    }

    /// Real-Debrid requires OAuth for a public mobile app. The other providers
    /// currently accept a user-owned API key as a bearer credential.
    var credentialLabel: String {
        switch self {
        case .realDebrid: return "OAuth access token"
        case .allDebrid: return "API key"
        case .premiumize: return "API key"
        }
    }

    var credentialHint: String {
        switch self {
        case .realDebrid: return "Connect with Real-Debrid OAuth"
        case .allDebrid: return "Paste your AllDebrid API key"
        case .premiumize: return "Paste your Premiumize API key"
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

            if provider != .realDebrid {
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
}
