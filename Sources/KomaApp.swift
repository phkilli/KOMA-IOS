import SwiftUI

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

@main
struct KomaApp: App {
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
