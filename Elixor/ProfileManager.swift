import Foundation
import Combine

struct ElixorProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// Stores profile metadata only. Provider credentials live separately in Keychain.
final class ProfileManager: ObservableObject {
    static let shared = ProfileManager()

    @Published private(set) var profiles: [ElixorProfile]
    @Published private(set) var activeProfileID: UUID

    let defaultProfileID: UUID

    private let profilesKey = "com.elixor.profiles.v1"
    private let activeProfileKey = "com.elixor.profiles.active.v1"
    private let defaultProfileKey = "com.elixor.profiles.default.v1"

    private let defaults = UserDefaults.standard

    private init() {
        if let data = defaults.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([ElixorProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded

            if let storedDefault = defaults.string(forKey: defaultProfileKey),
               let id = UUID(uuidString: storedDefault),
               decoded.contains(where: { $0.id == id }) {
                defaultProfileID = id
            } else {
                defaultProfileID = decoded[0].id
                defaults.set(defaultProfileID.uuidString, forKey: defaultProfileKey)
            }

            if let storedActive = defaults.string(forKey: activeProfileKey),
               let id = UUID(uuidString: storedActive),
               decoded.contains(where: { $0.id == id }) {
                activeProfileID = id
            } else {
                activeProfileID = defaultProfileID
                defaults.set(activeProfileID.uuidString, forKey: activeProfileKey)
            }
        } else {
            let initial = ElixorProfile(name: "Default")
            profiles = [initial]
            defaultProfileID = initial.id
            activeProfileID = initial.id
            persist()
            defaults.set(defaultProfileID.uuidString, forKey: defaultProfileKey)
            defaults.set(activeProfileID.uuidString, forKey: activeProfileKey)
        }
    }

    var activeProfile: ElixorProfile {
        profiles.first(where: { $0.id == activeProfileID }) ??
            profiles[0]
    }

    @discardableResult
    func createProfile(named rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              !profiles.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            return false
        }

        let profile = ElixorProfile(name: name)
        profiles.append(profile)
        persist()
        selectProfile(profile.id)
        return true
    }

    func selectProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }),
              activeProfileID != id else {
            return
        }

        activeProfileID = id
        defaults.set(id.uuidString, forKey: activeProfileKey)
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: profilesKey)
    }
}
