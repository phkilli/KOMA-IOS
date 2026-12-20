import SwiftUI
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

private let crunchyOrange = Color(red: 0.957, green: 0.459, blue: 0.129)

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
    @State private var isPlaying = false
    @State private var isBuffering = true
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var bufferedTime: Double = 0
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0

    @State private var showHUD = true
    @State private var hudHideTask: Task<Void, Never>?
    @State private var useFillGravity = false
    @State private var playbackRate: Float = 1.0
    @State private var showSettingsSheet = false

    @State private var skipOverlayText: String?
    @State private var skipOverlayTask: Task<Void, Never>?

    @State private var subtitles: [SeanimeSubtitle] = []
    @State private var selectedSubtitleId: String = "off"
    @State private var subtitleCues: [SubtitleCue] = []

    @State private var showUpNext = false
    @State private var upNextDismissed = false
    @State private var upNextCountdown = 5
    @State private var upNextTimerTask: Task<Void, Never>?

    @State private var syncedEpisodes: Set<Int> = []
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var rateObservation: NSKeyValueObservation?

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

    private var nextEpisodeNumberValue: Int {
        if let idx = currentEpisodeIndex, idx + 1 < availableEpisodeNumbers.count {
            return availableEpisodeNumbers[idx + 1]
        }
        return currentEpisodeNumber + 1
    }

    private var currentEpisodeTitle: String? {
        episodes.first(where: { $0.number == currentEpisodeNumber })?.title
    }

    private var activeSubtitleText: String? {
        guard selectedSubtitleId != "off", !subtitleCues.isEmpty else { return nil }
        let t = isScrubbing ? scrubTime : currentTime
        return subtitleCues.first(where: { t >= $0.start && t <= $0.end })?.text
    }

    private var loadTriggerKey: String {
        "\(currentEpisodeNumber)|\(selectedProvider)|\(isDub)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player, !isLoading, errorMessage == nil {
                PlayerLayerView(
                    player: player,
                    videoGravity: useFillGravity ? .resizeAspectFill : .resizeAspect
                )
                .ignoresSafeArea()
            }

            // Gesture Layer (Single Tap HUD Toggle + Double Tap Left/Right Seek)
            if !isLoading && errorMessage == nil {
                gestureOverlay
            }

            // Active Subtitle Overlay
            if let subText = activeSubtitleText, !isLoading && errorMessage == nil {
                VStack {
                    Spacer()
                    Text(subText)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black, radius: 3, x: 0, y: 1)
                        .padding(.horizontal, 24)
                        .padding(.bottom, showHUD ? 128 : 28)
                }
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.2), value: showHUD)
            }

            // Double-Tap Seek Indicator
            if let skipOverlayText {
                Text(skipOverlayText)
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().strokeBorder(crunchyOrange, lineWidth: 1.5))
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            // Loading / Buffering / Error State
            if isLoading {
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(crunchyOrange)
                        .scaleEffect(1.3)
                    Text("Loading Ep. \(currentEpisodeNumber) (\(isDub ? "Dub" : "Sub"))...")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            } else if let errorMessage {
                errorStateView(errorMessage)
            } else if isBuffering {
                ProgressView()
                    .tint(crunchyOrange)
                    .scaleEffect(1.25)
                    .allowsHitTesting(false)
            }

            // Crunchyroll-Style HUD
            if showHUD && !isLoading && errorMessage == nil {
                crunchyrollHUD
                    .transition(.opacity)
            }

            // Up Next Auto-Play Card
            if showUpNext && hasNextEpisode && !isLoading && errorMessage == nil {
                upNextCard
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .statusBarHidden(!showHUD)
        .environment(\.colorScheme, .dark)
        .onAppear {
            configureAudioSession()
            resetHUDTimer()
        }
        .onDisappear {
            hudHideTask?.cancel()
            upNextTimerTask?.cancel()
            skipOverlayTask?.cancel()
            cleanupPlayer()
        }
        .task(id: loadTriggerKey) {
            await loadSources()
        }
        .sheet(isPresented: $showSettingsSheet) {
            PlayerSettingsSheet(
                isDub: $isDub,
                selectedProvider: $selectedProvider,
                providers: context.providers.isEmpty ? store.seanimeProviders : context.providers,
                sources: sources,
                selectedSource: selectedSource,
                playbackRate: $playbackRate,
                subtitles: subtitles,
                selectedSubtitleId: $selectedSubtitleId,
                onSelectSource: { src in
                    selectSource(src)
                },
                onSelectRate: { newRate in
                    playbackRate = newRate
                    if isPlaying {
                        player?.rate = newRate
                    }
                },
                onSelectSubtitle: { subId in
                    selectedSubtitleId = subId
                    Task { await loadSelectedSubtitle() }
                }
            )
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Gesture Overlay
    private var gestureOverlay: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: geo.size.width * 0.30)
                    .onTapGesture(count: 2) {
                        seekBy(-10)
                    }
                    .onTapGesture {
                        toggleHUD()
                    }

                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: geo.size.width * 0.40)
                    .onTapGesture {
                        toggleHUD()
                    }

                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: geo.size.width * 0.30)
                    .onTapGesture(count: 2) {
                        seekBy(10)
                    }
                    .onTapGesture {
                        toggleHUD()
                    }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Crunchyroll HUD
    private var crunchyrollHUD: some View {
        VStack(spacing: 0) {
            // Top Bar
            HStack(spacing: 12) {
                Button {
                    cleanupPlayer()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text("E\(currentEpisodeNumber)" + (currentEpisodeTitle.map { " • \($0)" } ?? ""))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)

                        Text(isDub ? "DUB" : "SUB")
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(crunchyOrange, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }

                Spacer()

                // External Player Menu
                Menu {
                    Button {
                        openCurrentInExternal(.vlc)
                    } label: {
                        Label("Open in VLC", systemImage: "play.circle")
                    }
                    Button {
                        openCurrentInExternal(.infuse)
                    } label: {
                        Label("Open in Infuse", systemImage: "film")
                    }
                    Button {
                        openCurrentInExternal(.outplayer)
                    } label: {
                        Label("Open in Outplayer", systemImage: "play.tv")
                    }
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .foregroundStyle(.white)
                }

                Button {
                    hudHideTask?.cancel()
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 18)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.78), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .top)
            )

            Spacer()

            // Center Controls
            HStack(spacing: 42) {
                Button {
                    seekBy(-10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 28, weight: .semibold))
                        .frame(width: 56, height: 56)
                        .background(Color.black.opacity(0.42), in: Circle())
                        .foregroundStyle(.white)
                }

                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 34, weight: .bold))
                        .frame(width: 74, height: 74)
                        .background(crunchyOrange.opacity(0.95), in: Circle())
                        .foregroundStyle(.white)
                        .shadow(color: crunchyOrange.opacity(0.45), radius: 14, x: 0, y: 4)
                }

                Button {
                    seekBy(10)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 28, weight: .semibold))
                        .frame(width: 56, height: 56)
                        .background(Color.black.opacity(0.42), in: Circle())
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            // Bottom Bar
            VStack(spacing: 10) {
                HStack {
                    Spacer()
                    Button {
                        seekBy(85, label: "Skip Intro +85s")
                    } label: {
                        HStack(spacing: 5) {
                            Text("Skip Intro")
                            Image(systemName: "forward.end.fill")
                                .font(.caption2)
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .overlay(Capsule().strokeBorder(crunchyOrange, lineWidth: 1.2))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                // Custom Crunchyroll Orange Scrub Bar
                timelineSlider

                HStack(spacing: 12) {
                    Text("\(formatTime(isScrubbing ? scrubTime : currentTime)) / \(formatTime(duration))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))

                    Spacer()

                    Button {
                        goToPreviousEpisode()
                    } label: {
                        Label("Prev", systemImage: "backward.end.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.14), in: Capsule())
                            .foregroundStyle(hasPreviousEpisode ? .white : .white.opacity(0.35))
                    }
                    .disabled(!hasPreviousEpisode)

                    Button {
                        goToNextEpisode()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Next")
                            Image(systemName: "forward.end.fill")
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .foregroundStyle(hasNextEpisode ? .white : .white.opacity(0.35))
                    }
                    .disabled(!hasNextEpisode)

                    Button {
                        useFillGravity.toggle()
                        resetHUDTimer()
                    } label: {
                        Image(systemName: useFillGravity ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.14), in: Circle())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .padding(.top, 20)
            .background(
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.84)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .bottom)
            )
        }
    }

    private var timelineSlider: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let safeDuration = max(duration, 1)
            let activeTime = isScrubbing ? scrubTime : currentTime
            let progressRatio = min(max(activeTime / safeDuration, 0), 1)
            let bufferedRatio = min(max(bufferedTime / safeDuration, 0), 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(height: isScrubbing ? 7 : 4)

                Capsule()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: width * bufferedRatio, height: isScrubbing ? 7 : 4)

                Capsule()
                    .fill(crunchyOrange)
                    .frame(width: width * progressRatio, height: isScrubbing ? 7 : 4)

                Circle()
                    .fill(crunchyOrange)
                    .frame(width: isScrubbing ? 18 : 13, height: isScrubbing ? 18 : 13)
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .offset(x: max(0, min(width - 14, width * progressRatio - 7)))
            }
            .frame(height: 26)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isScrubbing = true
                        hudHideTask?.cancel()
                        let ratio = min(max(value.location.x / width, 0), 1)
                        scrubTime = ratio * safeDuration
                    }
                    .onEnded { value in
                        let ratio = min(max(value.location.x / width, 0), 1)
                        let target = ratio * safeDuration
                        isScrubbing = false
                        seekTo(seconds: target)
                        resetHUDTimer()
                    }
            )
        }
        .frame(height: 26)
    }

    // MARK: - Up Next Card
    private var upNextCard: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    Text("UP NEXT IN \(upNextCountdown)s")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(crunchyOrange)

                    Text("Episode \(nextEpisodeNumberValue)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)

                    HStack(spacing: 10) {
                        Button("Cancel") {
                            upNextTimerTask?.cancel()
                            withAnimation {
                                upNextDismissed = true
                                showUpNext = false
                            }
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(.white)

                        Button("Play Now") {
                            upNextTimerTask?.cancel()
                            goToNextEpisode()
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(crunchyOrange, in: Capsule())
                        .foregroundStyle(.white)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(crunchyOrange.opacity(0.65), lineWidth: 1.2)
                )
                .padding(.trailing, 16)
                .padding(.bottom, showHUD ? 140 : 28)
            }
        }
    }

    private func errorStateView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(crunchyOrange)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 12) {
                Button("Retry") {
                    Task { await loadSources() }
                }
                .buttonStyle(.borderedProminent)
                .tint(crunchyOrange)

                if isDub {
                    Button("Switch to Sub") {
                        isDub = false
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }

                Button("Close") {
                    cleanupPlayer()
                    dismiss()
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
        }
    }

    // MARK: - Playback & Loading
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

        cleanupPlayer()
        isLoading = true
        isBuffering = true
        errorMessage = nil
        showUpNext = false
        upNextDismissed = false
        upNextTimerTask?.cancel()
        subtitleCues = []

        await store.loadSeanimeProvidersIfNeeded()
        let allProviders = context.providers.isEmpty ? store.seanimeProviders : context.providers

        do {
            let resolved = try await store.seanime.fetchSourcesWithFallback(
                config: store.seanimeConfig,
                anilistId: mediaId,
                episodeNumber: currentEpisodeNumber,
                preferredProvider: selectedProvider,
                allProviders: allProviders,
                dub: isDub
            )

            episodes = resolved.episodes
            if selectedProvider != resolved.providerId {
                selectedProvider = resolved.providerId
                store.showToast("Using \(resolved.providerName) for \(isDub ? "Dub" : "Sub")")
            }

            sources = resolved.sources.videoSources
            let preferred = store.seanime.preferredVideoSource(from: sources, dub: isDub)
            isLoading = false

            if let preferred {
                selectSource(preferred)
            } else {
                errorMessage = "No playable video sources returned."
            }
        } catch {
            isLoading = false
            isBuffering = false
            errorMessage = error.localizedDescription
        }
    }

    private func selectSource(_ source: SeanimeVideoSource) {
        cleanupPlayer()
        selectedSource = source
        subtitles = source.subtitles ?? []

        if isDub {
            selectedSubtitleId = "off"
            subtitleCues = []
        } else if let eng = subtitles.first(where: { $0.language.lowercased().contains("english") })
                    ?? subtitles.first(where: { $0.isDefault == true })
                    ?? subtitles.first {
            selectedSubtitleId = eng.id
            Task { await loadSelectedSubtitle() }
        } else {
            selectedSubtitleId = "off"
            subtitleCues = []
        }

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
        newPlayer.rate = playbackRate
        isPlaying = true
        resetHUDTimer()
    }

    private func attachObservers(to avPlayer: AVPlayer, item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.new]) { observedItem, _ in
            Task { @MainActor in
                switch observedItem.status {
                case .readyToPlay:
                    isBuffering = false
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        duration = dur
                    }
                case .failed:
                    isBuffering = false
                    errorMessage = observedItem.error?.localizedDescription ?? "Stream playback failed."
                default:
                    break
                }
            }
        }

        rateObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { observedPlayer, _ in
            Task { @MainActor in
                isBuffering = observedPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate
                isPlaying = observedPlayer.timeControlStatus == .playing || observedPlayer.rate > 0
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 2)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            Task { @MainActor in
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    currentTime = sec
                }
                let dur = item.duration.seconds
                if dur.isFinite && dur > 0 {
                    duration = dur
                }
                if let range = item.loadedTimeRanges.first?.timeRangeValue {
                    let bufEnd = range.start.seconds + range.duration.seconds
                    if bufEnd.isFinite {
                        bufferedTime = bufEnd
                    }
                }
                if duration > 10 && (currentTime / duration) >= 0.85 {
                    markCurrentEpisodeComplete()
                }
                if duration > 30 && (duration - currentTime) <= 30 && hasNextEpisode && !upNextDismissed && !showUpNext {
                    triggerUpNextCountdown()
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
                if hasNextEpisode && !upNextDismissed {
                    triggerUpNextCountdown()
                }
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
        statusObservation?.invalidate()
        statusObservation = nil
        rateObservation?.invalidate()
        rateObservation = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            player.rate = playbackRate
            isPlaying = true
        }
        resetHUDTimer()
    }

    private func seekBy(_ delta: Double, label: String? = nil) {
        let target = max(0, min(max(duration, currentTime + delta), currentTime + delta))
        seekTo(seconds: target)
        showSkipIndicator(label ?? (delta > 0 ? "+\(Int(delta))s" : "\(Int(delta))s"))
        resetHUDTimer()
    }

    private func seekTo(seconds: Double) {
        let cm = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
    }

    private func toggleHUD() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showHUD.toggle()
        }
        if showHUD {
            resetHUDTimer()
        } else {
            hudHideTask?.cancel()
        }
    }

    private func resetHUDTimer() {
        hudHideTask?.cancel()
        hudHideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            if isPlaying && !isScrubbing && !showSettingsSheet {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showHUD = false
                }
            }
        }
    }

    private func showSkipIndicator(_ text: String) {
        skipOverlayTask?.cancel()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
            skipOverlayText = text
        }
        skipOverlayTask = Task {
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                skipOverlayText = nil
            }
        }
    }

    private func triggerUpNextCountdown() {
        guard !showUpNext else { return }
        upNextCountdown = 5
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            showUpNext = true
        }
        upNextTimerTask?.cancel()
        upNextTimerTask = Task {
            while upNextCountdown > 1 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                upNextCountdown -= 1
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            goToNextEpisode()
        }
    }

    private func loadSelectedSubtitle() async {
        guard selectedSubtitleId != "off",
              let track = subtitles.first(where: { $0.id == selectedSubtitleId }),
              let url = URL(string: track.url) else {
            subtitleCues = []
            return
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        if let headers = selectedSource?.headers {
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            subtitleCues = []
            return
        }

        subtitleCues = SubtitleParser.parse(raw: raw, urlString: track.url)
    }

    private func openCurrentInExternal(_ target: AnimePlayerPreference) {
        guard let source = selectedSource,
              let proxied = store.seanime.proxiedStreamURL(config: store.seanimeConfig, source: source) else {
            store.showToast("Stream is not ready yet.")
            return
        }

        let subURL: URL? = {
            guard !isDub else { return nil }
            if selectedSubtitleId != "off", let chosen = subtitles.first(where: { $0.id == selectedSubtitleId }) {
                return URL(string: chosen.url)
            }
            return subtitles.first.flatMap { URL(string: $0.url) }
        }()

        let opened = ExternalPlayerLauncher.open(
            player: target,
            streamURL: proxied.url,
            subtitleURL: subURL,
            isDub: isDub
        )
        if opened {
            store.pendingExternalMark = ExternalPlaybackPendingMark(
                item: context.item,
                episodeNumber: currentEpisodeNumber,
                playerName: target.rawValue
            )
            cleanupPlayer()
            dismiss()
        } else {
            store.showToast("Couldn't open \(target.rawValue). Make sure it is installed.")
        }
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
        upNextTimerTask?.cancel()
        showUpNext = false
        if let idx = currentEpisodeIndex, idx + 1 < availableEpisodeNumbers.count {
            currentEpisodeNumber = availableEpisodeNumbers[idx + 1]
        } else {
            currentEpisodeNumber += 1
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - AVPlayerLayer Surface
private final class PlayerSurfaceUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> PlayerSurfaceUIView {
        let view = PlayerSurfaceUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
    }
}

// MARK: - In-Player Settings Sheet
private struct PlayerSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var isDub: Bool
    @Binding var selectedProvider: String
    let providers: [SeanimeProvider]
    let sources: [SeanimeVideoSource]
    let selectedSource: SeanimeVideoSource?
    @Binding var playbackRate: Float
    let subtitles: [SeanimeSubtitle]
    @Binding var selectedSubtitleId: String

    let onSelectSource: (SeanimeVideoSource) -> Void
    let onSelectRate: (Float) -> Void
    let onSelectSubtitle: (String) -> Void

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            Form {
                Section("Audio") {
                    Picker("Language", selection: $isDub) {
                        Text("Japanese (Sub)").tag(false)
                        Text("English (Dub)").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                if !providers.isEmpty {
                    Section("Provider") {
                        Picker("Source Provider", selection: $selectedProvider) {
                            ForEach(providers) { prov in
                                Text(prov.supportsDubAudio ? "\(prov.name) · DUB" : prov.name)
                                    .tag(prov.id)
                            }
                        }
                    }
                }

                if !sources.isEmpty {
                    Section("Server / Quality") {
                        ForEach(sources) { src in
                            Button {
                                onSelectSource(src)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(src.displayLabel)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selectedSource?.id == src.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(crunchyOrange)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Playback Speed") {
                    Picker("Speed", selection: Binding(
                        get: { playbackRate },
                        set: { onSelectRate($0) }
                    )) {
                        ForEach(rates, id: \.self) { rate in
                            Text(rate == 1.0 ? "1x" : String(format: "%.2gx", rate)).tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Subtitles") {
                    Button {
                        onSelectSubtitle("off")
                        dismiss()
                    } label: {
                        HStack {
                            Text("Off")
                                .foregroundStyle(.primary)
                            Spacer()
                            if selectedSubtitleId == "off" {
                                Image(systemName: "checkmark").foregroundStyle(crunchyOrange)
                            }
                        }
                    }

                    ForEach(subtitles) { sub in
                        Button {
                            onSelectSubtitle(sub.id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(sub.language)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selectedSubtitleId == sub.id {
                                    Image(systemName: "checkmark").foregroundStyle(crunchyOrange)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Player Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - Subtitle Parser (.vtt / .srt / .ass)
private struct SubtitleCue: Identifiable {
    let id = UUID()
    let start: Double
    let end: Double
    let text: String
}

private enum SubtitleParser {
    static func parse(raw: String, urlString: String) -> [SubtitleCue] {
        let lower = urlString.lowercased()
        if lower.contains(".ass") || raw.contains("[Events]") {
            return parseASS(raw)
        }
        return parseVTTorSRT(raw)
    }

    private static func parseVTTorSRT(_ raw: String) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []

        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let arrowIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeLine = lines[arrowIndex]
            let parts = timeLine.components(separatedBy: "-->")
            guard parts.count >= 2 else { continue }

            let startStr = parts[0].trimmingCharacters(in: .whitespaces)
            let endStr = parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
            guard let start = parseTimestamp(startStr), let end = parseTimestamp(endStr), end > start else {
                continue
            }

            let textLines = lines.dropFirst(arrowIndex + 1).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let rawText = textLines.joined(separator: "\n")
            let clean = rawText
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: clean))
            }
        }
        return cues
    }

    private static func parseASS(_ raw: String) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var cues: [SubtitleCue] = []

        for line in normalized.components(separatedBy: "\n") {
            guard line.hasPrefix("Dialogue:") else { continue }
            let payload = String(line.dropFirst("Dialogue:".count)).trimmingCharacters(in: .whitespaces)
            let fields = payload.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 10 else { continue }
            guard let start = parseTimestamp(fields[1].trimmingCharacters(in: .whitespaces)),
                  let end = parseTimestamp(fields[2].trimmingCharacters(in: .whitespaces)),
                  end > start else { continue }

            let clean = fields[9]
                .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: clean))
            }
        }
        return cues
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        let parts = cleaned.split(separator: ":").map(String.init)
        switch parts.count {
        case 3:
            guard let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) else { return nil }
            return h * 3600 + m * 60 + s
        case 2:
            guard let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
            return m * 60 + s
        default:
            return nil
        }
    }
}
