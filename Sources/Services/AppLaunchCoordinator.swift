import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class AppLaunchCoordinator {
    var isSplashVisible: Bool
    var isExiting: Bool = false
    var isHomeReady: Bool = false
    var statusMessage: String = "Syncing Library…"
    var progress: Double = 0.08
    var seanimeReachable: Bool? = nil
    var suwayomiReachable: Bool? = nil

    private var hasStarted = false
    private let minimumDisplayTime: TimeInterval = 1.3
    private let maxTimeout: TimeInterval = 4.0

    init() {
        let enabled = UserDefaults.standard.object(forKey: "koma_animated_launch_screen") as? Bool ?? true
        self.isSplashVisible = enabled
    }

    func startLaunchSequence(store: KomaStore, reduceMotion: Bool) {
        guard !hasStarted else { return }
        hasStarted = true

        guard store.animatedLaunchScreenEnabled else {
            isSplashVisible = false
            isHomeReady = true
            progress = 1.0
            statusMessage = "Ready"
            Task {
                await store.bootstrap()
                await store.loadDiscoverIfNeeded()
            }
            return
        }

        let startedAt = Date()

        // 4.0s hard failsafe so offline or poor network never traps the user
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(4.0 * 1_000_000_000))
            guard let self else { return }
            if !self.isHomeReady {
                self.isHomeReady = true
                self.statusMessage = "Ready"
                self.progress = 1.0
                self.dismissSplash(reduceMotion: reduceMotion)
            }
        }

        Task { [weak self] in
            guard let self else { return }

            await MainActor.run {
                self.statusMessage = "Syncing Library…"
                self.progress = 0.18
            }

            // Phase 1: Concurrent startup hydration, feeds, & fast 1.5s server probes
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await store.autoPullCloudSyncIfNeeded()
                }
                group.addTask {
                    await store.loadDubCatalogIfNeeded()
                }
                group.addTask {
                    await store.loadAniListTaxonomyIfNeeded()
                }
                group.addTask {
                    await MainActor.run {
                        self.statusMessage = "Loading Feeds…"
                        self.progress = 0.42
                    }
                    await store.refreshAll()
                }
                group.addTask {
                    await store.loadDiscoverIfNeeded()
                }
                group.addTask { [weak self] in
                    let shouldProbe = await MainActor.run {
                        store.sourceMode.allowsLocalServers && !store.isEffectivelyOffline
                    }
                    guard shouldProbe else { return }
                    let reachable = await Self.probeSuwayomi(config: store.suwayomiConfig)
                    await MainActor.run {
                        self?.suwayomiReachable = reachable
                        store.updateServerReachability(suwayomi: reachable, seanime: nil)
                    }
                }
                group.addTask { [weak self] in
                    let shouldProbe = await MainActor.run {
                        store.sourceMode.allowsLocalServers && !store.isEffectivelyOffline
                    }
                    guard shouldProbe else { return }
                    let reachable = await Self.probeSeanime(config: store.seanimeConfig)
                    await MainActor.run {
                        self?.seanimeReachable = reachable
                        store.updateServerReachability(suwayomi: nil, seanime: reachable)
                    }
                    if reachable {
                        await store.loadSeanimeProvidersIfNeeded()
                    }
                }
            }

            // Recommendations run in background so they don't delay Home reveal
            Task {
                await store.loadRecommendationsIfNeeded()
            }

            // Phase 2: Pre-warm Home backdrop & first-viewport posters into ImageCacheManager
            let prewarmURLs = store.homePrewarmImageURLs()
            if !prewarmURLs.isEmpty && Date().timeIntervalSince(startedAt) < (self.maxTimeout - 0.5) {
                await MainActor.run {
                    self.statusMessage = "Warming Up Backdrops…"
                    self.progress = 0.78
                }
                await self.prewarmImages(urls: prewarmURLs, deadline: startedAt.addingTimeInterval(self.maxTimeout - 0.35))
            }

            await MainActor.run {
                self.statusMessage = "Ready"
                self.progress = 1.0
                self.isHomeReady = true
            }

            let elapsed = Date().timeIntervalSince(startedAt)
            if elapsed < self.minimumDisplayTime {
                let remaining = self.minimumDisplayTime - elapsed
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }

            self.dismissSplash(reduceMotion: reduceMotion)
        }
    }

    private func dismissSplash(reduceMotion: Bool) {
        guard isSplashVisible, !isExiting else { return }
        withAnimation(.easeOut(duration: reduceMotion ? 0.25 : 0.42)) {
            isExiting = true
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: reduceMotion ? 260_000_000 : 440_000_000)
            self?.isSplashVisible = false
        }
    }

    private func prewarmImages(urls: [String], deadline: Date) async {
        await withTaskGroup(of: Void.self) { group in
            for url in urls {
                guard Date() < deadline else { break }
                group.addTask {
                    _ = await ImageCacheManager.shared.loadImage(from: url, maxPixelSize: 1100)
                }
            }
            group.addTask {
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                }
            }
            // Wait for first completion or deadline; cancel remaining if deadline hits
            if Date() >= deadline {
                group.cancelAll()
            } else {
                for await _ in group {
                    if Date() >= deadline {
                        group.cancelAll()
                        break
                    }
                }
            }
        }
    }

    private nonisolated static func probeSuwayomi(config: SuwayomiConfig) async -> Bool {
        guard config.isConfigured,
              let url = URL(string: config.normalizedBaseURL + "/api/graphql") else {
            return false
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 1.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth = config.basicAuthHeader {
            req.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["query": "{ aboutServer { version } }"])

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }

    private nonisolated static func probeSeanime(config: SeanimeConfig) async -> Bool {
        guard config.isConfigured,
              let url = URL(string: config.normalizedBaseURL + "/api/v1/status") else {
            return false
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.5
        let token = config.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }
}
