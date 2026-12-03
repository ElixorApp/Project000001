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
    private let storageKey = "com.elixor.my-list.collections.v2"
    private let legacyStorageKey = "com.elixor.my-list.v1"

    @Published private(set) var lists: [ElixorSavedList]

    var defaultList: ElixorSavedList {
        lists.first ?? ElixorSavedList(name: "My List")
    }

    var titles: [TMDBTitle] { defaultList.titles }

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([ElixorSavedList].self, from: data),
           !saved.isEmpty {
            lists = saved
        } else {
            let legacy = UserDefaults.standard.data(forKey: legacyStorageKey)
                .flatMap { try? JSONDecoder().decode([TMDBTitle].self, from: $0) } ?? []
            lists = [ElixorSavedList(name: "My List", titles: legacy)]
            persist()
        }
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
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
