import SwiftUI
import AVKit
import AVFoundation
import UIKit

struct AnimePlayerLaunchContext: Identifiable {
    let id = UUID()
    let item: MediaItem
    let episodes: [SeanimeEpisode]
    let initialEpisodeNumber: Int
    let initialProvider: String
    let initialDub: Bool
    let providers: [SeanimeProvider]
}

struct AnimePlayerView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let context: AnimePlayerLaunchContext

    @State private var episodes: [SeanimeEpisode]
    @State private var currentEpisodeNumber: Int
    @State private var selectedProvider: String
    @State private var isDub: Bool

    @State private var sources: [SeanimeVideoSource] = []
    @State private var selectedSource: SeanimeVideoSource?
    @State private var player: AVPlayer?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var syncedEpisodes: Set<Int> = []
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    init(context: AnimePlayerLaunchContext) {
        self.context = context
        _episodes = State(initialValue: context.episodes)
        _currentEpisodeNumber = State(initialValue: context.initialEpisodeNumber)
        _selectedProvider = State(initialValue: context.initialProvider)
        _isDub = State(initialValue: context.initialDub)
    }

    private var availableEpisodeNumbers: [Int] {
        let nums = episodes.map { $0.number }
        if !nums.isEmpty { return nums }
        return [currentEpisodeNumber]
    }

    private var currentEpisodeIndex: Int? {
        availableEpisodeNumbers.firstIndex(of: currentEpisodeNumber)
    }

    private var hasPreviousEpisode: Bool {
        if let idx = currentEpisodeIndex {
            return idx > 0
        }
        return currentEpisodeNumber > 1
    }

    private var hasNextEpisode: Bool {
        if let idx = currentEpisodeIndex {
            return idx + 1 < availableEpisodeNumbers.count
        }
        if let total = context.item.totalCount {
            return currentEpisodeNumber < total
        }
        return true
    }

    private var currentEpisodeTitle: String? {
        episodes.first(where: { $0.number == currentEpisodeNumber })?.title
    }

    private var loadTriggerKey: String {
        "\(currentEpisodeNumber)|\(selectedProvider)|\(isDub)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topControlsBar

                ZStack {
                    if isLoading {
                        VStack(spacing: 14) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.2)
                            Text("Loading Ep. \(currentEpisodeNumber)...")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    } else if let errorMessage {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.largeTitle)
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                            HStack(spacing: 12) {
                                Button("Retry") {
                                    Task { await loadSources() }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(store.selectedTheme.accentColor)

                                Button("Close") {
                                    cleanupPlayer()
                                    dismiss()
                                }
                                .buttonStyle(.bordered)
                                .tint(.white)
                            }
                        }
                    } else if let player {
                        NativeAVPlayerView(player: player)
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            configureAudioSession()
        }
        .onDisappear {
            cleanupPlayer()
        }
        .task(id: loadTriggerKey) {
            await loadSources()
        }
    }

    // MARK: - Top Controls Bar
    private var topControlsBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    cleanupPlayer()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("Ep. \(currentEpisodeNumber)" + (currentEpisodeTitle.map { " · \($0)" } ?? ""))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    isDub.toggle()
                } label: {
                    Text(isDub ? "DUB" : "SUB")
                        .font(.system(size: 11, weight: .heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isDub ? store.selectedTheme.accentGradient : LinearGradient(colors: [Color.white.opacity(0.18)], startPoint: .top, endPoint: .bottom), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                if !context.providers.isEmpty {
                    Menu {
                        ForEach(context.providers) { prov in
                            Button {
                                selectedProvider = prov.id
                            } label: {
                                Label(
                                    prov.name,
                                    systemImage: selectedProvider == prov.id ? "checkmark" : "play.rectangle"
                                )
                            }
                        }
                    } label: {
                        Image(systemName: "server.rack")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }

                if sources.count > 1 {
                    Menu {
                        ForEach(sources) { src in
                            Button {
                                selectSource(src)
                            } label: {
                                Label(
                                    src.displayLabel,
                                    systemImage: selectedSource?.id == src.id ? "checkmark" : "sparkles.tv"
                                )
                            }
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }
            }

            HStack {
                Button {
                    goToPreviousEpisode()
                } label: {
                    Label("Prev Ep", systemImage: "chevron.left")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(hasPreviousEpisode ? .white : .white.opacity(0.35))
                }
                .disabled(!hasPreviousEpisode)

                Spacer()

                if let src = selectedSource {
                    Text(src.displayLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    goToNextEpisode()
                } label: {
                    HStack(spacing: 4) {
                        Text("Next Ep")
                        Image(systemName: "chevron.right")
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(hasNextEpisode ? .white : .white.opacity(0.35))
                }
                .disabled(!hasNextEpisode)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.88))
    }

    // MARK: - Playback Logic
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func loadSources() async {
        guard let mediaId = context.item.anilistId else {
            isLoading = false
            errorMessage = "Missing AniList ID for this anime."
            return
        }
        guard store.seanimeConfig.isConfigured else {
            isLoading = false
            errorMessage = "Seanime server is not configured in Settings."
            return
        }
        guard !selectedProvider.isEmpty else {
            isLoading = false
            errorMessage = "No Seanime streaming provider selected."
            return
        }

        cleanupPlayer()
        isLoading = true
        errorMessage = nil

        do {
            let result = try await store.seanime.fetchEpisodeSources(
                config: store.seanimeConfig,
                anilistId: mediaId,
                episodeNumber: currentEpisodeNumber,
                provider: selectedProvider,
                dub: isDub
            )
            sources = result.videoSources
            let preferred = result.videoSources.first(where: { ($0.type ?? "").lowercased() == "m3u8" }) ?? result.videoSources.first
            isLoading = false
            if let preferred {
                selectSource(preferred)
            } else {
                errorMessage = "No playable video sources returned."
            }
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    private func selectSource(_ source: SeanimeVideoSource) {
        cleanupPlayer()
        selectedSource = source
        guard let url = URL(string: source.url) else {
            errorMessage = "Invalid stream URL."
            return
        }

        var options: [String: Any] = [:]
        if let headers = source.headers, !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }

        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        let playerItem = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: playerItem)
        attachObservers(to: newPlayer, item: playerItem)
        player = newPlayer
        newPlayer.play()
    }

    private func attachObservers(to avPlayer: AVPlayer, item: AVPlayerItem) {
        let interval = CMTime(seconds: 5, preferredTimescale: 1)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let currentSec = time.seconds
            let durationSec = item.duration.seconds
            guard currentSec.isFinite, durationSec.isFinite, durationSec > 10 else { return }
            if currentSec / durationSec >= 0.85 {
                Task { @MainActor in
                    markCurrentEpisodeComplete()
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in
                markCurrentEpisodeComplete()
            }
        }
    }

    private func cleanupPlayer() {
        if let obs = timeObserver, let p = player {
            p.removeTimeObserver(obs)
        }
        timeObserver = nil
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }

    private func markCurrentEpisodeComplete() {
        guard !syncedEpisodes.contains(currentEpisodeNumber) else { return }
        syncedEpisodes.insert(currentEpisodeNumber)
        let epNum = currentEpisodeNumber
        Task {
            await store.completeAnimeEpisode(item: context.item, episodeNumber: epNum)
        }
    }

    private func goToPreviousEpisode() {
        if let idx = currentEpisodeIndex, idx > 0 {
            currentEpisodeNumber = availableEpisodeNumbers[idx - 1]
        } else if currentEpisodeNumber > 1 {
            currentEpisodeNumber -= 1
        }
    }

    private func goToNextEpisode() {
        if let idx = currentEpisodeIndex, idx + 1 < availableEpisodeNumbers.count {
            currentEpisodeNumber = availableEpisodeNumbers[idx + 1]
        } else {
            currentEpisodeNumber += 1
        }
    }
}

private struct NativeAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
