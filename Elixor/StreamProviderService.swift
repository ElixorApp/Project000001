
import Foundation

// MARK: - Saved Add-ons

struct StreamAddon: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var manifestURL: String
    var isEnabled: Bool
    var format: String?

    init(id: UUID = UUID(), name: String, manifestURL: String, format: String = "stremio") {
        self.id = id
        self.name = name
        self.manifestURL = manifestURL
        isEnabled = true
        self.format = format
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
        case id, name, version, description, resources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        description = try container.decodeIfPresent(String.self, forKey: .description)

        if let simple = try? container.decode([String].self, forKey: .resources) {
            resources = simple
        } else if let detailed = try? container.decode([StremioResource].self, forKey: .resources) {
            resources = detailed.map { $0.name }
        } else {
            resources = []
        }
    }
}

private struct StremioResource: Decodable {
    let name: String
}

// MARK: - PureFire Configuration

private struct PureFireProvider: Decodable {
    let name: String
    let type: String
    let itemType: String?
    let infoHashTargetKey: String?
    let jsonResultsKey: String?
    let torrentNameTargetKey: String?
    let sizeAttr: String?
    let searchPattern: [String: String]
    let url: String
}

private struct PureFireProviderCacheEntry {
    let providers: [PureFireProvider]
    let expiresAt: Date
}

// MARK: - Stream Models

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
        case name, title, url, infoHash
        case externalURL = "externalUrl"
        case fileIndex = "fileIdx"
    }

    var displayName: String {
        title ?? name ?? "Unknown stream"
    }

    /// Some scrapers return a placeholder item such as "Meteor - No results"
    /// with a syntactically valid resolver URL. It is not a playable stream.
    var isPlaceholderResult: Bool {
        let value = displayName.lowercased()
        let placeholders = [
            "no results",
            "no streams found",
            "no stream found",
            "no playable streams",
            "no sources found"
        ]
        return placeholders.contains(where: { value.contains($0) })
    }

    var directURL: URL? {
        guard let rawURL = url ?? externalURL,
              let parsedURL = URL(string: rawURL),
              let scheme = parsedURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }

        return parsedURL
    }

    var normalizedInfoHash: String? {
        guard let infoHash else { return nil }

        let value = infoHash
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard value.count == 40,
              value.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }

        return value
    }
}

// MARK: - Playback Candidates

struct ElixorStreamCandidate: Identifiable {
    let providerName: String
    let streamName: String
    let url: URL

    var id: String {
        providerName + "|" + url.absoluteString
    }

    var qualityRank: Int {
        let value = streamName.lowercased()

        if value.contains("2160") || value.contains("4k") { return 5 }
        if value.contains("1080") { return 4 }
        if value.contains("720") { return 3 }
        if value.contains("480") { return 1 }

        return 0
    }
}

struct ElixorTorrentCandidate: Identifiable {
    let providerName: String
    let streamName: String
    let infoHash: String
    let fileIndex: Int?

    var id: String {
        providerName + "|" + infoHash + "|" + String(fileIndex ?? -1)
    }
}

// MARK: - Errors

enum StreamProviderError: LocalizedError {
    case invalidURL
    case invalidManifest
    case missingStreamResource
    case networkError(String)
    case noStreamsFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Please enter a valid provider JSON URL."
        case .invalidManifest:
            return "This URL did not return a supported Stremio manifest or PureFire configuration."
        case .missingStreamResource:
            return "This add-on does not provide streaming resources."
        case .networkError(let message):
            return message
        case .noStreamsFound:
            return "No playable streams were found."
        }
    }
}

// MARK: - Provider Service

final class StreamProviderService {
    static let shared = StreamProviderService()

    private let storageKey = "com.elixor.streamAddons.v1"
    private let pureFireConfigCacheLock = NSLock()
    private var pureFireConfigCache: [String: PureFireProviderCacheEntry] = [:]
    private let pureFireConfigCacheTTL: TimeInterval = 600

    private init() {}

    // MARK: Saved Providers

    private let recommendedSourcesSeedKey = "com.elixor.streamAddons.recommendedSeeded.v2"

    /// A small curated starter set. These are public Stremio manifests that
    /// return stream metadata/hashes; Elixor still resolves torrent hashes
    /// through the user's configured TorBox account.
    private static let recommendedSources: [StreamAddon] = [
        StreamAddon(
            id: UUID(uuidString: "D1C8A6B1-42D8-4D52-9B6B-0B1A7A2C1001")!,
            name: "PureFire (4 scrapers)",
            manifestURL: "https://raw.githubusercontent.com/codebutter-bit/scraper/refs/heads/main/PureFire.json",
            format: "purefire"
        ),
        StreamAddon(
            id: UUID(uuidString: "D1C8A6B1-42D8-4D52-9B6B-0B1A7A2C1002")!,
            name: "MediaFusion",
            manifestURL: "https://mediafusion.elfhosted.com/manifest.json"
        ),
        StreamAddon(
            id: UUID(uuidString: "D1C8A6B1-42D8-4D52-9B6B-0B1A7A2C1003")!,
            name: "Torrentio",
            manifestURL: "https://torrentio.strem.fun/manifest.json"
        )
    ]

    func getAddons() -> [StreamAddon] {
        let savedData = UserDefaults.standard.data(forKey: storageKey)
        var addons = savedData.flatMap {
            try? JSONDecoder().decode([StreamAddon].self, from: $0)
        } ?? []

        // Seed once, preserving every source the user already configured.
        // The one-time marker also means a user can remove a bundled source
        // later without it being silently re-added on every refresh.
        if !UserDefaults.standard.bool(forKey: recommendedSourcesSeedKey) {
            for source in Self.recommendedSources
            where !addons.contains(where: { $0.manifestURL == source.manifestURL }) {
                addons.append(source)
            }
            saveAddons(addons)
            UserDefaults.standard.set(true, forKey: recommendedSourcesSeedKey)
        }

        return addons
    }

    private func saveAddons(_ addons: [StreamAddon]) {
        guard let data = try? JSONEncoder().encode(addons) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func setEnabled(_ enabled: Bool, for addonID: UUID) {
        var addons = getAddons()

        guard let index = addons.firstIndex(where: {
            $0.id == addonID
        }) else {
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

    // MARK: Add Provider

    func addAddon(manifestURLString: String) async throws -> StreamAddon {
        guard let providerURL = makeProviderURL(manifestURLString) else {
            throw StreamProviderError.invalidURL
        }

        var request = URLRequest(
            url: providerURL,
            timeoutInterval: 15
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw StreamProviderError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw StreamProviderError.invalidManifest
        }

        let addon: StreamAddon

        if let manifest = try? JSONDecoder().decode(
            StremioManifest.self,
            from: data
        ), manifest.resources.contains("stream") {

            addon = StreamAddon(
                name: manifest.name ?? providerURL.host ?? "Stremio Add-on",
                manifestURL: providerURL.absoluteString,
                format: "stremio"
            )

        } else if let providers = try? JSONDecoder().decode(
            [PureFireProvider].self,
            from: data
        ), !providers.isEmpty,
           providers.allSatisfy({
               $0.type == "json_imdb" &&
               $0.url.contains("%searchPattern") &&
               $0.searchPattern["movie"] != nil
           }) {

            let providerNames = providers.map { $0.name }.joined(separator: ", ")

            addon = StreamAddon(
                name: "PureFire (\(providers.count) providers)",
                manifestURL: providerURL.absoluteString,
                format: "purefire"
            )

            print("Elixor: Loaded PureFire providers: \(providerNames)")

        } else {
            throw StreamProviderError.invalidManifest
        }

        var addons = getAddons()

        if let index = addons.firstIndex(where: {
            $0.manifestURL == addon.manifestURL
        }) {
            addons[index].name = addon.name
            addons[index].format = addon.format
            addons[index].isEnabled = true
        } else {
            addons.append(addon)
        }

        saveAddons(addons)
        return addon
    }

    private func makeProviderURL(_ value: String) -> URL? {
        let cleaned = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard var components = URLComponents(string: cleaned),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              components.host != nil else {
            return nil
        }

        let path = components.path.lowercased()

        if !path.hasSuffix(".json") &&
            !path.hasSuffix("/manifest.json") {

            if !components.path.hasSuffix("/") {
                components.path += "/"
            }

            components.path += "manifest.json"
        }

        return components.url
    }

    // MARK: Streaming Provider Results

    /// Emits each provider's results as soon as that provider finishes.
    /// PureFire results are emitted individually as each scraper completes.
    func streamProviderResults(
        contentType: String,
        contentID: String
    ) -> AsyncStream<[(StreamAddon, StremioStream)]> {

        let configuredAddons = getAddons()
        let addons = configuredAddons.filter { $0.isEnabled }
        let enabledNames = addons.map(\.name).joined(separator: ",")
        let disabledNames = configuredAddons.filter { !$0.isEnabled }.map(\.name).joined(separator: ",")
        ElixorDiagnostics.shared.log("PROVIDER_SEARCH_BEGIN type=\(contentType) enabled=[\(enabledNames)] disabled=[\(disabledNames)]")

        return AsyncStream { continuation in
            Task {
                await withTaskGroup(of: Void.self) { group in

                    for addon in addons {
                        group.addTask {
                            ElixorDiagnostics.shared.log("PROVIDER_START name=\(addon.name) format=\(addon.format ?? "stremio")")
                            if addon.format == "purefire" {

                                await self.fetchPureFireStreamsStreaming(
                                    from: addon,
                                    contentType: contentType,
                                    contentID: contentID,
                                    continuation: continuation
                                )

                            } else {

                                let streams = await self.fetchStremioStreams(
                                    from: addon,
                                    contentType: contentType,
                                    contentID: contentID
                                )

                                if !streams.isEmpty {
                                    ElixorDiagnostics.shared.log("PROVIDER_RESULT name=\(addon.name) count=\(streams.count)")
                                    continuation.yield(
                                        streams.map { (addon, $0) }
                                    )
                                } else {
                                    ElixorDiagnostics.shared.log("PROVIDER_EMPTY name=\(addon.name)")
                                }
                            }
                        }
                    }
                }

                continuation.finish()
            }
        }
    }

    // MARK: Fetch Direct Streams

    func fetchStreams(
        contentType: String,
        contentID: String
    ) async -> [ElixorStreamCandidate] {

        let results = await fetchAllProviderResults(
            contentType: contentType,
            contentID: contentID
        )

        return results.compactMap { addon, stream in
            guard let url = stream.directURL else { return nil }

            return ElixorStreamCandidate(
                providerName: addon.name,
                streamName: stream.displayName,
                url: url
            )
        }
        .sorted {
            $0.qualityRank > $1.qualityRank
        }
    }

    // MARK: Fetch Torrent Hashes

    func fetchTorrentCandidates(
        contentType: String,
        contentID: String
    ) async -> [ElixorTorrentCandidate] {

        let results = await fetchAllProviderResults(
            contentType: contentType,
            contentID: contentID
        )

        return results.compactMap { addon, stream in
            guard let hash = stream.normalizedInfoHash else {
                return nil
            }

            return ElixorTorrentCandidate(
                providerName: addon.name,
                streamName: stream.displayName,
                infoHash: hash,
                fileIndex: stream.fileIndex
            )
        }
    }

    // MARK: Fetch All Enabled Providers

    private func fetchAllProviderResults(
        contentType: String,
        contentID: String
    ) async -> [(StreamAddon, StremioStream)] {

        let addons = getAddons().filter { $0.isEnabled }

        guard !addons.isEmpty else {
            return []
        }

        return await withTaskGroup(
            of: [(StreamAddon, StremioStream)].self
        ) { group in

            for addon in addons {
                group.addTask {
                    let streams: [StremioStream]

                    if addon.format == "purefire" {
                        streams = await self.fetchPureFireStreams(
                            from: addon,
                            contentType: contentType,
                            contentID: contentID
                        )
                    } else {
                        streams = await self.fetchStremioStreams(
                            from: addon,
                            contentType: contentType,
                            contentID: contentID
                        )
                    }

                    return streams.map { (addon, $0) }
                }
            }

            var results: [(StreamAddon, StremioStream)] = []

            for await providerResults in group {
                results.append(contentsOf: providerResults)
            }

            return results
        }
    }

    // MARK: Standard Stremio Requests

    private func fetchStremioStreams(
        from addon: StreamAddon,
        contentType: String,
        contentID: String
    ) async -> [StremioStream] {

        guard let endpoint = makeStremioStreamURL(
            manifestURL: addon.manifestURL,
            contentType: contentType,
            contentID: contentID
        ) else {
            ElixorDiagnostics.shared.log("PROVIDER_URL_INVALID name=\(addon.name)")
            return []
        }

        var request = URLRequest(
            url: endpoint,
            timeoutInterval: 12
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        do {
            let (data, response) = try await URLSession.shared.data(
                for: request
            )

            guard let httpResponse = response as? HTTPURLResponse else {
                ElixorDiagnostics.shared.log("PROVIDER_HTTP_INVALID_RESPONSE name=\(addon.name)")
                return []
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                ElixorDiagnostics.shared.log("PROVIDER_HTTP_ERROR name=\(addon.name) status=\(httpResponse.statusCode)")
                return []
            }

            let decoded = try JSONDecoder().decode(
                StremioStreamResponse.self,
                from: data
            )
            let streams = decoded.streams ?? []
            ElixorDiagnostics.shared.log("PROVIDER_HTTP_SUCCESS name=\(addon.name) count=\(streams.count)")
            return streams

        } catch {
            print("Elixor: Stremio request failed: \(error.localizedDescription)")
            ElixorDiagnostics.shared.log("PROVIDER_REQUEST_ERROR name=\(addon.name) error=\(error.localizedDescription)")
            return []
        }
    }

    private func makeStremioStreamURL(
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

        components.path = basePath +
            "stream/" +
            contentType +
            "/" +
            safeID +
            ".json"

        return components.url
    }

    private func cachedPureFireProviders(for manifestURL: String) -> [PureFireProvider]? {
        pureFireConfigCacheLock.lock()
        defer { pureFireConfigCacheLock.unlock() }

        guard let entry = pureFireConfigCache[manifestURL] else { return nil }
        guard entry.expiresAt > Date() else {
            pureFireConfigCache.removeValue(forKey: manifestURL)
            return nil
        }
        return entry.providers
    }

    private func storePureFireProviders(_ providers: [PureFireProvider], for manifestURL: String) {
        pureFireConfigCacheLock.lock()
        pureFireConfigCache[manifestURL] = PureFireProviderCacheEntry(
            providers: providers,
            expiresAt: Date().addingTimeInterval(pureFireConfigCacheTTL)
        )
        pureFireConfigCacheLock.unlock()
    }

    /// PureFire's scraper manifest is stable between playback searches. Keep it
    /// in memory for ten minutes instead of downloading and decoding it before
    /// every movie or episode request.
    private func fetchPureFireConfiguration(from addon: StreamAddon) async throws -> [PureFireProvider] {
        if let cached = cachedPureFireProviders(for: addon.manifestURL) {
            ElixorDiagnostics.shared.log("PUREFIRE_CONFIG_CACHE_HIT addon=\(addon.name) providers=\(cached.count)")
            return cached
        }

        guard let configURL = URL(string: addon.manifestURL) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: configURL, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let providers = try JSONDecoder().decode([PureFireProvider].self, from: data)
        storePureFireProviders(providers, for: addon.manifestURL)
        ElixorDiagnostics.shared.log("PUREFIRE_CONFIG_FETCHED addon=\(addon.name) providers=\(providers.count)")
        return providers
    }

    // MARK: PureFire Streaming Requests

    private func fetchPureFireStreamsStreaming(
        from addon: StreamAddon,
        contentType: String,
        contentID: String,
        continuation: AsyncStream<[(StreamAddon, StremioStream)]>.Continuation
    ) async {

        do {
            let providers = try await fetchPureFireConfiguration(from: addon)

            await withTaskGroup(of: Void.self) { group in

                for provider in providers {
                    group.addTask {
                        let streams = await self.fetchPureFireProvider(
                            provider,
                            contentType: contentType,
                            contentID: contentID
                        )

                        guard !streams.isEmpty else { return }

                        continuation.yield(
                            streams.map { (addon, $0) }
                        )
                    }
                }
            }

        } catch {
            print(
                "Elixor: Could not load PureFire configuration: \(error.localizedDescription)"
            )
        }
    }

    // MARK: PureFire Requests

    private func fetchPureFireStreams(
        from addon: StreamAddon,
        contentType: String,
        contentID: String
    ) async -> [StremioStream] {

        do {
            let providers = try await fetchPureFireConfiguration(from: addon)

            return await withTaskGroup(
                of: [StremioStream].self
            ) { group in

                for provider in providers {
                    group.addTask {
                        await self.fetchPureFireProvider(
                            provider,
                            contentType: contentType,
                            contentID: contentID
                        )
                    }
                }

                var results: [StremioStream] = []

                for await providerResults in group {
                    results.append(contentsOf: providerResults)
                }

                return results
            }

        } catch {
            print(
                "Elixor: Could not load PureFire configuration: \(error.localizedDescription)"
            )
            return []
        }
    }

    private func fetchPureFireProvider(
        _ provider: PureFireProvider,
        contentType: String,
        contentID: String
    ) async -> [StremioStream] {

        let patternKey = contentType == "movie" ? "movie" : "tv"

        guard let pattern = provider.searchPattern[patternKey] else {
            return []
        }

        let contentParts = contentID.split(separator: ":", omittingEmptySubsequences: false)
        let imdbID = String(contentParts.first ?? "")
        let season = contentParts.count > 1 ? String(contentParts[1]) : nil
        let episode = contentParts.count > 2 ? String(contentParts[2]) : nil

        if (pattern.contains("%season") || pattern.contains("%episode")),
           season == nil || episode == nil {
            print("Elixor: \(provider.name) needs a TV season and episode.")
            return []
        }

        let allowedCharacters = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:._-"
        )

        guard let safeID = imdbID.addingPercentEncoding(
            withAllowedCharacters: allowedCharacters
        ) else {
            return []
        }

        let searchPath = pattern
            .replacingOccurrences(of: "%imdbId", with: safeID)
            .replacingOccurrences(of: "%season", with: season ?? "")
            .replacingOccurrences(of: "%episode", with: episode ?? "")

        let endpointString = provider.url.replacingOccurrences(
            of: "%searchPattern",
            with: searchPath
        )

        guard let endpoint = URL(string: endpointString) else {
            return []
        }

        var request = URLRequest(
            url: endpoint,
            timeoutInterval: 12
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

            let json = try JSONSerialization.jsonObject(
                with: data,
                options: [.fragmentsAllowed]
            )

            let resultItems: [Any]

            if let resultsKey = provider.jsonResultsKey,
               let extracted = value(
                in: json,
                path: resultsKey
               ) as? [Any] {
                resultItems = extracted
            } else if let array = json as? [Any] {
                resultItems = array
            } else {
                return []
            }

            let streams = resultItems.compactMap { item -> StremioStream? in

                let hashValue: String?

                if let hashKey = provider.infoHashTargetKey {
                    hashValue = stringValue(
                        value(in: item, path: hashKey)
                    )
                } else {
                    hashValue = stringValue(
                        value(in: item, path: "infoHash")
                    )
                }

                let nameValue: String?

                if let nameKey = provider.torrentNameTargetKey {
                    nameValue = stringValue(
                        value(in: item, path: nameKey)
                    )
                } else {
                    nameValue = nil
                }

                let sizeValue: String?

                if let sizeKey = provider.sizeAttr {
                    sizeValue = stringValue(
                        value(in: item, path: sizeKey)
                    )
                } else {
                    sizeValue = nil
                }

                let fallbackName =
                    stringValue(value(in: item, path: "title")) ??
                    stringValue(value(in: item, path: "name")) ??
                    provider.name

                // Keep the provider's fallback title in the validation text even
                // when a configured name field masks it (e.g. name="Meteor",
                // title="No results"). Some PureFire scrapers return a valid
                // resolver URL alongside that placeholder metadata.
                let validationName = [
                    nameValue,
                    fallbackName,
                    sizeValue
                ]
                .compactMap { $0 }
                .joined(separator: " — ")
                .lowercased()

                let placeholderPhrases = [
                    "no results",
                    "no streams found",
                    "no stream found",
                    "no playable streams",
                    "no sources found"
                ]

                guard !placeholderPhrases.contains(where: {
                    validationName.contains($0)
                }) else {
                    ElixorDiagnostics.shared.log(
                        "PROVIDER_PLACEHOLDER_IGNORED provider=\(provider.name) stream=\(validationName)"
                    )
                    return nil
                }

                let displayName = [
                    nameValue ?? fallbackName,
                    sizeValue
                ]
                .compactMap { $0 }
                .joined(separator: " — ")

                let fileIndex = (
                    value(in: item, path: "fileIdx") as? NSNumber
                )?.intValue

                let rawDirectURL = stringValue(value(in: item, path: "url"))
                let rawExternalURL = stringValue(value(in: item, path: "externalUrl"))
                let providerHost = endpoint.host?.lowercased()

                // A scraper may return its own Stremio API endpoint as if it
                // were a playable media URL. MPV then receives JSON/API output
                // instead of video (for example, Meteor's own host). Never send
                // a same-host resolver endpoint directly to the player. If the
                // row also contains a valid torrent hash, TorBox can still use it.
                let directURLs = [rawDirectURL, rawExternalURL].compactMap { raw in
                    raw.flatMap(URL.init(string:))
                }
                let containsProviderEndpointURL = directURLs.contains { candidate in
                    guard let providerHost else { return false }
                    return candidate.host?.lowercased() == providerHost
                }

                if containsProviderEndpointURL {
                    ElixorDiagnostics.shared.log(
                        "PROVIDER_ENDPOINT_URL_IGNORED provider=\(provider.name) host=\(providerHost ?? "unknown")"
                    )
                }

                let stream = StremioStream(
                    name: displayName,
                    title: displayName,
                    url: containsProviderEndpointURL ? nil : rawDirectURL,
                    externalURL: containsProviderEndpointURL ? nil : rawExternalURL,
                    infoHash: hashValue,
                    fileIndex: fileIndex
                )

                guard !stream.isPlaceholderResult else {
                    ElixorDiagnostics.shared.log(
                        "PROVIDER_PLACEHOLDER_IGNORED provider=\(provider.name) stream=\(displayName)"
                    )
                    return nil
                }

                // A PureFire row must contain either a usable direct URL or a
                // valid torrent hash. Metadata-only rows cannot be played.
                guard stream.directURL != nil || stream.normalizedInfoHash != nil else {
                    return nil
                }

                return stream
            }

            print("Elixor: \(provider.name) returned \(streams.count) results")
            return streams

        } catch {
            print(
                "Elixor: \(provider.name) request failed: \(error.localizedDescription)"
            )
            return []
        }
    }

    // MARK: JSON Helpers

    private func value(
        in object: Any,
        path: String
    ) -> Any? {

        let keys = path.split(separator: ".").map(String.init)

        guard !keys.isEmpty else {
            return nil
        }

        var current: Any = object

        for key in keys {
            guard let dictionary = current as? [String: Any],
                  let next = dictionary[key] else {
                return nil
            }

            current = next
        }

        return current
    }

    private func stringValue(_ value: Any?) -> String? {
        guard let value else { return nil }

        if let string = value as? String {
            return string
        }

        if let number = value as? NSNumber {
            return number.stringValue
        }

        return nil
    }
}
