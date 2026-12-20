import SwiftUI
import UIKit

enum AppConfig {
    // Optional: paste your keys here before building, OR enter them inside Settings in the app.
    static let defaultAniListClientId = ""
    static let defaultTraktClientId = ""
    static let defaultTraktClientSecret = ""
    static let defaultTMDBApiKey = ""

    static let aniListRedirectURI = "koma://auth/anilist"
    static let traktRedirectURI = "koma://auth/trakt"
    static let callbackScheme = "koma"
}

@MainActor
final class OrientationManager: ObservableObject {
    static let shared = OrientationManager()
    nonisolated(unsafe) static var supportedMask: UIInterfaceOrientationMask = .portrait

    @Published var isLandscape = false

    private init() {}

    func lockPortrait() {
        Self.supportedMask = .portrait
        isLandscape = false
        applyGeometry(.portrait)
    }

    func unlockForVideo(preferLandscape: Bool = true) {
        Self.supportedMask = .allButUpsideDown
        isLandscape = preferLandscape
        if preferLandscape {
            applyGeometry(.landscapeRight)
        } else {
            notifyOrientationUpdate()
        }
    }

    func toggleLandscapePortrait() {
        if isLandscape {
            Self.supportedMask = .allButUpsideDown
            isLandscape = false
            applyGeometry(.portrait)
        } else {
            Self.supportedMask = .allButUpsideDown
            isLandscape = true
            applyGeometry(.landscapeRight)
        }
    }

    private func applyGeometry(_ mask: UIInterfaceOrientationMask) {
        notifyOrientationUpdate()
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    private func notifyOrientationUpdate() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}

final class KomaAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationManager.supportedMask
    }
}

@main
struct KomaApp: App {
    @UIApplicationDelegateAdaptor(KomaAppDelegate.self) private var appDelegate
    @StateObject private var store = KomaStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .preferredColorScheme(store.themeMode.colorScheme)
                .task {
                    await store.bootstrap()
                }
        }
    }
}
