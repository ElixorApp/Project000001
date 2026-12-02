
import Foundation

enum ElixorPlaybackError: LocalizedError {
    case noPlayableSources

    var errorDescription: String? {
        switch self {
        case .noPlayableSources:
            return "Elixor couldn't find a playable stream. Check your enabled stream sources and your TorBox library."
        }
    }
}

final class ElixorPlaybackService {
    static let shared = ElixorPlaybackService()

    private init() {}

    // MARK: - Find Available Sources

    func findStreams(for title: TMDBTitle) async -> [ElixorStreamCandidate] {
        let imdbID: String?

        do {
            imdbID = try await TMDBService.shared.fetchIMDbID(for: title)
        } catch {
            imdbID = nil
        }

        let contentType = title.isTV ? "series" : "movie"

        async let addonStreams: [ElixorStreamCandidate] = {
            guard let imdbID, !imdbID.isEmpty else {
                return []
            }

            return await StreamProviderService.shared.fetchStreams(
                contentType: contentType,
                contentID: imdbID
            )
        }()

        async let torboxStreams = findTorBoxStream(for: title)

        let (addonResults, torboxResults) = await (
            addonStreams,
            torboxStreams
        )

        let allCandidates = addonResults + torboxResults

        return allCandidates.sorted { first, second in
            let firstQuality = qualityScore(first.streamName)
            let secondQuality = qualityScore(second.streamName)

            if firstQuality != secondQuality {
                return firstQuality > secondQuality
            }

            // Prefer TorBox when advertised quality is equal.
            if first.providerName == "TorBox" &&
                second.providerName != "TorBox" {
                return true
            }

            if second.providerName == "TorBox" &&
                first.providerName != "TorBox" {
                return false
            }

            return first.providerName < second.providerName
        }
    }

    // MARK: - TorBox Source

    private func findTorBoxStream(
        for title: TMDBTitle
    ) async -> [ElixorStreamCandidate] {

        do {
            let torrents = try await TorBoxService.shared.getTorrents()
            let wantedTitle = normalizedTitle(title.displayTitle)

            guard !wantedTitle.isEmpty else {
                return []
            }

            let matchingTorrent = torrents.first { torrent in
                let candidate = normalizedTitle(torrent.displayName)

                return !candidate.isEmpty &&
                    (candidate.contains(wantedTitle) ||
                     wantedTitle.contains(candidate))
            }

            guard let torrent = matchingTorrent,
                  let files = torrent.files,
                  !files.isEmpty else {
                return []
            }

            let supportedExtensions = [
                "mp4", "m4v", "mkv", "avi", "mov", "webm", "ts"
            ]

            let videoFiles = files.filter { file in
                let fileExtension = URL(
                    fileURLWithPath: file.displayName
                )
                .pathExtension
                .lowercased()

                return supportedExtensions.contains(fileExtension)
            }

            guard let selectedFile = videoFiles.max(by: {
                ($0.size ?? 0) < ($1.size ?? 0)
            }) else {
                return []
            }

            let url = try TorBoxService.shared.makeStreamingURL(
                torrentID: torrent.id,
                fileID: selectedFile.id
            )

            return [
                ElixorStreamCandidate(
                    providerName: "TorBox",
                    streamName: selectedFile.displayName,
                    url: url
                )
            ]

        } catch {
            return []
        }
    }

    // MARK: - Quality Ranking

    private func qualityScore(_ value: String) -> Int {
        let name = value.lowercased()

        if name.contains("2160") || name.contains("4k") {
            return 5
        }

        if name.contains("1080") {
            return 4
        }

        if name.contains("720") {
            return 3
        }

        if name.contains("480") {
            return 2
        }

        return 1
    }

    // MARK: - Title Matching

    private func normalizedTitle(_ value: String) -> String {
        value
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: .current
            )
            .components(
                separatedBy: CharacterSet.alphanumerics.inverted
            )
            .joined()
    }
}
