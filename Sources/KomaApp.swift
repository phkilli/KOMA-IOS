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
    nonisolated(unsafe) static var supportedMask: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait

    @Published var isLandscape = false

    private init() {}

    func lockPortrait() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Self.supportedMask = .all
            notifyOrientationUpdate()
            return
        }
        Self.supportedMask = .portrait
        isLandscape = false
        applyGeometry(.portrait)
    }

    func unlockForVideo(preferLandscape: Bool = true) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Self.supportedMask = .all
            notifyOrientationUpdate()
            return
        }
        Self.supportedMask = .allButUpsideDown
        isLandscape = preferLandscape
        if preferLandscape {
            applyGeometry(.landscapeRight)
        } else {
            notifyOrientationUpdate()
        }
    }

    func toggleLandscapePortrait() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Self.supportedMask = .all
            isLandscape.toggle()
            applyGeometry(isLandscape ? .landscapeRight : .portrait)
            return
        }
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
    @State private var launchCoordinator = AppLaunchCoordinator()
    @State private var verificationManager = WebVerificationManager.shared
    @State private var heartRateManager = HeartRateSessionManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootTabView()
                    .environmentObject(store)
                    .scaleEffect((launchCoordinator.isSplashVisible && !launchCoordinator.isExiting && !reduceMotion) ? 0.97 : 1.0)
                    .animation(.easeOut(duration: 0.42), value: launchCoordinator.isExiting)
                    .animation(.easeOut(duration: 0.42), value: launchCoordinator.isSplashVisible)

                if launchCoordinator.isSplashVisible {
                    KomaLaunchOverlayView(coordinator: launchCoordinator)
                        .environmentObject(store)
                        .zIndex(10)
                }
            }
            .preferredColorScheme(store.themeMode.colorScheme)
            .sheet(item: $verificationManager.activeRequest) { request in
                WebVerificationSheet(request: request, manager: verificationManager)
            }
            .sheet(item: $heartRateManager.presentedSummary) { summary in
                EpisodeHeartRateGraphView(summary: summary)
            }
            .onOpenURL { url in
                _ = heartRateManager.handleIncomingURL(url)
            }
            .onAppear {
                launchCoordinator.startLaunchSequence(store: store, reduceMotion: reduceMotion)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { await store.autoPullCloudSyncIfNeeded(minInterval: 10) }
                } else if newPhase == .background {
                    Task { await store.pushCloudSyncImmediately() }
                }
            }
        }
    }
}
