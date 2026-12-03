import SwiftUI

@main
struct ElixorApp: App {
    init() {
        // Create/load profile metadata before migrating the existing TorBox key.
        _ = ProfileManager.shared
        TorBoxService.shared.migrateLegacyAPIKeyToDefaultProfileIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}
