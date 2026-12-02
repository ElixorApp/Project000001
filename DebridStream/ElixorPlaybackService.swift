
import Foundation

enum ElixorPlaybackError: LocalizedError {
    case noPlayableSources
    case noIMDbID
    case searchTimedOut
    case torboxUnavailable

    var errorDescription: String? {
        switch self {
        case .noPlayableSources:
            return "No playable streams were found. Check your enabled providers and TorBox cached availability."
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
        var deliveredIDs = Set<String>()
        var processedHashes = Set<String>()

        print("======================================")
        print("ELIXOR: Starting playback search")
        print("ELIXOR: Title: \(title.displayTitle)")
        print("======================================")

        // MARK: IMDb Lookup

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

        // MARK: Live Provider Search

        print("ELIXOR: Starting live provider search...")

        let providerBatches = StreamProviderService.shared.streamProviderResults(
            contentType: contentType,
            contentID: imdbID
        )

        var providerBatchCount = 0

        for await batch in providerBatches {

            providerBatchCount += 1

            print(
                "ELIXOR: Provider batch \(providerBatchCount) received (\(batch.count) results)"
            )

            // MARK: Direct HTTP Streams

            let directStreams = batch.compactMap { addon, stream -> ElixorStreamCandidate? in

                guard let url = stream.directURL else {
                    return nil
                }

                return ElixorStreamCandidate(
                    providerName: addon.name,
                    streamName: stream.displayName,
                    url: url
                )
            }
            .sorted {
                qualityScore($0.streamName) > qualityScore($1.streamName)
            }

            for stream in directStreams {

                guard deliveredIDs.insert(stream.id).inserted else {
                    continue
                }

                deliveredStreams.append(stream)

                print("ELIXOR: Direct source ready: \(stream.streamName)")

                await onStream(stream)
            }

            // MARK: Torrent Candidates

            let torrentCandidates = batch.compactMap { addon, stream -> ElixorTorrentCandidate? in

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

            let uniqueCandidates = torrentCandidates.filter { candidate in
                processedHashes.insert(candidate.infoHash.lowercased()).inserted
            }

            guard !uniqueCandidates.isEmpty else {
                continue
            }

            print(
                "ELIXOR: Processing \(uniqueCandidates.count) new torrent candidates"
            )

            // TorBox operations remain sequential. This avoids racing
            // multiple library refreshes and torrent additions.
            let torrentStreams = await resolveCachedTorrents(
                uniqueCandidates,
                title: title,
                onStream: onStream
            )

            for stream in torrentStreams {

                guard deliveredIDs.insert(stream.id).inserted else {
                    continue
                }

                deliveredStreams.append(stream)
            }
        }

        let elapsed = Date().timeIntervalSince(startedAt)

        let sortedStreams = deliveredStreams.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }

        print("======================================")
        print("ELIXOR: Provider search finished")
        print("ELIXOR: Provider batches: \(providerBatchCount)")
        print("ELIXOR: Playable sources: \(sortedStreams.count)")
        print("ELIXOR: Total search time: \(String(format: "%.1f", elapsed)) seconds")
        print("======================================")

        return sortedStreams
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

        let selectedCandidates = Array(
            sortedCandidates.prefix(maximumCandidates)
        )

        let hashes = selectedCandidates.map {
            $0.infoHash.lowercased()
        }

        print("ELIXOR: Checking \(hashes.count) hashes with TorBox")

        // MARK: Cache Check

        let cachedHashes: Set<String>

        do {
            cachedHashes = try await TorBoxService.shared.checkCachedHashes(
                hashes
            )

        } catch {
            print(
                "ELIXOR: TorBox cache check failed: \(error.localizedDescription)"
            )
            return []
        }

        print("ELIXOR: \(cachedHashes.count) hashes are cached")

        guard !cachedHashes.isEmpty else {
            return []
        }

        // MARK: Existing TorBox Library

        var existingTorrents: [TorBoxTorrent] = []

        do {
            existingTorrents = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            print(
                "ELIXOR: Retrieved \(existingTorrents.count) existing TorBox torrents"
            )

        } catch {
            print(
                "ELIXOR: Library lookup failed: \(error.localizedDescription)"
            )
        }

        var playableStreams: [ElixorStreamCandidate] = []
        var deliveredIDs = Set<String>()

        // MARK: Prepare Sources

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
                    print("ELIXOR: No files available for candidate")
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

                // Deliver the source immediately. The player can begin
                // while the remaining provider batches are still arriving.
                await onStream(stream)

            } catch {
                print(
                    "ELIXOR: Candidate failed: \(error.localizedDescription)"
                )
                continue
            }
        }

        print(
            "ELIXOR: Finished preparing this batch (\(playableStreams.count) playable)"
        )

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

        // MARK: Wait for Torrent Files

        for attempt in 1...readinessAttempts {

            try await Task.sleep(
                nanoseconds: 1_000_000_000
            )

            print(
                "ELIXOR: Waiting for TorBox files (\(attempt)/\(readinessAttempts))"
            )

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
            )
            .pathExtension
            .lowercased()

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
