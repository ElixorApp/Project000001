import Foundation
import Combine

struct ElixorWatchHistoryEntry: Codable, Identifiable {
    var title: TMDBTitle
    var position: Double
    var duration: Double
    var lastPlayedAt: Date
    var profileID: UUID
    var isCompleted: Bool

    var id: String { "\(profileID.uuidString)-\(title.mediaType)-\(title.id)" }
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

    private var loadedProfileID: UUID
    private var lastWriteByTitle: [String: Date] = [:]
    private let defaults = UserDefaults.standard

    private init() {
        loadedProfileID = ProfileManager.shared.activeProfileID
        loadEntries()
    }

    var continueWatching: [ElixorWatchHistoryEntry] {
        entries.filter { !$0.isCompleted && $0.position >= 10 }
            .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    var recentlyWatched: [ElixorWatchHistoryEntry] {
        entries.sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    func syncProfile() {
        let activeID = ProfileManager.shared.activeProfileID
        guard activeID != loadedProfileID else { return }
        loadedProfileID = activeID
        lastWriteByTitle.removeAll()
        loadEntries()
    }

    func resumePosition(for title: TMDBTitle) -> Double {
        syncProfile()
        return entries.first {
            $0.title.id == title.id && $0.title.mediaType == title.mediaType && !$0.isCompleted
        }?.position ?? 0
    }

    func recordProgress(
        for title: TMDBTitle,
        position rawPosition: Double,
        duration rawDuration: Double,
        force: Bool = false
    ) {
        syncProfile()
        guard rawPosition.isFinite, rawDuration.isFinite else { return }

        let position = max(0, rawPosition)
        let duration = max(0, rawDuration)
        // Do not replace a saved resume point with MPV's initial zero before
        // the media has loaded and exposed a real duration.
        guard position >= 10 || duration > 0 else { return }
        let key = "\(title.mediaType)-\(title.id)"
        let now = Date()
        let existingIndex = entries.firstIndex {
            $0.title.id == title.id && $0.title.mediaType == title.mediaType
        }

        guard position >= 10 || existingIndex != nil else { return }
        if !force, let lastWrite = lastWriteByTitle[key],
           now.timeIntervalSince(lastWrite) < 8 {
            return
        }

        let completed = duration > 0 && position >= duration - max(60, duration * 0.03)
        let entry = ElixorWatchHistoryEntry(
            title: title,
            position: completed ? duration : position,
            duration: duration,
            lastPlayedAt: now,
            profileID: loadedProfileID,
            isCompleted: completed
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
