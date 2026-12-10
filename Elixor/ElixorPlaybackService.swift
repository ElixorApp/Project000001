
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

    private let maximumCandidates = 15
    private let readinessAttempts = 4

    // MARK: - Main Playback Search

    @discardableResult
    func findStreams(
        for title: TMDBTitle,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        onStream: @escaping @MainActor (ElixorStreamCandidate) -> Void
    ) async -> [ElixorStreamCandidate] {

        let startedAt = Date()

        var deliveredStreams: [ElixorStreamCandidate] = []
        var deliveredIDs = Set<String>()
        var processedHashes = Set<String>()
        var torrentCandidates: [ElixorTorrentCandidate] = []
        var deferredTorrentCandidates: [ElixorTorrentCandidate] = []
        var earlyTorrentTask: Task<[ElixorStreamCandidate], Never>?
        var earlyTorrentCandidateCount = 0

        print("======================================")
        print("ELIXOR: Starting optimized playback search")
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
        let contentID = {
            if let seasonNumber, let episodeNumber, title.isTV {
                return "\(imdbID):\(seasonNumber):\(episodeNumber)"
            }
            return imdbID
        }()

        if let seasonNumber, let episodeNumber {
            print("ELIXOR: Episode request S\(String(format: "%02d", seasonNumber))E\(String(format: "%02d", episodeNumber))")
            ElixorDiagnostics.shared.log("STREAM_SEARCH_REQUEST title=\(title.displayTitle) season=\(seasonNumber) episode=\(episodeNumber)")
        }

        // MARK: Parallel Provider Search

        print("ELIXOR: Starting all enabled providers in parallel...")

        let providerStartedAt = Date()

        let providerBatches = StreamProviderService.shared.streamProviderResults(
            contentType: contentType,
            contentID: contentID
        )

        var providerBatchCount = 0

        for await batch in providerBatches {

            providerBatchCount += 1

            let providerSummary = Dictionary(grouping: batch, by: { $0.0.name })
                .map { "\($0.key):\($0.value.count)" }
                .sorted()
                .joined(separator: ", ")
            print(
                "ELIXOR: Provider batch \(providerBatchCount) received (\(batch.count) results) [\(providerSummary)]"
            )
            ElixorDiagnostics.shared.log(
                "PROVIDER_BATCH index=\(providerBatchCount) results=\(batch.count) providers=\(providerSummary)"
            )

            // MARK: Direct HTTP Streams

            let directStreams = batch.compactMap {
                addon, stream -> ElixorStreamCandidate? in

                guard !stream.isPlaceholderResult else {
                    ElixorDiagnostics.shared.log(
                        "PROVIDER_PLACEHOLDER_IGNORED provider=\(addon.name) stream=\(stream.displayName)"
                    )
                    return nil
                }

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

            // MARK: Collect Torrent Candidates

            let newCandidates = batch.compactMap {
                addon, stream -> ElixorTorrentCandidate? in

                guard !stream.isPlaceholderResult else {
                    ElixorDiagnostics.shared.log(
                        "PROVIDER_PLACEHOLDER_IGNORED provider=\(addon.name) stream=\(stream.displayName)"
                    )
                    return nil
                }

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

            let uniqueBatchCandidates = newCandidates
                .filter { processedHashes.insert($0.infoHash.lowercased()).inserted }
                .sorted { qualityScore($0.streamName) > qualityScore($1.streamName) }
            torrentCandidates.append(contentsOf: uniqueBatchCandidates)

            // Don't wait for every slower scraper before starting TorBox cache
            // resolution. Kick off a small first wave as soon as the first
            // torrent batch arrives; remaining hashes are resolved afterward.
            if earlyTorrentTask == nil, !uniqueBatchCandidates.isEmpty {
                let firstWave = Array(uniqueBatchCandidates.prefix(5))
                earlyTorrentCandidateCount = firstWave.count
                ElixorDiagnostics.shared.log("TORBOX_EARLY_RESOLUTION_BEGIN candidates=\(firstWave.count)")
                earlyTorrentTask = Task {
                    await self.resolveCachedTorrents(
                        firstWave,
                        title: title,
                        seasonNumber: seasonNumber,
                        episodeNumber: episodeNumber,
                        onStream: onStream
                    )
                }
                deferredTorrentCandidates.append(contentsOf: uniqueBatchCandidates.dropFirst(firstWave.count))
            } else {
                deferredTorrentCandidates.append(contentsOf: uniqueBatchCandidates)
            }

            print(
                "ELIXOR: Total unique torrent candidates collected: \(torrentCandidates.count)"
            )
        }

        let providerElapsed = Date().timeIntervalSince(providerStartedAt)

        print(
            "ELIXOR: Provider discovery completed in \(String(format: "%.1f", providerElapsed)) seconds"
        )

        // MARK: Early and Deferred TorBox Resolution

        if let earlyTorrentTask {
            let earlyStreams = await earlyTorrentTask.value
            for stream in earlyStreams {
                if deliveredIDs.insert(stream.id).inserted {
                    deliveredStreams.append(stream)
                }
            }
            ElixorDiagnostics.shared.log("TORBOX_EARLY_RESOLUTION_COMPLETE sources=\(earlyStreams.count)")
        }

        let deferredLimit = earlyTorrentTask == nil
            ? maximumCandidates
            : max(0, maximumCandidates - earlyTorrentCandidateCount)
        let orderedDeferredCandidates = deferredTorrentCandidates.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }
        let deferredBatch = Array(orderedDeferredCandidates.prefix(deferredLimit))
        if !deferredBatch.isEmpty {
            ElixorDiagnostics.shared.log("TORBOX_DEFERRED_RESOLUTION_BEGIN candidates=\(deferredBatch.count)")
            let deferredStreams = await resolveCachedTorrents(
                deferredBatch,
                title: title,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                onStream: onStream
            )
            for stream in deferredStreams {
                if deliveredIDs.insert(stream.id).inserted {
                    deliveredStreams.append(stream)
                }
            }
            ElixorDiagnostics.shared.log("TORBOX_DEFERRED_RESOLUTION_COMPLETE sources=\(deferredStreams.count)")
        }

        // MARK: Final Results

        let sortedStreams = deliveredStreams.sorted {
            qualityScore($0.streamName) > qualityScore($1.streamName)
        }

        let elapsed = Date().timeIntervalSince(startedAt)

        print("======================================")
        print("ELIXOR: Playback search finished")
        print("ELIXOR: Provider batches: \(providerBatchCount)")
        print("ELIXOR: Torrent candidates: \(torrentCandidates.count)")
        print("ELIXOR: Playable sources: \(sortedStreams.count)")
        print("ELIXOR: Total time: \(String(format: "%.1f", elapsed)) seconds")
        print("======================================")

        return sortedStreams
    }

    // MARK: - Combined TorBox Resolution

    private func resolveCachedTorrents(
        _ candidates: [ElixorTorrentCandidate],
        title: TMDBTitle,
        seasonNumber: Int?,
        episodeNumber: Int?,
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

        // MARK: Parallel Cache and Existing-Library Lookups

        print("ELIXOR: Checking \(hashes.count) hashes in TorBox")

        let cacheCheckStartedAt = Date()
        let libraryStartedAt = Date()

        // Both requests are independent. Run them together so source preparation
        // doesn't pay the cache-check round trip and then a second library round trip.
        // TorBox's normal list endpoint is server-cached; reserve bypass_cache for
        // readiness polls immediately after Elixor adds a new cached torrent.
        async let cachedHashesLookup = TorBoxService.shared.checkCachedHashes(hashes)
        async let existingTorrentsLookup = TorBoxService.shared.getTorrents()

        let cachedHashes: Set<String>
        do {
            cachedHashes = try await cachedHashesLookup
        } catch {
            print("ELIXOR: Combined cache check failed: \(error.localizedDescription)")
            return []
        }

        let cacheElapsed = Date().timeIntervalSince(cacheCheckStartedAt)
        print("ELIXOR: Cache check completed in \(String(format: "%.1f", cacheElapsed)) seconds")
        print("ELIXOR: \(cachedHashes.count) candidates are cached")

        guard !cachedHashes.isEmpty else {
            print("ELIXOR: No cached torrent candidates")
            return []
        }

        // The request has been running while the cache check completed.
        var existingTorrents: [TorBoxTorrent] = []
        do {
            existingTorrents = try await existingTorrentsLookup
            let libraryElapsed = Date().timeIntervalSince(libraryStartedAt)
            print("ELIXOR: Initial library lookup completed in \(String(format: "%.1f", libraryElapsed)) seconds")
            print("ELIXOR: Retrieved \(existingTorrents.count) existing torrents")
        } catch {
            print("ELIXOR: Initial library lookup failed: \(error.localizedDescription)")
        }

        // MARK: Prepare Cached Sources

        var playableStreams: [ElixorStreamCandidate] = []
        var deliveredIDs = Set<String>()

        let cachedCandidates = selectedCandidates.filter {
            cachedHashes.contains($0.infoHash.lowercased())
        }

        func makePlayableStream(
            candidate: ElixorTorrentCandidate,
            torrent: TorBoxTorrent
        ) throws -> ElixorStreamCandidate? {
            guard let files = torrent.files, !files.isEmpty else { return nil }
            guard let selectedFile = selectVideoFile(
                files: files,
                fileIndex: candidate.fileIndex,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber
            ) else { return nil }
            let url = try TorBoxService.shared.makeStreamingURL(
                torrentID: torrent.id,
                fileID: selectedFile.id
            )
            return ElixorStreamCandidate(
                providerName: "TorBox",
                streamName: "\(candidate.providerName) — \(selectedFile.displayName)",
                url: url
            )
        }

        // Use files already present in the TorBox library immediately.
        var pendingCandidates: [ElixorTorrentCandidate] = []
        for candidate in cachedCandidates {
            if let existing = existingTorrents.first(where: {
                $0.hash?.lowercased() == candidate.infoHash.lowercased() &&
                $0.files?.isEmpty == false
            }) {
                do {
                    if let stream = try makePlayableStream(candidate: candidate, torrent: existing),
                       deliveredIDs.insert(stream.id).inserted {
                        playableStreams.append(stream)
                        await onStream(stream)
                        ElixorDiagnostics.shared.log("TORBOX_EXISTING_SOURCE_READY source=\(stream.streamName)")
                    } else {
                        ElixorDiagnostics.shared.log("TORBOX_EXISTING_FILE_NOT_MATCHED candidate=\(candidate.streamName)")
                    }
                } catch {
                    print("ELIXOR: Existing TorBox candidate failed: \(error.localizedDescription)")
                }
            } else {
                pendingCandidates.append(candidate)
            }
        }

        // Ask TorBox to prepare every remaining cached hash concurrently. The
        // previous implementation added one hash, polled the entire library up
        // to four times, then repeated that wait serially for each candidate.
        // Keep the request fan-out bounded to avoid flooding TorBox with
        // a burst of 15 simultaneous add requests on slower networks.
        for batchStart in stride(from: 0, to: pendingCandidates.count, by: 5) {
            let batchEnd = min(batchStart + 5, pendingCandidates.count)
            let addBatch = Array(pendingCandidates[batchStart..<batchEnd])
            await withTaskGroup(of: (String, Bool).self) { group in
                for candidate in addBatch {
                    group.addTask {
                        do {
                            try await TorBoxService.shared.addTorrentIfCached(
                                infoHash: candidate.infoHash.lowercased(),
                                name: "\(title.displayTitle) - \(candidate.streamName)"
                            )
                            return (candidate.infoHash.lowercased(), true)
                        } catch {
                            print("ELIXOR: TorBox add failed for \(candidate.streamName): \(error.localizedDescription)")
                            return (candidate.infoHash.lowercased(), false)
                        }
                    }
                }
                for await result in group {
                    ElixorDiagnostics.shared.log("TORBOX_ADD_RESULT hash=\(result.0.prefix(8)) success=\(result.1)")
                }
            }
        }

        // Poll the library once per interval for the whole pending set. As soon
        // as any file is ready, deliver that source without waiting for the
        // slowest candidate to finish preparing.
        for attempt in 1...readinessAttempts where !pendingCandidates.isEmpty {
            try? await Task.sleep(nanoseconds: 500_000_000)
            do {
                existingTorrents = try await TorBoxService.shared.getTorrents(bypassCache: true)
            } catch {
                print("ELIXOR: TorBox readiness poll \(attempt) failed: \(error.localizedDescription)")
                continue
            }

            var stillPending: [ElixorTorrentCandidate] = []
            for candidate in pendingCandidates {
                guard let torrent = existingTorrents.first(where: {
                    $0.hash?.lowercased() == candidate.infoHash.lowercased()
                }), torrent.files?.isEmpty == false else {
                    stillPending.append(candidate)
                    continue
                }

                do {
                    guard let stream = try makePlayableStream(candidate: candidate, torrent: torrent) else {
                        ElixorDiagnostics.shared.log("TORBOX_FILE_NOT_MATCHED candidate=\(candidate.streamName)")
                        continue
                    }
                    guard deliveredIDs.insert(stream.id).inserted else { continue }
                    playableStreams.append(stream)
                    print("ELIXOR: Playable source ready: \(stream.streamName)")
                    await onStream(stream)
                } catch {
                    print("ELIXOR: Candidate failed: \(error.localizedDescription)")
                }
            }
            pendingCandidates = stillPending
        }

        if !pendingCandidates.isEmpty {
            ElixorDiagnostics.shared.log("TORBOX_READINESS_TIMEOUT remaining=\(pendingCandidates.count)")
        }

        print("ELIXOR: TorBox preparation finished. Playable sources: \(playableStreams.count)")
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

        // Reuse an existing torrent whenever possible.
        if let existing = existingTorrents.first(where: {
            $0.hash?.lowercased() == hash
        }), existing.files?.isEmpty == false {

            print("ELIXOR: Reusing existing TorBox torrent")
            return existing
        }

        print("ELIXOR: Adding cached torrent to TorBox")

        try await TorBoxService.shared.addTorrentIfCached(
            infoHash: hash,
            name: "\(title.displayTitle) - \(candidate.streamName)"
        )

        // Wait for TorBox to expose its files.
        for attempt in 1...readinessAttempts {

            // Poll quickly after a cached torrent is added instead of waiting six full seconds.
            try await Task.sleep(
                nanoseconds: 500_000_000
            )

            print(
                "ELIXOR: Waiting for torrent files (\(attempt)/\(readinessAttempts))"
            )

            let refreshed = try await TorBoxService.shared.getTorrents(
                bypassCache: true
            )

            existingTorrents = refreshed

            if let torrent = refreshed.first(where: {
                $0.hash?.lowercased() == hash
            }), torrent.files?.isEmpty == false {

                print("ELIXOR: Torrent files are ready")
                return torrent
            }
        }

        throw ElixorPlaybackError.torboxUnavailable
    }

    // MARK: - Video File Selection

    private func selectVideoFile(
        files: [TorBoxFile],
        fileIndex: Int?,
        seasonNumber: Int?,
        episodeNumber: Int?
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

        // Episode requests must never silently fall back to the largest file in a season pack.
        if let seasonNumber, let episodeNumber {
            let season = String(format: "%02d", seasonNumber)
            let episode = String(format: "%02d", episodeNumber)

            // Prefer explicit season/episode notation for conventional TV releases.
            let patterns = [
                #"(?i)(?:s|season\s*)0*"# + season + #"[ ._-]*e(?:p(?:isode)?)?0*"# + episode + #"(?:\D|$)"#,
                #"(?i)\b"# + String(seasonNumber) + #"x0*"# + episode + #"(?:\D|$)"#
            ]

            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let match = videoFiles.first(where: {
                        let range = NSRange($0.displayName.startIndex..., in: $0.displayName)
                        return regex.firstMatch(in: $0.displayName, range: range) != nil
                    }) {
                    print("ELIXOR: Matched requested S\(season)E\(episode) file: \(match.displayName)")
                    ElixorDiagnostics.shared.log("TORBOX_FILE_MATCH requested=S\(season)E\(episode) selected=\(match.displayName)")
                    return match
                }
            }

            // Anime commonly uses absolute numbering: "Naruto Shippuuden 001",
            // "Naruto.Shippuden.E001", or "[001]". Season 1 episode N maps safely
            // to absolute episode N. Later seasons are not guessed because their
            // absolute-number offset depends on the show's TMDB season mapping.
            if seasonNumber == 1 {
                let absoluteEpisodePattern =
                    #"(?i)(?:^|[\s._\-\[\(\{])(?:e|ep|episode)?0*"# +
                    String(episodeNumber) +
                    #"(?:[\s._\-\]\)\}]|$)"#

                // Do not mistake a multi-episode pack named "001-079" for episode 001.
                let rangePattern =
                    #"(?i)(?:^|[\s._\-\[\(\{])(?:e|ep|episode)?0*"# +
                    String(episodeNumber) +
                    #"\s*[-~–]\s*0*\d{1,3}(?:\D|$)"#

                if let absoluteRegex = try? NSRegularExpression(pattern: absoluteEpisodePattern),
                   let rangeRegex = try? NSRegularExpression(pattern: rangePattern),
                   let match = videoFiles.first(where: { file in
                        let name = file.displayName
                        let range = NSRange(name.startIndex..., in: name)
                        return absoluteRegex.firstMatch(in: name, range: range) != nil
                            && rangeRegex.firstMatch(in: name, range: range) == nil
                    }) {
                    print("ELIXOR: Matched anime absolute episode S\(season)E\(episode): \(match.displayName)")
                    ElixorDiagnostics.shared.log("TORBOX_ANIME_ABSOLUTE_MATCH requested=S\(season)E\(episode) selected=\(match.displayName)")
                    return match
                }
            }

            // Never trust a provider's fileIndex against a TorBox file list: those
            // identifiers can refer to different orderings. A multi-file pack must
            // name the requested episode explicitly.
            if videoFiles.count == 1 {
                ElixorDiagnostics.shared.log("TORBOX_SINGLE_FILE_ACCEPT requested=S\(season)E\(episode) selected=\(videoFiles[0].displayName)")
                return videoFiles[0]
            }

            let availableNames = videoFiles.prefix(12).map(\.displayName).joined(separator: " | ")
            print("ELIXOR: No filename match for requested S\(season)E\(episode); rejecting multi-file candidate")
            ElixorDiagnostics.shared.log("TORBOX_FILE_REJECT requested=S\(season)E\(episode) files=\(availableNames)")
            return nil
        }
        if let fileIndex, fileIndex >= 0 {
            if let exactMatch = videoFiles.first(where: { $0.id == fileIndex }) {
                return exactMatch
            }
            if fileIndex < videoFiles.count {
                return videoFiles[fileIndex]
            }
        }

        return videoFiles.max { ($0.size ?? 0) < ($1.size ?? 0) }
    }

    // MARK: - Playback-Aware Source Ranking

    /// Resolution still matters, but codec compatibility matters too.
    /// AV1 hardware decoding is not available on every supported iPhone, so
    /// an AV1 encode should not automatically outrank a slightly lower
    /// resolution H.264 / HEVC source that VideoToolbox can decode efficiently.
    /// AV1 is penalized, never excluded: software decoding remains a fallback.
    private func qualityScore(_ value: String) -> Int {
        let name = value.lowercased()

        let resolutionScore: Int
        if name.contains("2160") || name.contains("4k") {
            resolutionScore = 500
        } else if name.contains("1080") {
            resolutionScore = 400
        } else if name.contains("720") {
            resolutionScore = 300
        } else if name.contains("480") {
            resolutionScore = 200
        } else {
            resolutionScore = 100
        }

        let codecAdjustment: Int
        if name.contains("av1") {
            codecAdjustment = -100
        } else if name.contains("hevc") || name.contains("h265") ||
                    name.contains("h.265") || name.contains("x265") {
            codecAdjustment = 25
        } else if name.contains("h264") || name.contains("h.264") ||
                    name.contains("x264") || name.contains("avc") {
            codecAdjustment = 15
        } else {
            codecAdjustment = 0
        }

        return resolutionScore + codecAdjustment
    }
}
