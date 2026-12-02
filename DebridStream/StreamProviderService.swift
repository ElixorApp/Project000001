
import Foundation

// MARK: - Saved Add-on

struct StreamAddon: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var manifestURL: String
    var isEnabled: Bool

    init(name: String, manifestURL: String) {
        self.id = UUID()
        self.name = name
        self.manifestURL = manifestURL
        self.isEnabled = true
    }
}

// MARK: - Stremio Manifest

struct StremioManifest: Decodable {
    let id: String?
    let name: String?
    let version: String?
    let description: String?
    let resources: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case version
        case description
        case resources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        description = try container.decodeIfPresent(String.self, forKey: .description)

        if let simpleResources = try? container.decode(
            [String].self,
            forKey: .resources
        ) {
            resources = simpleResources
        } else if let detailedResources = try? container.decode(
            [StremioResource].self,
            forKey: .resources
        ) {
            resources = detailedResources.map { $0.name }
        } else {
            resources = []
        }
    }
}

private struct StremioResource: Decodable {
    let name: String
}

// MARK: - Stremio Stream Response

struct StremioStreamResponse: Decodable {
    let streams: [StremioStream]?
}

struct StremioStream: Decodable {
    let name: String?
    let title: String?
    let url: String?
    let externalURL: String?
    let infoHash: String?
    let fileIndex: Int?

    enum CodingKeys: String, CodingKey {
        case name
        case title
        case url
        case externalURL = "externalUrl"
        case infoHash
        case fileIndex = "fileIdx"
    }

    var displayName: String {
        title ?? name ?? "Unknown stream"
    }
}

// MARK: - Elixor Stream Candidate

struct ElixorStreamCandidate: Identifiable {
    let providerName: String
    let streamName: String
    let url: URL

    var id: String {
        providerName + "|" + url.absoluteString
    }

    var qualityRank: Int {
        let value = streamName.lowercased()

        if value.contains("1080") {
            return 4
        }

        if value.contains("720") {
            return 3
        }

        if value.contains("2160") || value.contains("4k") {
            return 2
        }

        if value.contains("480") {
            return 1
        }

        return 0
    }
}

// MARK: - Provider Errors

enum StreamProviderError: LocalizedError {
    case invalidURL
    case invalidManifest
    case missingStreamResource
    case networkError(String)
    case noStreamsFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Please enter a valid add-on manifest URL."

        case .invalidManifest:
            return "This URL did not return a valid Stremio manifest."

        case .missingStreamResource:
            return "This add-on does not provide streaming resources."

        case .networkError(let message):
            return message

        case .noStreamsFound:
            return "No playable streams were found."
        }
    }
}

// MARK: - Stream Provider Service

final class StreamProviderService {
    static let shared = StreamProviderService()

    private let storageKey = "com.elixor.streamAddons.v1"

    private init() {}

    // MARK: Saved Add-ons

    func getAddons() -> [StreamAddon] {
        guard let data = UserDefaults.standard.data(
            forKey: storageKey
        ) else {
            return []
        }

        return (try? JSONDecoder().decode(
            [StreamAddon].self,
            from: data
        )) ?? []
    }

    private func saveAddons(_ addons: [StreamAddon]) {
        guard let data = try? JSONEncoder().encode(addons) else {
            return
        }

        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func setEnabled(_ enabled: Bool, for addonID: UUID) {
        var addons = getAddons()

        guard let index = addons.firstIndex(
            where: { $0.id == addonID }
        ) else {
            return
        }

        addons[index].isEnabled = enabled
        saveAddons(addons)
    }

    func removeAddon(_ addonID: UUID) {
        var addons = getAddons()
        addons.removeAll { $0.id == addonID }
        saveAddons(addons)
    }

    // MARK: Add and Validate Add-on

    func addAddon(manifestURLString: String) async throws -> StreamAddon {
        guard let manifestURL = makeManifestURL(manifestURLString) else {
            throw StreamProviderError.invalidURL
        }

        var request = URLRequest(
            url: manifestURL,
            timeoutInterval: 10
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await URLSession.shared.data(
                for: request
            )
        } catch {
            throw StreamProviderError.networkError(
                error.localizedDescription
            )
        }

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw StreamProviderError.invalidManifest
        }

        let manifest: StremioManifest

        do {
            manifest = try JSONDecoder().decode(
                StremioManifest.self,
                from: data
            )
        } catch {
            throw StreamProviderError.invalidManifest
        }

        guard manifest.resources.contains("stream") else {
            throw StreamProviderError.missingStreamResource
        }

        let addon = StreamAddon(
            name: manifest.name ?? manifestURL.host ?? "Stream Add-on",
            manifestURL: manifestURL.absoluteString
        )

        var addons = getAddons()

        if let existingIndex = addons.firstIndex(
            where: { $0.manifestURL == addon.manifestURL }
        ) {
            addons[existingIndex].name = addon.name
            addons[existingIndex].isEnabled = true
        } else {
            addons.append(addon)
        }

        saveAddons(addons)

        return addon
    }

    // MARK: Manifest URL Handling

    private func makeManifestURL(_ value: String) -> URL? {
        let cleaned = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard var components = URLComponents(string: cleaned),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              components.host != nil else {
            return nil
        }

        if !components.path.lowercased().hasSuffix("/manifest.json") {
            if !components.path.hasSuffix("/") {
                components.path += "/"
            }

            components.path += "manifest.json"
        }

        return components.url
    }

    // MARK: Fetch Streams From All Enabled Add-ons

    func fetchStreams(
        contentType: String,
        contentID: String
    ) async -> [ElixorStreamCandidate] {

        let addons = getAddons().filter { $0.isEnabled }

        guard !addons.isEmpty else {
            return []
        }

        return await withTaskGroup(
            of: [ElixorStreamCandidate].self
        ) { group in

            for addon in addons {
                group.addTask {
                    await self.fetchStreams(
                        from: addon,
                        contentType: contentType,
                        contentID: contentID
                    )
                }
            }

            var results: [ElixorStreamCandidate] = []

            for await streams in group {
                results.append(contentsOf: streams)
            }

            return results.sorted {
                $0.qualityRank > $1.qualityRank
            }
        }
    }

    // MARK: Fetch From Individual Add-on

    private func fetchStreams(
        from addon: StreamAddon,
        contentType: String,
        contentID: String
    ) async -> [ElixorStreamCandidate] {

        guard let endpoint = makeStreamURL(
            manifestURL: addon.manifestURL,
            contentType: contentType,
            contentID: contentID
        ) else {
            return []
        }

        var request = URLRequest(
            url: endpoint,
            timeoutInterval: 8
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        do {
            let (data, response) = try await URLSession.shared.data(
                for: request
            )

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                return []
            }

            let decoded = try JSONDecoder().decode(
                StremioStreamResponse.self,
                from: data
            )

            return (decoded.streams ?? []).compactMap { stream in
                guard let rawURL = stream.url,
                      let url = URL(string: rawURL),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "https" || scheme == "http" else {
                    return nil
                }

                return ElixorStreamCandidate(
                    providerName: addon.name,
                    streamName: stream.displayName,
                    url: url
                )
            }

        } catch {
            return []
        }
    }

    // MARK: Build Stremio Stream Endpoint

    private func makeStreamURL(
        manifestURL: String,
        contentType: String,
        contentID: String
    ) -> URL? {

        guard let url = URL(string: manifestURL),
              var components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
              ) else {
            return nil
        }

        let suffix = "manifest.json"

        guard components.path.hasSuffix(suffix) else {
            return nil
        }

        var basePath = String(
            components.path.dropLast(suffix.count)
        )

        if !basePath.hasSuffix("/") {
            basePath += "/"
        }

        let allowedCharacters = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:._-"
        )

        guard let safeID = contentID.addingPercentEncoding(
            withAllowedCharacters: allowedCharacters
        ) else {
            return nil
        }

        components.path = basePath
            + "stream/"
            + contentType
            + "/"
            + safeID
            + ".json"

        return components.url
    }
}
