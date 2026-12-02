
import Foundation

enum ElixorPlaybackError: LocalizedError {
    case noPlayableSources
    case noIMDbID
    case searchTimedOut
    case torboxUnavailable

    var errorDescription: String? {
        switch self {
        case .noPlayableSources:
            return "No playable streams were found. Check PureFire results and TorBox cached availability."
        case .noIMDbID:
            return "Elixor couldn't find an IMDb ID for this title."
        case .searchTimedOut:
            return "The stream search took too long. Please try again."
        case .torboxUnavailable:
            return "TorBox couldn't prepare a playable cached stream."
        }
    }
}

final class ElixorPlaybackService {
    static let shared = ElixorPlaybackService()

    private init() {}

    private let maximumCandidates = 5
    private let readinessAttempts = 6

    // MARK: - Main Playback Search

    @discardableResult
    func findStreams(
        for title: TMDBTitle,
        onStream: @escaping @MainActor (ElixorStreamCandidate) -> Void
    ) async -> [ElixorStreamCandidate] {

        let startedAt = Date()
        var deliveredStreams: [ElixorStreamCandidate] = []

        print("======================================")
        print("ELIXOR: Starting playback search")
        print("ELIXOR: Title: \(title.displayTitle)")
        print("======================================")

        print("ELIXOR: Looking up IMDb ID...")

        let imdbID: String

        do {
            guard let result = try await TMDBService.shared.fetchIMDbID(
                for: title
            ), !result.isEmpty else {
                print("ELIXOR: IMDb ID unavailable")
                return []
            }

            imdbID = result
        } catch {
            print("ELIXOR: IMDb lookup failed: \(error.localizedDescription)")
            return []
        }

        print("ELIXOR: IMDb ID: \(imdbID)")

        let contentType = title.isTV ? "series" : "movie"

        print("ELIXOR: Searching providers...")

        let providerResults = await StreamProviderService.shared.fetchTorrentCandidates(
            contentType: contentType,
            contentID: imdbID
        )

        print("ELIXOR: Found \(providerResults.count) torrent results")

        // Direct streams are delivered immediately when no hash
        // candidates are returned.

        if providerResults.isEmpty {
            print("ELIXOR: Checking direct streams...")

            let directResults = await StreamProviderService.shared.fetchStreams(
                contentType: contentType,
                contentID: imdbID
            )

            let sorted = directResults.sorted {
                qualityScore($0.streamName) > qualityScore($1.streamName)
            }

            for stream in sorted {
                deliveredStreams.append(stream)
                await onStream(stream)
            }

            print("ELIXOR: Delivered \(deliveredStreams.count) direct streams")
            return deliveredStreams
        }

        let results = await resolveCachedTorrents(
            providerResults,
            title: title,
            onStream: onStream
        )

        deliveredStreams.append(contentsOf: results)

        let elapsed = Date().timeIntervalSince(startedAt)

        print("ELIXOR: Delivered \(deliveredStreams.count) playable streams")
        print("ELIXOR: Search completed in \(String(format: "%.1f", elapsed)) seconds")
        print("======================================")

        return deliveredStreams
    }

    // MARK: - Resolve Cached Torrents

    private func resolveCachedTorrents(
        _ candidates: [ElixorTorrentCandidate],
        title: TMDBTitle,
        onStream: @escaping @MainActor (ElixorStreamCandidate) -> Void
    ) async -> [ElixorStreamCandidate] {

        guard !candidates.isEmpty else {
            return []
        }

        let sortedCandidates = candidates.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }

        var seenHashes = Set<String>()

        let uniqueCandidates = sortedCandidates.filter {
            seenHashes.insert($0.infoHash.lowercased()).inserted
        }

        let selectedCandidates = Array(
            uniqueCandidates.prefix(maximumCandidates)
        )

        let hashes = selectedCandidates.map {
            $0.infoHash.lowercased()
        }

        print("ELIXOR: Checking \(hashes.count) hashes with TorBox")

        let cachedHashes: Set<String>

        do {
            cachedHashes = try await TorBoxService.shared.checkCachedHashes(
                hashes
            )
        } catch {
            print("ELIXOR: Cache check failed: \(error.localizedDescription)")
            return []
        }

        print("ELIXOR: \(cachedHashes.count) hashes are cached")

        guard !cachedHashes.isEmpty else {
            return []
        }

        // Download the existing library once.

        var existingTorrents: [TorBoxTorrent] = []

        do {
            existingTorrents = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            print("ELIXOR: Retrieved \(existingTorrents.count) existing torrents")
        } catch {
            print("ELIXOR: Library lookup failed: \(error.localizedDescription)")
        }

        var playableStreams: [ElixorStreamCandidate] = []
        var deliveredIDs = Set<String>()

        // Prepare sources in quality order. Each source is delivered
        // immediately instead of waiting for the entire list.

        for candidate in selectedCandidates {
            let hash = candidate.infoHash.lowercased()

            guard cachedHashes.contains(hash) else {
                continue
            }

            print("ELIXOR: Preparing \(candidate.streamName)")

            do {
                let torrent = try await obtainTorBoxTorrent(
                    candidate: candidate,
                    title: title,
                    existingTorrents: &existingTorrents
                )

                guard let files = torrent.files,
                      !files.isEmpty else {
                    print("ELIXOR: No files available")
                    continue
                }

                guard let selectedFile = selectVideoFile(
                    files: files,
                    fileIndex: candidate.fileIndex
                ) else {
                    print("ELIXOR: No supported video file")
                    continue
                }

                let url = try TorBoxService.shared.makeStreamingURL(
                    torrentID: torrent.id,
                    fileID: selectedFile.id
                )

                let stream = ElixorStreamCandidate(
                    providerName: "TorBox",
                    streamName: "\(candidate.providerName) — \(selectedFile.displayName)",
                    url: url
                )

                guard deliveredIDs.insert(stream.id).inserted else {
                    continue
                }

                playableStreams.append(stream)

                print("ELIXOR: Source ready: \(stream.streamName)")

                // Tell the UI about this source immediately.
                await onStream(stream)

            } catch {
                print("ELIXOR: Candidate failed: \(error.localizedDescription)")
                continue
            }
        }

        print("ELIXOR: Finished preparing all prioritized sources")

        return playableStreams.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }
    }

    // MARK: - Obtain TorBox Torrent

    private func obtainTorBoxTorrent(
        candidate: ElixorTorrentCandidate,
        title: TMDBTitle,
        existingTorrents: inout [TorBoxTorrent]
    ) async throws -> TorBoxTorrent {

        let hash = candidate.infoHash.lowercased()

        if let existing = existingTorrents.first(where: {
            $0.hash?.lowercased() == hash
        }), existing.files?.isEmpty == false {
            print("ELIXOR: Using existing TorBox torrent")
            return existing
        }

        print("ELIXOR: Adding cached torrent to TorBox")

        try await TorBoxService.shared.addTorrentIfCached(
            infoHash: hash,
            name: "\(title.displayTitle) - \(candidate.streamName)"
        )

        for attempt in 1...readinessAttempts {
            try await Task.sleep(nanoseconds: 1_000_000_000)

            print("ELIXOR: Waiting for files (\(attempt)/\(readinessAttempts))")

            let refreshed = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            existingTorrents = refreshed

            if let torrent = refreshed.first(where: {
                $0.hash?.lowercased() == hash
            }), torrent.files?.isEmpty == false {
                print("ELIXOR: Torrent ready")
                return torrent
            }
        }

        throw ElixorPlaybackError.torboxUnavailable
    }

    // MARK: - Video File Selection

    private func selectVideoFile(
        files: [TorBoxFile],
        fileIndex: Int?
    ) -> TorBoxFile? {

        let supportedExtensions: Set<String> = [
            "mp4", "m4v", "mkv", "avi", "mov",
            "webm", "ts", "mpeg", "mpg"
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

        return videoFiles.max {
            ($0.size ?? 0) < ($1.size ?? 0)
        }
    }

    // MARK: - Quality Ranking

    private func qualityScore(_ value: String) -> Int {
        let name = value.lowercased()

        if name.contains("2160") || name.contains("4k") { return 5 }
        if name.contains("1080") { return 4 }
        if name.contains("720") { return 3 }
        if name.contains("480") { return 2 }

        return 1
    }
}
