import SwiftUI
import UIKit

final class ElixorAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == "com.elixor.ios.downloads" else {
            completionHandler()
            return
        }
        ElixorDownloadManager.shared.setBackgroundCompletionHandler(completionHandler)
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        ElixorOrientation.currentMask
    }
}

@main
struct ElixorApp: App {
    @UIApplicationDelegateAdaptor(ElixorAppDelegate.self) private var appDelegate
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
