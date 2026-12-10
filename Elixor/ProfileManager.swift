import Foundation
import Combine

struct ElixorProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var avatarData: Data?

    init(id: UUID = UUID(), name: String, avatarData: Data? = nil) {
        self.id = id
        self.name = name
        self.avatarData = avatarData
    }
}

/// Stores profile metadata only. Provider credentials live separately in Keychain.
final class ProfileManager: ObservableObject {
    static let shared = ProfileManager()

    @Published private(set) var profiles: [ElixorProfile]
    @Published private(set) var activeProfileID: UUID
    private(set) var defaultProfileID: UUID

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
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    @discardableResult
    func createProfile(named rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(name), !profiles.contains(where: {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) else { return false }

        let profile = ElixorProfile(name: name)
        profiles.append(profile)
        persist()
        selectProfile(profile.id)
        return true
    }

    @discardableResult
    func renameProfile(_ id: UUID, to rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(name),
              !profiles.contains(where: {
                  $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame
              }),
              let index = profiles.firstIndex(where: { $0.id == id }) else {
            return false
        }
        profiles[index].name = name
        persist()
        return true
    }

    @discardableResult
    func deleteProfile(_ id: UUID) -> Bool {
        guard profiles.count > 1,
              profiles.contains(where: { $0.id == id }) else { return false }

        let wasActive = activeProfileID == id
        profiles.removeAll { $0.id == id }

        if defaultProfileID == id {
            defaultProfileID = profiles[0].id
            defaults.set(defaultProfileID.uuidString, forKey: defaultProfileKey)
        }
        if wasActive {
            activeProfileID = defaultProfileID
            defaults.set(activeProfileID.uuidString, forKey: activeProfileKey)
        }

        TorBoxService.shared.deleteAPIKey(for: id)
        persist()
        return true
    }

    func updateAvatar(_ data: Data?, for id: UUID) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].avatarData = data
        persist()
    }

    func selectProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }), activeProfileID != id else { return }
        activeProfileID = id
        defaults.set(id.uuidString, forKey: activeProfileKey)
    }

    private func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 24
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: profilesKey)
    }
}
