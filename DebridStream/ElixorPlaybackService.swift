
import Foundation

enum ElixorPlaybackError: LocalizedError {
    case noPlayableSources

    var errorDescription: String? {
        switch self {
        case .noPlayableSources:
            return "Elixor couldn't find a playable stream. Check your enabled providers and TorBox cached availability."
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
            print("Elixor: IMDb lookup failed: \(error.localizedDescription)")
            imdbID = nil
        }

        guard let imdbID, !imdbID.isEmpty else {
            print("Elixor: No IMDb ID available for \(title.displayTitle)")
            return []
        }

        let contentType = title.isTV ? "series" : "movie"

        async let directStreams = StreamProviderService.shared.fetchStreams(
            contentType: contentType,
            contentID: imdbID
        )

        async let torrentCandidates = StreamProviderService.shared.fetchTorrentCandidates(
            contentType: contentType,
            contentID: imdbID
        )

        let (directResults, torrentResults) = await (
            directStreams,
            torrentCandidates
        )

        print("Elixor: Found \(directResults.count) direct streams")
        print("Elixor: Found \(torrentResults.count) torrent candidates")

        let torboxResults = await resolveCachedTorrents(
            torrentResults,
            title: title
        )

        let allCandidates = directResults + torboxResults

        return allCandidates.sorted { first, second in
            let firstQuality = qualityScore(first.streamName)
            let secondQuality = qualityScore(second.streamName)

            if firstQuality != secondQuality {
                return firstQuality > secondQuality
            }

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

    // MARK: - Cached Torrent Resolution

    private func resolveCachedTorrents(
        _ candidates: [ElixorTorrentCandidate],
        title: TMDBTitle
    ) async -> [ElixorStreamCandidate] {

        guard !candidates.isEmpty else {
            print("Elixor: No torrent candidates to check")
            return []
        }

        let sortedCandidates = candidates.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }

        let uniqueHashes = Array(
            Set(sortedCandidates.map { $0.infoHash })
        )

        var cachedHashes = Set<String>()

        // Keep batches small enough for TorBox's GET query limits.
        for batchStart in stride(
            from: 0,
            to: uniqueHashes.count,
            by: 80
        ) {
            let batchEnd = min(batchStart + 80, uniqueHashes.count)
            let batch = Array(uniqueHashes[batchStart..<batchEnd])

            do {
                let cached = try await TorBoxService.shared.checkCachedHashes(
                    batch
                )
                cachedHashes.formUnion(cached)
            } catch {
                print(
                    "Elixor: TorBox cache check failed: \(error.localizedDescription)"
                )
            }
        }

        print(
            "Elixor: TorBox reports \(cachedHashes.count) cached hashes out of \(uniqueHashes.count)"
        )

        guard !cachedHashes.isEmpty else {
            return []
        }

        var playableStreams: [ElixorStreamCandidate] = []
        var processedHashes = Set<String>()

        for candidate in sortedCandidates {
            let hash = candidate.infoHash.lowercased()

            guard cachedHashes.contains(hash),
                  !processedHashes.contains(hash) else {
                continue
            }

            processedHashes.insert(hash)

            do {
                let torrent = try await obtainTorBoxTorrent(
                    candidate: candidate,
                    title: title
                )

                guard let files = torrent.files,
                      !files.isEmpty else {
                    print("Elixor: Torrent has no accessible files")
                    continue
                }

                guard let selectedFile = selectVideoFile(
                    files: files,
                    fileIndex: candidate.fileIndex
                ) else {
                    print("Elixor: No supported video file found")
                    continue
                }

                let url = try TorBoxService.shared.makeStreamingURL(
                    torrentID: torrent.id,
                    fileID: selectedFile.id
                )

                playableStreams.append(
                    ElixorStreamCandidate(
                        providerName: "TorBox",
                        streamName: "\(candidate.providerName) — \(selectedFile.displayName)",
                        url: url
                    )
                )

                print(
                    "Elixor: Prepared TorBox stream: \(selectedFile.displayName)"
                )

            } catch {
                print(
                    "Elixor: Could not prepare cached torrent: \(error.localizedDescription)"
                )
            }
        }

        return playableStreams
    }

    // MARK: - Add Or Find Torrent

    private func obtainTorBoxTorrent(
        candidate: ElixorTorrentCandidate,
        title: TMDBTitle
    ) async throws -> TorBoxTorrent {

        // First check whether the torrent is already in the account.
        let existingTorrents = try await TorBoxService.shared.getTorrents(
            bypassCache: true
        )

        if let existing = existingTorrents.first(where: {
            $0.hash?.lowercased() == candidate.infoHash.lowercased()
        }) {
            if existing.files?.isEmpty == false {
                return existing
            }
        }

        // Add only if TorBox confirms that the torrent is cached.
        try await TorBoxService.shared.addTorrentIfCached(
            infoHash: candidate.infoHash,
            name: "\(title.displayTitle) - \(candidate.streamName)"
        )

        // Give TorBox time to register the torrent and populate its files.
        for attempt in 1...12 {
            try await Task.sleep(
                nanoseconds: 1_000_000_000
            )

            let torrents = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            if let torrent = torrents.first(where: {
                $0.hash?.lowercased() == candidate.infoHash.lowercased()
            }), torrent.files?.isEmpty == false {
                print("Elixor: TorBox torrent ready after \(attempt) seconds")
                return torrent
            }
        }

        throw TorBoxError.requestFailed(
            "TorBox accepted the cached torrent but its video files were not ready."
        )
    }

    // MARK: - Select Video File

    private func selectVideoFile(
        files: [TorBoxFile],
        fileIndex: Int?
    ) -> TorBoxFile? {

        let supportedExtensions: Set<String> = [
            "mp4", "m4v", "mkv", "avi",
            "mov", "webm", "ts", "mpeg", "mpg"
        ]

        let videoFiles = files.filter { file in
            let ext = URL(
                fileURLWithPath: file.displayName
            ).pathExtension.lowercased()

            return supportedExtensions.contains(ext)
        }

        guard !videoFiles.isEmpty else {
            return nil
        }

        // Stremio fileIdx can identify the exact file.
        if let fileIndex, fileIndex >= 0 {
            if let exactMatch = videoFiles.first(where: {
                $0.id == fileIndex
            }) {
                return exactMatch
            }

            if fileIndex < videoFiles.count {
                return videoFiles[fileIndex]
            }
        }

        // Otherwise choose the largest video file.
        return videoFiles.max {
            ($0.size ?? 0) < ($1.size ?? 0)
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
}
