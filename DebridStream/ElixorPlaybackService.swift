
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

    func findStreams(for title: TMDBTitle) async -> [ElixorStreamCandidate] {
        let startedAt = Date()

        print("======================================")
        print("ELIXOR: Starting playback search")
        print("ELIXOR: Title: \(title.displayTitle)")
        print("======================================")

        // STEP 1: Get IMDb ID.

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

        // STEP 2: Search enabled providers ONCE.
        // This avoids downloading the PureFire configuration and querying
        // every provider twice during the same playback attempt.

        let contentType = title.isTV ? "series" : "movie"

        print("ELIXOR: Searching providers for \(contentType)...")

        let providerResults = await StreamProviderService.shared.fetchTorrentCandidates(
            contentType: contentType,
            contentID: imdbID
        )

        print("ELIXOR: Provider search returned \(providerResults.count) torrent results")

        // STEP 3: Collect direct HTTP streams separately only when
        // there are no torrent results. This avoids a second full
        // PureFire search in the normal hash-based workflow.

        if providerResults.isEmpty {
            print("ELIXOR: No torrent results. Checking direct streams...")

            let directResults = await StreamProviderService.shared.fetchStreams(
                contentType: contentType,
                contentID: imdbID
            )

            if !directResults.isEmpty {
                print("ELIXOR: Found \(directResults.count) direct streams")

                return directResults.sorted {
                    qualityScore($0.streamName) > qualityScore($1.streamName)
                }
            }

            print("ELIXOR: No direct or torrent streams found")
            return []
        }

        // STEP 4: Resolve cached torrents through TorBox.

        let torboxResults = await resolveCachedTorrents(
            providerResults,
            title: title
        )

        let elapsed = Date().timeIntervalSince(startedAt)

        print("ELIXOR: Prepared \(torboxResults.count) playable streams")
        print("ELIXOR: Search completed in \(String(format: "%.1f", elapsed)) seconds")
        print("======================================")

        return torboxResults.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }
    }

    // MARK: - Resolve Cached Torrents

    private func resolveCachedTorrents(
        _ candidates: [ElixorTorrentCandidate],
        title: TMDBTitle
    ) async -> [ElixorStreamCandidate] {

        guard !candidates.isEmpty else {
            return []
        }

        // Rank candidates and remove duplicate hashes.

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

        print("ELIXOR: Checking \(hashes.count) prioritized hashes with TorBox")

        // STEP 1: Check cached availability in one batch.

        let cachedHashes: Set<String>

        do {
            cachedHashes = try await TorBoxService.shared.checkCachedHashes(
                hashes
            )
        } catch {
            print("ELIXOR: TorBox cache check failed: \(error.localizedDescription)")
            return []
        }

        print("ELIXOR: TorBox reports \(cachedHashes.count) cached candidates")

        guard !cachedHashes.isEmpty else {
            print("ELIXOR: None of the returned hashes are cached")
            return []
        }

        // STEP 2: Retrieve the existing library ONCE.

        print("ELIXOR: Retrieving existing TorBox torrents...")

        var existingTorrents: [TorBoxTorrent] = []

        do {
            existingTorrents = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            print("ELIXOR: Retrieved \(existingTorrents.count) existing torrents")

        } catch {
            print("ELIXOR: Existing library lookup failed: \(error.localizedDescription)")
            // We can still try adding a cached hash.
        }

        // STEP 3: Prepare cached results.

        var playableStreams: [ElixorStreamCandidate] = []

        for candidate in selectedCandidates {
            let hash = candidate.infoHash.lowercased()

            guard cachedHashes.contains(hash) else {
                continue
            }

            print("ELIXOR: Processing \(candidate.streamName)")

            do {
                let torrent = try await obtainTorBoxTorrent(
                    candidate: candidate,
                    title: title,
                    existingTorrents: &existingTorrents
                )

                guard let files = torrent.files,
                      !files.isEmpty else {
                    print("ELIXOR: No files available for this torrent")
                    continue
                }

                guard let selectedFile = selectVideoFile(
                    files: files,
                    fileIndex: candidate.fileIndex
                ) else {
                    print("ELIXOR: No supported video file found")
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

                playableStreams.append(stream)

                print("ELIXOR: Prepared playable stream: \(selectedFile.displayName)")

                // We have a working source. Don't delay playback by
                // preparing every other candidate.

                if !playableStreams.isEmpty {
                    break
                }

            } catch {
                print("ELIXOR: Candidate failed: \(error.localizedDescription)")
                continue
            }
        }

        return playableStreams
    }

    // MARK: - Obtain TorBox Torrent

    private func obtainTorBoxTorrent(
        candidate: ElixorTorrentCandidate,
        title: TMDBTitle,
        existingTorrents: inout [TorBoxTorrent]
    ) async throws -> TorBoxTorrent {

        let hash = candidate.infoHash.lowercased()

        // First check the library we already downloaded.

        if let existing = existingTorrents.first(where: {
            $0.hash?.lowercased() == hash
        }), existing.files?.isEmpty == false {
            print("ELIXOR: Using existing TorBox torrent")
            return existing
        }

        // This is NOT movie discovery.
        // PureFire already found the movie and its hash.
        // We only add it here after TorBox confirms it is cached.

        print("ELIXOR: Adding cached torrent to TorBox...")

        try await TorBoxService.shared.addTorrentIfCached(
            infoHash: hash,
            name: "\(title.displayTitle) - \(candidate.streamName)"
        )

        // Refresh only after adding a new cached torrent.

        for attempt in 1...readinessAttempts {
            try await Task.sleep(
                nanoseconds: 1_000_000_000
            )

            print("ELIXOR: Waiting for TorBox files (\(attempt)/\(readinessAttempts))")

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
            "mp4",
            "m4v",
            "mkv",
            "avi",
            "mov",
            "webm",
            "ts",
            "mpeg",
            "mpg"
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
