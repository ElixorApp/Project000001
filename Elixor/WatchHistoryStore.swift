import Foundation
import Combine

struct ElixorRecommendationFeedback: Codable {
    var starts: Int = 0
    var completions: Int = 0
    var earlyExits: Int = 0
    var forwardSkips: Int = 0
    var lastUpdated: Date = .distantPast
}

struct ElixorWatchHistoryEntry: Codable, Identifiable {
    var title: TMDBTitle
    var position: Double
    var duration: Double
    var lastPlayedAt: Date
    var profileID: UUID
    var isCompleted: Bool
    var seasonNumber: Int? = nil
    var episodeNumber: Int? = nil
    var episodeName: String? = nil

    var isEpisode: Bool { seasonNumber != nil && episodeNumber != nil }
    var episodeCode: String? {
        guard let seasonNumber, let episodeNumber else { return nil }
        return "S\(String(format: "%02d", seasonNumber))E\(String(format: "%02d", episodeNumber))"
    }
    var id: String {
        let base = "\(profileID.uuidString)-\(title.mediaType)-\(title.id)"
        return isEpisode ? "\(base)-\(seasonNumber ?? 0)-\(episodeNumber ?? 0)" : base
    }
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }
    var resumePosition: Double { isCompleted ? 0 : position }
}

/// Profile-scoped playback history. Progress is throttled so MPV's frequent
/// time-position updates do not cause constant UserDefaults writes.
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()

    @Published private(set) var entries: [ElixorWatchHistoryEntry] = []
    @Published private(set) var feedbackRevision = 0

    private var feedbackByTitle: [String: ElixorRecommendationFeedback] = [:]
    private var loadedProfileID: UUID
    private var lastWriteByTitle: [String: Date] = [:]
    private let defaults = UserDefaults.standard

    private init() {
        loadedProfileID = ProfileManager.shared.activeProfileID
        loadEntries()
        loadFeedback()
    }

    var continueWatching: [ElixorWatchHistoryEntry] {
        // Show one resume card per movie/show. For TV, keep only the most
        // recently watched episode so a series never fills the row with episodes.
        var latestByTitle: [String: ElixorWatchHistoryEntry] = [:]
        for entry in entries.sorted(by: { $0.lastPlayedAt > $1.lastPlayedAt }) {
            let key = "\(entry.profileID.uuidString)-\(entry.title.mediaType)-\(entry.title.id)"
            if latestByTitle[key] == nil {
                latestByTitle[key] = entry
            }
        }
        return latestByTitle.values
            // Episode starts are recorded as soon as a playable stream is selected.
            // Keep a new episode visible even before it reaches the 10-second progress threshold.
            .filter { !$0.isCompleted && ($0.position >= 10 || $0.isEpisode) }
            .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    var recentlyWatched: [ElixorWatchHistoryEntry] {
        entries.sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    private func feedbackKey(for title: TMDBTitle) -> String {
        "\(title.mediaType)-\(title.id)"
    }

    func recommendationWeight(for title: TMDBTitle) -> Double {
        let value = feedbackByTitle[feedbackKey(for: title)] ?? ElixorRecommendationFeedback()
        let starts = min(value.starts, 5)
        let raw = 0.75 + Double(starts) * 0.15
            + Double(value.completions) * 0.9
            - Double(value.earlyExits) * 0.65
            - Double(value.forwardSkips) * 0.05
        return min(4.0, max(0.25, raw))
    }

    private func updateFeedback(for title: TMDBTitle, _ update: (inout ElixorRecommendationFeedback) -> Void) {
        var value = feedbackByTitle[feedbackKey(for: title)] ?? ElixorRecommendationFeedback()
        update(&value)
        value.lastUpdated = Date()
        feedbackByTitle[feedbackKey(for: title)] = value
        persistFeedback()
        feedbackRevision &+= 1
    }

    private var feedbackStorageKey: String {
        "com.elixor.recommendation-feedback.v1.\(loadedProfileID.uuidString)"
    }

    private func loadFeedback() {
        guard let data = defaults.data(forKey: feedbackStorageKey),
              let saved = try? JSONDecoder().decode([String: ElixorRecommendationFeedback].self, from: data) else {
            feedbackByTitle = [:]
            feedbackRevision &+= 1
            return
        }
        feedbackByTitle = saved
        feedbackRevision &+= 1
    }

    private func persistFeedback() {
        guard let data = try? JSONEncoder().encode(feedbackByTitle) else { return }
        defaults.set(data, forKey: feedbackStorageKey)
    }

    func recordMoviePlaybackStarted(for title: TMDBTitle) {
        syncProfile()
        let existingIndex = entries.firstIndex {
            $0.title.id == title.id &&
            $0.title.mediaType == title.mediaType &&
            !$0.isEpisode
        }
        let existing = existingIndex.map { entries[$0] }
        let now = Date()

        // Record the viewing event immediately, not only after the first
        // progress checkpoint. This makes recommendation seeds react to every
        // movie playback, including repeat watches of an existing title.
        updateFeedback(for: title) { $0.starts += 1 }
        let entry = ElixorWatchHistoryEntry(
            title: title,
            position: existing?.isCompleted == true ? 0 : (existing?.position ?? 0),
            duration: existing?.duration ?? 0,
            lastPlayedAt: now,
            profileID: loadedProfileID,
            isCompleted: false
        )

        if let existingIndex {
            entries[existingIndex] = entry
        } else {
            entries.insert(entry, at: 0)
        }
        entries.sort { $0.lastPlayedAt > $1.lastPlayedAt }
        if entries.count > 100 { entries = Array(entries.prefix(100)) }
        persistEntries()
    }

    func recordEarlyExit(for title: TMDBTitle) {
        syncProfile()
        updateFeedback(for: title) { $0.earlyExits += 1 }
    }

    func recordForwardSkip(for title: TMDBTitle) {
        syncProfile()
        updateFeedback(for: title) { $0.forwardSkips += 1 }
    }

    /// Records a TV episode as started once a playable stream has actually been selected.
    /// This prevents a completed previous episode from hiding the show in Continue Watching
    /// while the new episode is still below the normal progress-save threshold.
    func recordPlaybackStarted(
        for title: TMDBTitle,
        seasonNumber: Int,
        episodeNumber: Int,
        episodeName: String? = nil
    ) {
        syncProfile()
        let existingIndex = entries.firstIndex {
            $0.title.id == title.id && $0.title.mediaType == title.mediaType &&
            $0.seasonNumber == seasonNumber && $0.episodeNumber == episodeNumber
        }
        let existing = existingIndex.map { entries[$0] }
        let now = Date()
        updateFeedback(for: title) { $0.starts += 1 }
        let entry = ElixorWatchHistoryEntry(
            title: title,
            position: existing?.isCompleted == true ? 0 : (existing?.position ?? 0),
            duration: existing?.duration ?? 0,
            lastPlayedAt: now,
            profileID: loadedProfileID,
            isCompleted: false,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeName: episodeName ?? existing?.episodeName
        )
        if let existingIndex {
            entries[existingIndex] = entry
        } else {
            entries.insert(entry, at: 0)
        }
        entries.sort { $0.lastPlayedAt > $1.lastPlayedAt }
        if entries.count > 100 { entries = Array(entries.prefix(100)) }
        persistEntries()
    }

    func syncProfile() {
        let activeID = ProfileManager.shared.activeProfileID
        guard activeID != loadedProfileID else { return }
        loadedProfileID = activeID
        lastWriteByTitle.removeAll()
        loadEntries()
        loadFeedback()
    }

    func resumePosition(for title: TMDBTitle, seasonNumber: Int? = nil, episodeNumber: Int? = nil) -> Double {
        syncProfile()
        return entries.first {
            $0.title.id == title.id &&
            $0.title.mediaType == title.mediaType &&
            $0.seasonNumber == seasonNumber &&
            $0.episodeNumber == episodeNumber &&
            !$0.isCompleted
        }?.position ?? 0
    }

    func recordProgress(
        for title: TMDBTitle,
        position rawPosition: Double,
        duration rawDuration: Double,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        episodeName: String? = nil,
        force: Bool = false
    ) {
        syncProfile()
        guard rawPosition.isFinite, rawDuration.isFinite else { return }

        let position = max(0, rawPosition)
        let duration = max(0, rawDuration)
        // Do not replace a saved resume point with MPV's initial zero before
        // the media has loaded and exposed a real duration.
        guard position >= 10 || duration > 0 else { return }
        let key = "\(title.mediaType)-\(title.id)-\(seasonNumber ?? 0)-\(episodeNumber ?? 0)"
        let now = Date()
        let existingIndex = entries.firstIndex {
            $0.title.id == title.id && $0.title.mediaType == title.mediaType &&
            $0.seasonNumber == seasonNumber && $0.episodeNumber == episodeNumber
        }

        guard position >= 10 || existingIndex != nil else { return }
        // A seek to the end is an explicit completion signal. Never let the
        // routine 8-second progress-write throttle discard that state change.
        let completed = duration > 0 && position >= duration - max(60, duration * 0.03)
        if !force && !completed, let lastWrite = lastWriteByTitle[key],
           now.timeIntervalSince(lastWrite) < 8 {
            return
        }
        let wasCompleted = existingIndex.map { entries[$0].isCompleted } ?? false
        if completed && !wasCompleted {
            updateFeedback(for: title) { $0.completions += 1 }
        }
        let entry = ElixorWatchHistoryEntry(
            title: title,
            position: completed ? duration : position,
            duration: duration,
            lastPlayedAt: now,
            profileID: loadedProfileID,
            isCompleted: completed,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeName: episodeName
        )

        if let existingIndex {
            entries[existingIndex] = entry
        } else {
            entries.insert(entry, at: 0)
        }

        entries.sort { $0.lastPlayedAt > $1.lastPlayedAt }
        if entries.count > 100 { entries = Array(entries.prefix(100)) }
        lastWriteByTitle[key] = now
        persistEntries()
    }

    func remove(_ entry: ElixorWatchHistoryEntry) {
        syncProfile()
        entries.removeAll { $0.id == entry.id }
        persistEntries()
    }

    func clearHistory() {
        syncProfile()
        entries.removeAll()
        persistEntries()
    }

    private var storageKey: String {
        "com.elixor.watch-history.v1.\(loadedProfileID.uuidString)"
    }

    private func loadEntries() {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([ElixorWatchHistoryEntry].self, from: data) else {
            entries = []
            return
        }
        entries = saved.sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    private func persistEntries() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
