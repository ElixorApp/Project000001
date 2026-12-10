import Foundation
import SwiftUI

struct ElixorSavedList: Codable, Identifiable {
    var id: UUID
    var name: String
    var titles: [TMDBTitle]

    init(id: UUID = UUID(), name: String, titles: [TMDBTitle] = []) {
        self.id = id
        self.name = name
        self.titles = titles
    }
}

/// Shared, device-persistent named collections. The original My List is retained
/// and legacy saved titles are migrated into it on first launch.\n/// Each list owns its own title collection, so deleting one never affects another.
final class MyListStore: ObservableObject {
    static let shared = MyListStore()
    private let storageKeyPrefix = "com.elixor.my-list.collections.v2"
    private let legacyStorageKey = "com.elixor.my-list.v1"
    private let unscopedCollectionsKey = "com.elixor.my-list.collections.v2"
    private var loadedProfileID: UUID

    @Published private(set) var lists: [ElixorSavedList]

    var defaultList: ElixorSavedList {
        lists.first ?? ElixorSavedList(name: "My List")
    }

    var titles: [TMDBTitle] { defaultList.titles }

    private init() {
        let profiles = ProfileManager.shared
        loadedProfileID = profiles.defaultProfileID
        lists = [ElixorSavedList(name: "My List")]
        loadLists(for: loadedProfileID, migrateLegacy: true)
        syncProfile()
    }

    /// Keep saved collections private to the selected Elixor profile.
    /// Existing unscoped collections are migrated once to the original default profile.
    func syncProfile() {
        let activeID = ProfileManager.shared.activeProfileID
        guard activeID != loadedProfileID else { return }
        loadedProfileID = activeID
        loadLists(for: activeID, migrateLegacy: false)
    }

    private func storageKey(for profileID: UUID) -> String {
        "\(storageKeyPrefix).\(profileID.uuidString)"
    }

    private func loadLists(for profileID: UUID, migrateLegacy: Bool) {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: storageKey(for: profileID)),
           let saved = try? JSONDecoder().decode([ElixorSavedList].self, from: data),
           !saved.isEmpty {
            lists = saved
            return
        }

        var migratedLists: [ElixorSavedList]?
        if migrateLegacy, profileID == ProfileManager.shared.defaultProfileID {
            if let data = defaults.data(forKey: unscopedCollectionsKey),
               let saved = try? JSONDecoder().decode([ElixorSavedList].self, from: data),
               !saved.isEmpty {
                migratedLists = saved
            } else if let data = defaults.data(forKey: legacyStorageKey),
                      let saved = try? JSONDecoder().decode([TMDBTitle].self, from: data) {
                migratedLists = [ElixorSavedList(name: "My List", titles: saved)]
            }
        }

        lists = migratedLists ?? [ElixorSavedList(name: "My List")]
        persist()
    }

    func contains(_ title: TMDBTitle) -> Bool {
        contains(title, in: defaultList.id)
    }

    func contains(_ title: TMDBTitle, in listID: UUID) -> Bool {
        lists.first(where: { $0.id == listID })?.titles.contains {
            $0.id == title.id && $0.mediaType == title.mediaType
        } ?? false
    }

    func createList(named name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 32,
              !lists.contains(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else {
            return false
        }
        lists.append(ElixorSavedList(name: clean))
        persist()
        return true
    }

    func renameList(_ id: UUID, to name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 32,
              !lists.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }),
              let index = lists.firstIndex(where: { $0.id == id }) else { return false }
        lists[index].name = clean
        persist()
        return true
    }

    func deleteList(_ id: UUID) {
        guard lists.count > 1, let index = lists.firstIndex(where: { $0.id == id }) else { return }
        lists.remove(at: index)
        persist()
    }

    func toggle(_ title: TMDBTitle) {
        if contains(title) { remove(title, from: defaultList.id) }
        else { add(title, to: defaultList.id) }
    }

    func add(_ title: TMDBTitle, to listID: UUID) {
        guard let index = lists.firstIndex(where: { $0.id == listID }) else { return }
        guard !lists[index].titles.contains(where: { $0.id == title.id && $0.mediaType == title.mediaType }) else { return }
        lists[index].titles.insert(title, at: 0)
        persist()
    }

    func remove(_ title: TMDBTitle, from listID: UUID) {
        guard let index = lists.firstIndex(where: { $0.id == listID }) else { return }
        lists[index].titles.removeAll { $0.id == title.id && $0.mediaType == title.mediaType }
        persist()
    }

    func remove(_ title: TMDBTitle) {
        remove(title, from: defaultList.id)
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(lists) else { return }
        UserDefaults.standard.set(data, forKey: storageKey(for: loadedProfileID))
    }
}
