import SwiftUI
import UIKit

@MainActor
enum ElixorOrientation {
    static func set(_ orientation: UIInterfaceOrientationMask) {
        ElixorAppDelegate.orientationLock = orientation
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
            print("Elixor orientation update failed: \(error.localizedDescription)")
        }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

final class ElixorAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}

@main
struct ElixorApp: App {
    @UIApplicationDelegateAdaptor(ElixorAppDelegate.self) private var appDelegate
    init() {
        _ = ProfileManager.shared
        TorBoxService.shared.migrateLegacyAPIKeyToDefaultProfileIfNeeded()
    }
    var body: some Scene {
        WindowGroup {
            ContentView().preferredColorScheme(.dark)
        }
    }
}
