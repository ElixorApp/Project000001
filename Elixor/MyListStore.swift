import Foundation
import SwiftUI

/// Shared, device-persistent list of titles saved from discovery and detail pages.
final class MyListStore: ObservableObject {
    static let shared = MyListStore()
    private let storageKey = "com.elixor.my-list.v1"

    @Published private(set) var titles: [TMDBTitle]

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([TMDBTitle].self, from: data) {
            titles = saved
        } else {
            titles = []
        }
    }

    func contains(_ title: TMDBTitle) -> Bool {
        titles.contains { $0.id == title.id && $0.mediaType == title.mediaType }
    }

    func toggle(_ title: TMDBTitle) {
        if contains(title) {
            remove(title)
        } else {
            titles.insert(title, at: 0)
            persist()
        }
    }

    func remove(_ title: TMDBTitle) {
        titles.removeAll { $0.id == title.id && $0.mediaType == title.mediaType }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(titles) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
