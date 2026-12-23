import SwiftUI
import AVFoundation
import AVKit
import MediaPlayer
import UIKit

struct AnimePlayerLaunchContext: Identifiable {
    let id = UUID()
    let item: MediaItem
    let episodes: [SeanimeEpisode]
    let initialEpisodeNumber: Int
    let initialProvider: String
    let initialDub: Bool
    let providers: [SeanimeProvider]
    var directModule: DirectSourceModule? = nil
    var directMediaId: String? = nil
    var directEpisodes: [DirectEpisode] = []
}

enum SubtitleFontSizeOption: String, CaseIterable, Identifiable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var id: String { rawValue }

    var pointSize: CGFloat {
        switch self {
        case .small: return 14
        case .medium: return 17
        case .large: return 21
        }
    }
}

enum SubtitleBackgroundOption: String, CaseIterable, Identifiable {
    case shadow = "Clean Shadow"
    case frosted = "Frosted Pill"
    case opaque = "Dark Box"

    var id: String { rawValue }
}

struct AnimePlayerView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let context: AnimePlayerLaunchContext

    @State private var episodes: [SeanimeEpisode]
    @State private var currentEpisodeNumber: Int
    @State private var selectedProvider: String
    @State private var isDub: Bool
    @State private var activeDirectModule: DirectSourceModule?
    @State private var activeDirectMediaId: String?
    @State private var directEpisodes: [DirectEpisode]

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
    @State private var isScreenLocked = false
    @State private var showUnlockPill = false
    @State private var useFillGravity = false
    @State private var playbackRate: Float = 1.0
    @State private var isSpeedBoosted = false
    @State private var showSettingsSheet = false

    // Pro Gestures State
    @State private var gestureDragMode: DragGestureMode?
    @State private var dragStartTime: Double = 0
    @State private var horizontalSeekDelta: Double = 0
    @State private var brightnessLevel: CGFloat = UIScreen.main.brightness
    @State private var volumeLevel: Float = AVAudioSession.sharedInstance().outputVolume
    @State private var showBrightnessHUD = false
    @State private var showVolumeHUD = false
    @State private var volumeSetTrigger: Float? = nil

    @State private var cumulativeSkipSeconds: Int = 0
    @State private var skipOverlayTask: Task<Void, Never>?

    // AniSkip
    @State private var skipIntervals: [AniSkipInterval] = []

    // Subtitles & Appearance
    @State private var subtitles: [SeanimeSubtitle] = []
    @State private var selectedSubtitleId: String = "off"
    @State private var subtitleCues: [SubtitleCue] = []
    @State private var subtitleFontSize: SubtitleFontSizeOption = .medium
    @State private var subtitleVerticalOffset: Double = 24
    @State private var subtitleBackground: SubtitleBackgroundOption = .shadow

    // PiP & External Alerts
    @State private var pipController: AVPictureInPictureController?
    @State private var externalAlertMessage: String?

    // Up Next
    @State private var showUpNext = false
    @State private var upNextDismissed = false
    @State private var upNextCountdown = 5
    @State private var upNextTimerTask: Task<Void, Never>?

    // Sync, Local Watch Memory & Observers
    @State private var syncedEpisodes: Set<Int> = []
    @State private var loadedPlayerEpisodeNumber: Int?
    @State private var pendingResumeSeconds: Double?
    @State private var suppressResumeToastOnce = false
    @State private var resumeToastLabel: String?
    @State private var resumeToastTask: Task<Void, Never>?
    @State private var lastWatchSaveAt: Date = .distantPast
    @State private var streamLoadTask: Task<Void, Never>?
    @State private var switchingBannerText: String?
    @State private var activeAudioIsDub: Bool
    @State private var activeProviderName: String
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var rateObservation: NSKeyValueObservation?

    private enum DragGestureMode {
        case brightness
        case volume
        case seek
    }

    init(context: AnimePlayerLaunchContext) {
        self.context = context
        _episodes = State(initialValue: context.episodes)
        _currentEpisodeNumber = State(initialValue: context.initialEpisodeNumber)
        _selectedProvider = State(initialValue: context.initialProvider)
        _isDub = State(initialValue: context.initialDub)
        _activeAudioIsDub = State(initialValue: context.initialDub)
        _activeDirectModule = State(initialValue: context.directModule)
        _activeDirectMediaId = State(initialValue: context.directMediaId)
        _directEpisodes = State(initialValue: context.directEpisodes)
        let resolvedName: String
        if let directMod = context.directModule {
            resolvedName = directMod.name
        } else {
            resolvedName = context.providers.first(where: { $0.id == context.initialProvider })?.name
                ?? context.initialProvider
        }
        _activeProviderName = State(initialValue: resolvedName)
    }

    private var currentDirectEpisode: DirectEpisode? {
        directEpisodes.first(where: { $0.number == currentEpisodeNumber })
    }

    private var canToggleSubDubInHUD: Bool {
        guard let directMod = activeDirectModule else { return true }
        if let ep = currentDirectEpisode {
            return ep.hasSub && ep.hasDub
        }
        return directMod.supportsSub && directMod.supportsDub
    }

    private var allSwitchableProviders: [SeanimeProvider] {
        var combined = context.providers.isEmpty ? store.seanimeProviders : context.providers
        let existingIds = Set(combined.map(\.id))
        for mod in store.directRepos.enabledAnimeModules where !existingIds.contains(mod.id) {
            combined.append(
                SeanimeProvider(
                    id: mod.id,
                    name: "\(mod.name) (JS)",
                    lang: mod.lang,
                    episodeServers: nil,
                    supportsDub: mod.supportsDub
                )
            )
        }
        return combined
    }

    private var accentColor: Color {
        store.selectedTheme.accentColor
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
        if let idx = currentEpisodeIndex { return idx > 0 }
        return currentEpisodeNumber > 1
    }

    private var hasNextEpisode: Bool {
        if let idx = currentEpisodeIndex { return idx + 1 < availableEpisodeNumbers.count }
        if let total = context.item.totalCount { return currentEpisodeNumber < total }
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

    private var activeSkipInterval: AniSkipInterval? {
        let t = isScrubbing ? scrubTime : currentTime
        return skipIntervals.first(where: { t >= $0.startTime && t < ($0.endTime - 2.0) })
    }

    private var loadTriggerKey: Int {
        currentEpisodeNumber
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Hidden MPVolumeView bridge for smooth system volume control
            SystemVolumeBridge(targetVolume: $volumeSetTrigger)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)

            if let player, !isLoading, errorMessage == nil {
                PlayerLayerView(
                    player: player,
                    videoGravity: useFillGravity ? .resizeAspectFill : .resizeAspect,
                    onPiPReady: { controller in
                        pipController = controller
                    }
                )
                .ignoresSafeArea()
            }

            // Pro Gesture Surface
            if !isLoading && errorMessage == nil {
                gestureLayer
            }

            // Subtitle Overlay
            if let subText = activeSubtitleText, !isLoading && errorMessage == nil {
                subtitleOverlay(subText)
            }

            // 2x Speed Long-Press Pill
            if isSpeedBoosted {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.fill")
                        Text("2x Speed")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .padding(.top, 20)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Horizontal Drag Seek Preview Pill
            if gestureDragMode == .seek {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Text(formatTime(scrubTime))
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text(horizontalSeekDelta >= 0 ? "+\(formatTime(horizontalSeekDelta))" : "-\(formatTime(abs(horizontalSeekDelta)))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(accentColor)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Cumulative Double-Tap Seek Pill
            if cumulativeSkipSeconds != 0 {
                Text(cumulativeSkipSeconds > 0 ? "+\(cumulativeSkipSeconds)s" : "\(cumulativeSkipSeconds)s")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            // Slim Brightness / Volume Vertical Bars
            if showBrightnessHUD {
                verticalMeterHUD(icon: "sun.max.fill", value: Double(brightnessLevel), alignLeft: true)
            }
            if showVolumeHUD {
                verticalMeterHUD(icon: volumeLevel <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: Double(volumeLevel), alignLeft: false)
            }

            // Loading / Buffering / Error
            if isLoading {
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.25)
                    Text("Loading Ep. \(currentEpisodeNumber) (\(isDub ? "Dub" : "Sub"))...")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            } else if let errorMessage {
                errorStateView(errorMessage)
            } else if isBuffering {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
                    .allowsHitTesting(false)
            }

            // Frosted Cinema HUD
            if showHUD && !isScreenLocked && !isLoading && errorMessage == nil {
                cinemaHUD
                    .transition(.opacity)
            }

            // Screen Lock Floating Unlock Pill
            if isScreenLocked && showUnlockPill && !isLoading && errorMessage == nil {
                VStack {
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            isScreenLocked = false
                            showUnlockPill = false
                            showHUD = true
                        }
                        resetHUDTimer()
                    } label: {
                        Label("Tap to Unlock", systemImage: "lock.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9))
                    }
                    .padding(.bottom, 32)
                }
                .transition(.opacity)
            }

            // Smart AniSkip Floating Pill (visible even if HUD is hidden during OP/ED)
            if let skipInterval = activeSkipInterval, !isScreenLocked, !isLoading, errorMessage == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            seekTo(seconds: skipInterval.endTime)
                            showSkipIndicator(skipInterval.label)
                        } label: {
                            HStack(spacing: 6) {
                                Text(skipInterval.label)
                                Image(systemName: "forward.end.fill")
                                    .font(.caption2)
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(accentColor.opacity(0.85), lineWidth: 1.2))
                            .shadow(color: .black.opacity(0.4), radius: 10)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 20)
                        .padding(.bottom, showHUD ? 116 : 28)
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // Exact-Timestamp Resume Pill Toast (4s with "Start Over")
            if let resumeToastLabel, !isLoading, errorMessage == nil {
                VStack {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accentColor)

                        Text(resumeToastLabel)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)

                        Button {
                            startOverFromBeginning()
                        } label: {
                            Text("Start Over")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.35), radius: 10)
                    .padding(.top, showHUD ? 68 : 20)

                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.2), value: showHUD)
            }

            // Seamless Audio / Provider Switching Pill
            if let switchingBannerText {
                VStack {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.75)
                        Text(switchingBannerText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.35), radius: 10)
                    .padding(.top, showHUD ? 68 : 20)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Up Next Card
            if showUpNext && hasNextEpisode && !isLoading && errorMessage == nil {
                upNextCard
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .statusBarHidden(!showHUD || isScreenLocked)
        .komaUndoBanner()
        .environment(\.colorScheme, .dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            configureAudioSession()
            OrientationManager.shared.unlockForVideo(preferLandscape: true)
            resetHUDTimer()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            persistCurrentWatchPosition(force: true)
            store.scheduleCloudSyncPush()
            streamLoadTask?.cancel()
            hudHideTask?.cancel()
            upNextTimerTask?.cancel()
            skipOverlayTask?.cancel()
            resumeToastTask?.cancel()
            cleanupPlayer()
            OrientationManager.shared.lockPortrait()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                UIApplication.shared.isIdleTimerDisabled = true
            } else if newPhase == .background || newPhase == .inactive {
                UIApplication.shared.isIdleTimerDisabled = false
                persistCurrentWatchPosition(force: true)
            }
        }
        .task(id: loadTriggerKey) {
            await loadSources()
        }
        .alert("External Player", isPresented: Binding(
            get: { externalAlertMessage != nil },
            set: { if !$0 { externalAlertMessage = nil } }
        )) {
            Button("Copy Stream URL") {
                if let src = selectedSource {
                    if activeDirectModule != nil, let directURL = URL(string: src.url) {
                        ExternalPlayerLauncher.copyStreamURL(directURL)
                        store.showToast("Stream URL copied")
                    } else if let proxied = store.seanime.proxiedStreamURL(config: store.seanimeConfig, source: src) {
                        ExternalPlayerLauncher.copyStreamURL(proxied.url)
                        store.showToast("Stream URL copied")
                    }
                }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(externalAlertMessage ?? "")
        }
        .sheet(isPresented: $showSettingsSheet) {
            PlayerSettingsSheet(
                isDub: activeAudioIsDub,
                canToggleAudio: canToggleSubDubInHUD,
                selectedProvider: selectedProvider,
                providers: allSwitchableProviders,
                sources: sources,
                selectedSource: selectedSource,
                playbackRate: $playbackRate,
                subtitles: subtitles,
                selectedSubtitleId: $selectedSubtitleId,
                subtitleFontSize: $subtitleFontSize,
                subtitleVerticalOffset: $subtitleVerticalOffset,
                subtitleBackground: $subtitleBackground,
                accentColor: accentColor,
                onToggleDub: { newDub in
                    switchAudioMode(to: newDub)
                },
                onSelectProvider: { newProvider in
                    switchProvider(to: newProvider)
                },
                onSelectSource: { src in
                    selectSource(src, preserveTime: currentTime > 5 ? currentTime : nil, useReplaceCurrentItem: player != nil)
                },
                onSelectRate: { newRate in
                    playbackRate = newRate
                    if isPlaying && !isSpeedBoosted {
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

    // MARK: - Gesture Layer
    private var gestureLayer: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)

            ZStack {
                if isScreenLocked {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showUnlockPill.toggle()
                            }
                        }
                } else {
                    HStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: w * 0.32)
                            .onTapGesture(count: 2) {
                                performCumulativeSeek(-10)
                            }
                            .onTapGesture {
                                toggleHUD()
                            }

                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: w * 0.36)
                            .onTapGesture {
                                toggleHUD()
                            }

                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: w * 0.32)
                            .onTapGesture(count: 2) {
                                performCumulativeSeek(10)
                            }
                            .onTapGesture {
                                toggleHUD()
                            }
                    }
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.35)
                            .onEnded { _ in
                                guard isPlaying else { return }
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    isSpeedBoosted = true
                                }
                                player?.rate = 2.0
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 14)
                            .onChanged { value in
                                if isSpeedBoosted { return }
                                if gestureDragMode == nil {
                                    let dx = abs(value.translation.width)
                                    let dy = abs(value.translation.height)
                                    if dx > dy {
                                        gestureDragMode = .seek
                                        dragStartTime = currentTime
                                        isScrubbing = true
                                        hudHideTask?.cancel()
                                    } else if value.startLocation.x < w * 0.5 {
                                        gestureDragMode = .brightness
                                        brightnessLevel = UIScreen.main.brightness
                                        showBrightnessHUD = true
                                    } else {
                                        gestureDragMode = .volume
                                        volumeLevel = AVAudioSession.sharedInstance().outputVolume
                                        showVolumeHUD = true
                                    }
                                }

                                switch gestureDragMode {
                                case .seek:
                                    let delta = Double(value.translation.width / w) * 180.0
                                    let target = min(max(0, dragStartTime + delta), max(duration, 1))
                                    horizontalSeekDelta = target - dragStartTime
                                    scrubTime = target
                                case .brightness:
                                    let delta = -value.translation.height / (h * 0.65)
                                    let next = min(max(0.05, brightnessLevel + delta * 0.12), 1.0)
                                    brightnessLevel = next
                                    UIScreen.main.brightness = next
                                case .volume:
                                    let delta = Float(-value.translation.height / (h * 0.65))
                                    let next = min(max(0.0, volumeLevel + delta * 0.12), 1.0)
                                    volumeLevel = next
                                    volumeSetTrigger = next
                                case .none:
                                    break
                                }
                            }
                            .onEnded { _ in
                                if isSpeedBoosted {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        isSpeedBoosted = false
                                    }
                                    if isPlaying {
                                        player?.rate = playbackRate
                                    }
                                }
                                if gestureDragMode == .seek {
                                    isScrubbing = false
                                    seekTo(seconds: scrubTime)
                                    resetHUDTimer()
                                }
                                gestureDragMode = nil
                                showBrightnessHUD = false
                                showVolumeHUD = false
                            }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onEnded { scale in
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    useFillGravity = scale > 1.08
                                }
                            }
                    )
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Frosted Cinema HUD
    private var cinemaHUD: some View {
        let isPad = KomaLayout.isPad
        return VStack(spacing: 0) {
            // Top Bar
            HStack(spacing: 10) {
                Button {
                    persistCurrentWatchPosition(force: true)
                    cleanupPlayer()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text("E\(currentEpisodeNumber)" + (currentEpisodeTitle.map { " · \($0)" } ?? ""))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)

                        Button {
                            guard canToggleSubDubInHUD else {
                                store.showToast("Only \(activeAudioIsDub ? "Dub" : "Sub") is available for this episode")
                                return
                            }
                            switchAudioMode(to: !activeAudioIsDub)
                            resetHUDTimer()
                        } label: {
                            let modeLabel = activeAudioIsDub ? "DUB" : "SUB"
                            let badgeText = activeProviderName.isEmpty ? modeLabel : "\(modeLabel) • \(activeProviderName)"
                            HStack(spacing: 4) {
                                Text(badgeText)
                                    .lineLimit(1)
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(activeAudioIsDub ? accentColor.opacity(0.38) : Color.white.opacity(0.18), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    activeAudioIsDub ? accentColor.opacity(0.75) : Color.white.opacity(0.22),
                                    lineWidth: 0.6
                                )
                            )
                            .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .disabled(switchingBannerText != nil)
                    }
                }

                Spacer()

                // AirPlay Picker
                AirPlayRoutePicker()
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())

                // PiP Button
                if AVPictureInPictureController.isPictureInPictureSupported() {
                    Button {
                        if let pip = pipController, !pip.isPictureInPictureActive {
                            pip.startPictureInPicture()
                        }
                    } label: {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }

                // Rotate Toggle
                Button {
                    OrientationManager.shared.toggleLandscapePortrait()
                    resetHUDTimer()
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                // Screen Lock
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isScreenLocked = true
                        showUnlockPill = true
                        showHUD = false
                    }
                } label: {
                    Image(systemName: "lock.open")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                // One-Tap Open in VLC Fallback
                Button {
                    openCurrentInExternal(.vlc)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("VLC")
                            .font(.system(size: 11, weight: .heavy))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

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
                    Divider()
                    Button {
                        if let src = selectedSource {
                            if activeDirectModule != nil, let directURL = URL(string: src.url) {
                                ExternalPlayerLauncher.copyStreamURL(directURL)
                                store.showToast("Stream URL copied")
                            } else if let proxied = store.seanime.proxiedStreamURL(config: store.seanimeConfig, source: src) {
                                ExternalPlayerLauncher.copyStreamURL(proxied.url)
                                store.showToast("Stream URL copied")
                            }
                        }
                    } label: {
                        Label("Copy Stream URL", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                // Settings
                Button {
                    hudHideTask?.cancel()
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, isPad ? 28 : 16)
            .padding(.top, isPad ? 16 : 12)
            .padding(.bottom, 18)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.75), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .top)
            )

            Spacer()

            // Center Transport Controls
            HStack(spacing: 44) {
                Button {
                    performCumulativeSeek(-10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 26, weight: .semibold))
                        .frame(width: 54, height: 54)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .frame(width: 72, height: 72)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                        .foregroundStyle(.white)
                }

                Button {
                    performCumulativeSeek(10)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 26, weight: .semibold))
                        .frame(width: 54, height: 54)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            // Bottom Frosted Bar
            VStack(spacing: 10) {
                timelineSlider

                HStack(spacing: 12) {
                    Text("\(formatTime(isScrubbing ? scrubTime : currentTime)) / \(formatTime(duration))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))

                    Spacer()

                    Button {
                        performCumulativeSeek(85)
                    } label: {
                        Text("+85s")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Button {
                        goToPreviousEpisode()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(hasPreviousEpisode ? .white : .white.opacity(0.35))
                    }
                    .disabled(!hasPreviousEpisode)

                    Button {
                        goToNextEpisode()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(hasNextEpisode ? .white : .white.opacity(0.35))
                    }
                    .disabled(!hasNextEpisode)

                    Button {
                        useFillGravity.toggle()
                        resetHUDTimer()
                    } label: {
                        Image(systemName: useFillGravity ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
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
                    .fill(Color.white.opacity(0.22))
                    .frame(height: isScrubbing ? 7 : 4)

                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: width * bufferedRatio, height: isScrubbing ? 7 : 4)

                // AniSkip interval markers
                if duration > 0 {
                    ForEach(skipIntervals) { interval in
                        let startX = width * min(max(interval.startTime / safeDuration, 0), 1)
                        let endX = width * min(max(interval.endTime / safeDuration, 0), 1)
                        Capsule()
                            .fill(accentColor.opacity(0.55))
                            .frame(width: max(4, endX - startX), height: isScrubbing ? 7 : 4)
                            .offset(x: startX)
                    }
                }

                Capsule()
                    .fill(Color.white)
                    .frame(width: width * progressRatio, height: isScrubbing ? 7 : 4)

                Circle()
                    .fill(Color.white)
                    .frame(width: isScrubbing ? 18 : 12, height: isScrubbing ? 18 : 12)
                    .shadow(color: .black.opacity(0.45), radius: 3)
                    .offset(x: max(0, min(width - 14, width * progressRatio - 6)))
            }
            .frame(height: 24)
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
        .frame(height: 24)
    }

    // MARK: - Vertical Meter HUD & Subtitles
    private func verticalMeterHUD(icon: String, value: Double, alignLeft: Bool) -> some View {
        HStack {
            if !alignLeft { Spacer() }
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.25))
                        .frame(width: 6, height: 110)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 6, height: max(6, 110 * min(max(value, 0), 1)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 26)
            if alignLeft { Spacer() }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func subtitleOverlay(_ subText: String) -> some View {
        VStack {
            Spacer()
            Group {
                switch subtitleBackground {
                case .shadow:
                    Text(subText)
                        .font(.system(size: subtitleFontSize.pointSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black, radius: 3, x: 0, y: 1)
                        .shadow(color: .black.opacity(0.9), radius: 1, x: 0, y: 0)
                case .frosted:
                    Text(subText)
                        .font(.system(size: subtitleFontSize.pointSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                case .opaque:
                    Text(subText)
                        .font(.system(size: subtitleFontSize.pointSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, showHUD ? max(116, subtitleVerticalOffset + 90) : subtitleVerticalOffset)
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: showHUD)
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
                        .foregroundStyle(accentColor)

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
                        .background(accentColor, in: Capsule())
                        .foregroundStyle(.white)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
                )
                .padding(.trailing, 16)
                .padding(.bottom, showHUD ? 124 : 26)
            }
        }
    }

    private func errorStateView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(accentColor)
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
                .tint(accentColor)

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

    private func mapDirectStreams(_ list: [DirectStreamSource]) -> [SeanimeVideoSource] {
        list.map { stream in
            SeanimeVideoSource(
                server: activeDirectModule?.name ?? "Direct JS",
                url: stream.url,
                quality: stream.quality,
                type: stream.url.lowercased().contains(".m3u8") ? "m3u8" : "mp4",
                headers: stream.headers.isEmpty ? nil : stream.headers,
                subtitles: stream.subtitles.map { sub in
                    SeanimeSubtitle(
                        url: sub.url,
                        language: sub.label.isEmpty ? sub.lang.uppercased() : sub.label,
                        isDefault: sub.lang.lowercased().hasPrefix("en")
                    )
                }
            )
        }
    }

    private func loadSources() async {
        cleanupPlayer()
        isLoading = true
        isBuffering = true
        errorMessage = nil
        showUpNext = false
        upNextDismissed = false
        upNextTimerTask?.cancel()
        subtitleCues = []
        skipIntervals = []

        if let malId = context.item.malId {
            let ep = currentEpisodeNumber
            Task {
                let fetched = await AniSkipService.fetchSkipTimes(malId: malId, episodeNumber: ep)
                if currentEpisodeNumber == ep {
                    skipIntervals = fetched
                }
            }
        }

        if let directMod = activeDirectModule {
            do {
                let resolvedMediaId: String
                if let existingId = activeDirectMediaId, !existingId.isEmpty {
                    resolvedMediaId = existingId
                } else {
                    let hits = await store.searchDirectModules(
                        modules: [directMod],
                        query: context.item.title,
                        alternativeQueries: [context.item.subtitle].compactMap { $0 }
                    )
                    guard let best = hits.first else {
                        throw JSExtensionError.invalidReturnValue("No match found in \(directMod.name) for \"\(context.item.title)\".", logs: [])
                    }
                    resolvedMediaId = best.result.id
                    activeDirectMediaId = resolvedMediaId
                }

                if directEpisodes.isEmpty {
                    let fetchedEps = try await store.jsRuntime.getEpisodes(module: directMod, mediaId: resolvedMediaId)
                    directEpisodes = fetchedEps
                    episodes = fetchedEps.map { ep in
                        SeanimeEpisode(number: ep.number, title: ep.title, image: nil, description: nil)
                    }
                }

                guard let targetEp = directEpisodes.first(where: { $0.number == currentEpisodeNumber }) ?? directEpisodes.first else {
                    throw JSExtensionError.invalidReturnValue("Episode \(currentEpisodeNumber) not found in \(directMod.name).", logs: [])
                }
                currentEpisodeNumber = targetEp.number

                var effectiveDub = isDub
                if effectiveDub && !targetEp.hasDub && targetEp.hasSub {
                    effectiveDub = false
                    isDub = false
                    store.showToast("Dub unavailable for Ep. \(targetEp.number) — playing Sub")
                } else if !effectiveDub && !targetEp.hasSub && targetEp.hasDub {
                    effectiveDub = true
                    isDub = true
                    store.showToast("Sub unavailable for Ep. \(targetEp.number) — playing Dub")
                }

                let rawStreams = try await store.jsRuntime.getStreams(
                    module: directMod,
                    episodeId: targetEp.id,
                    audioMode: effectiveDub ? "dub" : "sub"
                )
                let mapped = mapDirectStreams(rawStreams)
                activeAudioIsDub = effectiveDub
                activeProviderName = directMod.name
                selectedProvider = directMod.id
                sources = mapped
                isLoading = false

                if let preferred = store.seanime.preferredVideoSource(from: mapped, dub: effectiveDub) ?? mapped.first {
                    selectSource(preferred)
                } else {
                    errorMessage = "No playable video sources returned by \(directMod.name)."
                }
            } catch {
                if error is CancellationError { return }
                isLoading = false
                isBuffering = false
                errorMessage = error.localizedDescription
            }
            return
        }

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

        await store.loadSeanimeProvidersIfNeeded()
        let allProviders = context.providers.isEmpty ? store.seanimeProviders : context.providers

        do {
            let resolved = try await store.seanime.fetchSourcesWithFallback(
                config: store.seanimeConfig,
                anilistId: mediaId,
                episodeNumber: currentEpisodeNumber,
                preferredProvider: selectedProvider,
                allProviders: allProviders,
                dub: isDub,
                includeNsfw: store.showNSFWContent,
                priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
            )

            episodes = resolved.episodes
            activeAudioIsDub = isDub
            activeProviderName = resolved.providerName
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
            if error is CancellationError { return }
            isLoading = false
            isBuffering = false
            errorMessage = error.localizedDescription
        }
    }

    private func switchAudioMode(to targetDub: Bool) {
        if let directMod = activeDirectModule {
            guard let targetEp = currentDirectEpisode else { return }
            if targetDub && !targetEp.hasDub {
                store.showToast("English Dub not available for Ep. \(currentEpisodeNumber)")
                return
            }
            if !targetDub && !targetEp.hasSub {
                store.showToast("Japanese Sub not available for Ep. \(currentEpisodeNumber)")
                return
            }
            let previousDub = activeAudioIsDub
            let capturedTime = currentTime
            streamLoadTask?.cancel()
            isDub = targetDub
            store.watchHistory.setPreferredAudio(item: context.item, isDub: targetDub, provider: directMod.id)
            withAnimation(.easeInOut(duration: 0.2)) {
                switchingBannerText = targetDub ? "Switching to Dub..." : "Switching to Sub..."
            }
            streamLoadTask = Task {
                do {
                    let rawStreams = try await store.jsRuntime.getStreams(
                        module: directMod,
                        episodeId: targetEp.id,
                        audioMode: targetDub ? "dub" : "sub"
                    )
                    guard !Task.isCancelled else { return }
                    let mapped = mapDirectStreams(rawStreams)
                    guard let preferred = store.seanime.preferredVideoSource(from: mapped, dub: targetDub) ?? mapped.first else {
                        throw SeanimeError.noSources
                    }
                    activeAudioIsDub = targetDub
                    sources = mapped
                    selectSource(
                        preferred,
                        preserveTime: capturedTime,
                        useReplaceCurrentItem: player != nil
                    )
                    withAnimation(.easeOut(duration: 0.2)) {
                        switchingBannerText = nil
                    }
                    store.showToast("Switched to \(targetDub ? "English Dub" : "Japanese Sub")")
                } catch is CancellationError {
                    return
                } catch {
                    isDub = previousDub
                    activeAudioIsDub = previousDub
                    store.watchHistory.setPreferredAudio(item: context.item, isDub: previousDub, provider: directMod.id)
                    withAnimation(.easeOut(duration: 0.2)) {
                        switchingBannerText = nil
                    }
                    store.showToast("No \(targetDub ? "English Dub" : "Sub") found — staying on \(previousDub ? "Dub" : "Sub")")
                }
            }
            return
        }

        guard let mediaId = context.item.anilistId else { return }
        let previousDub = activeAudioIsDub
        let previousProvider = selectedProvider
        let previousProviderName = activeProviderName
        let capturedTime = currentTime

        streamLoadTask?.cancel()
        isDub = targetDub
        store.watchHistory.setPreferredAudio(item: context.item, isDub: targetDub, provider: selectedProvider)
        withAnimation(.easeInOut(duration: 0.2)) {
            switchingBannerText = targetDub ? "Switching to Dub..." : "Switching to Sub..."
        }

        streamLoadTask = Task {
            await store.loadSeanimeProvidersIfNeeded()
            let allProviders = context.providers.isEmpty ? store.seanimeProviders : context.providers
            do {
                let resolved = try await store.seanime.fetchSourcesWithFallback(
                    config: store.seanimeConfig,
                    anilistId: mediaId,
                    episodeNumber: currentEpisodeNumber,
                    preferredProvider: selectedProvider,
                    allProviders: allProviders,
                    dub: targetDub,
                    includeNsfw: store.showNSFWContent,
                    priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                    excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
                )
                guard !Task.isCancelled else { return }

                let preferred = store.seanime.preferredVideoSource(from: resolved.sources.videoSources, dub: targetDub)
                guard let preferred else {
                    throw SeanimeError.noSources
                }

                episodes = resolved.episodes
                selectedProvider = resolved.providerId
                activeProviderName = resolved.providerName
                activeAudioIsDub = targetDub
                sources = resolved.sources.videoSources
                store.watchHistory.setPreferredAudio(item: context.item, isDub: targetDub, provider: resolved.providerId)

                selectSource(
                    preferred,
                    preserveTime: capturedTime,
                    useReplaceCurrentItem: player != nil
                )
                withAnimation(.easeOut(duration: 0.2)) {
                    switchingBannerText = nil
                }
                if resolved.providerId != previousProvider {
                    store.showToast("Switched to \(targetDub ? "Dub" : "Sub") via \(resolved.providerName)")
                } else {
                    store.showToast("Switched to \(targetDub ? "English Dub" : "Japanese Sub")")
                }
            } catch is CancellationError {
                return
            } catch {
                // Never silently fall back to the wrong audio mode; revert UI to actual playing audio
                isDub = previousDub
                selectedProvider = previousProvider
                activeProviderName = previousProviderName
                activeAudioIsDub = previousDub
                store.watchHistory.setPreferredAudio(item: context.item, isDub: previousDub, provider: previousProvider)
                withAnimation(.easeOut(duration: 0.2)) {
                    switchingBannerText = nil
                }
                store.showToast("No \(targetDub ? "English Dub" : "Sub") found — staying on \(previousDub ? "Dub" : "Sub")")
            }
        }
    }

    private func switchProvider(to targetProviderId: String) {
        guard targetProviderId != selectedProvider else { return }

        if let directMod = store.directRepos.module(byId: targetProviderId) {
            let previousProvider = selectedProvider
            let previousProviderName = activeProviderName
            let previousDirectMod = activeDirectModule
            let previousDirectMediaId = activeDirectMediaId
            let previousDirectEps = directEpisodes
            let capturedTime = currentTime

            streamLoadTask?.cancel()
            withAnimation(.easeInOut(duration: 0.2)) {
                switchingBannerText = "Loading \(directMod.name)..."
            }

            streamLoadTask = Task {
                do {
                    let hits = await store.searchDirectModules(
                        modules: [directMod],
                        query: context.item.title,
                        alternativeQueries: [context.item.subtitle].compactMap { $0 }
                    )
                    guard let best = hits.first else {
                        throw JSExtensionError.invalidReturnValue("No match in \(directMod.name).", logs: [])
                    }
                    let eps = try await store.jsRuntime.getEpisodes(module: directMod, mediaId: best.result.id)
                    guard let targetEp = eps.first(where: { $0.number == currentEpisodeNumber }) ?? eps.first else {
                        throw JSExtensionError.invalidReturnValue("Episode \(currentEpisodeNumber) not found.", logs: [])
                    }
                    let effectiveDub = (activeAudioIsDub && targetEp.hasDub) || (!targetEp.hasSub && targetEp.hasDub)
                    let rawStreams = try await store.jsRuntime.getStreams(
                        module: directMod,
                        episodeId: targetEp.id,
                        audioMode: effectiveDub ? "dub" : "sub"
                    )
                    guard !Task.isCancelled else { return }
                    activeDirectModule = directMod
                    activeDirectMediaId = best.result.id
                    directEpisodes = eps
                    episodes = eps.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                    let mapped = mapDirectStreams(rawStreams)
                    guard let preferred = store.seanime.preferredVideoSource(from: mapped, dub: effectiveDub) ?? mapped.first else {
                        throw SeanimeError.noSources
                    }

                    selectedProvider = directMod.id
                    activeProviderName = directMod.name
                    activeAudioIsDub = effectiveDub
                    isDub = effectiveDub
                    sources = mapped
                    store.watchHistory.setPreferredAudio(item: context.item, isDub: effectiveDub, provider: directMod.id)

                    selectSource(
                        preferred,
                        preserveTime: capturedTime,
                        useReplaceCurrentItem: player != nil
                    )
                    withAnimation(.easeOut(duration: 0.2)) {
                        switchingBannerText = nil
                    }
                    store.showToast("Playing via \(directMod.name)")
                } catch is CancellationError {
                    return
                } catch {
                    activeDirectModule = previousDirectMod
                    activeDirectMediaId = previousDirectMediaId
                    directEpisodes = previousDirectEps
                    selectedProvider = previousProvider
                    activeProviderName = previousProviderName
                    withAnimation(.easeOut(duration: 0.2)) {
                        switchingBannerText = nil
                    }
                    store.showToast(error.localizedDescription)
                }
            }
            return
        }

        guard let mediaId = context.item.anilistId else { return }
        let previousProvider = selectedProvider
        let previousProviderName = activeProviderName
        let previousDirectMod = activeDirectModule
        let capturedTime = currentTime
        let targetName = allSwitchableProviders
            .first(where: { $0.id == targetProviderId })?.name ?? targetProviderId

        streamLoadTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            switchingBannerText = "Loading \(targetName)..."
        }

        streamLoadTask = Task {
            await store.loadSeanimeProvidersIfNeeded()
            let allProviders = context.providers.isEmpty ? store.seanimeProviders : context.providers
            do {
                let resolved = try await store.seanime.fetchSourcesWithFallback(
                    config: store.seanimeConfig,
                    anilistId: mediaId,
                    episodeNumber: currentEpisodeNumber,
                    preferredProvider: targetProviderId,
                    allProviders: allProviders,
                    dub: activeAudioIsDub,
                    includeNsfw: store.showNSFWContent,
                    priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                    excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
                )
                guard !Task.isCancelled else { return }

                let preferred = store.seanime.preferredVideoSource(from: resolved.sources.videoSources, dub: activeAudioIsDub)
                guard let preferred else {
                    throw SeanimeError.noSources
                }

                activeDirectModule = nil
                episodes = resolved.episodes
                selectedProvider = resolved.providerId
                activeProviderName = resolved.providerName
                sources = resolved.sources.videoSources
                store.watchHistory.setPreferredAudio(item: context.item, isDub: activeAudioIsDub, provider: resolved.providerId)

                selectSource(
                    preferred,
                    preserveTime: capturedTime,
                    useReplaceCurrentItem: player != nil
                )
                withAnimation(.easeOut(duration: 0.2)) {
                    switchingBannerText = nil
                }
                store.showToast("Playing via \(resolved.providerName)")
            } catch is CancellationError {
                return
            } catch {
                activeDirectModule = previousDirectMod
                selectedProvider = previousProvider
                activeProviderName = previousProviderName
                withAnimation(.easeOut(duration: 0.2)) {
                    switchingBannerText = nil
                }
                store.showToast(error.localizedDescription)
            }
        }
    }

    private func selectSource(
        _ source: SeanimeVideoSource,
        preserveTime: Double? = nil,
        useReplaceCurrentItem: Bool = false
    ) {
        let isSeamlessSwitch = useReplaceCurrentItem && player != nil
        let isSwitchingQualityOnSameEp = !isSeamlessSwitch && (loadedPlayerEpisodeNumber == currentEpisodeNumber && currentTime > 5)
        let inMemoryPosition = preserveTime ?? currentTime

        if !isSeamlessSwitch {
            persistCurrentWatchPosition(force: true)
            cleanupPlayer()
        } else {
            detachItemObservers()
        }

        selectedSource = source
        subtitles = source.subtitles ?? []

        if activeAudioIsDub {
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

        // Determine exact resume offset before recording start
        if isSeamlessSwitch || isSwitchingQualityOnSameEp {
            pendingResumeSeconds = inMemoryPosition
            suppressResumeToastOnce = true
        } else {
            pendingResumeSeconds = store.watchHistory
                .record(for: context.item.anilistId)?
                .resumablePosition(for: currentEpisodeNumber)
            suppressResumeToastOnce = false
        }

        if !isSeamlessSwitch {
            currentTime = 0
            duration = 0
            bufferedTime = 0
        }
        isBuffering = true
        loadedPlayerEpisodeNumber = currentEpisodeNumber
        lastWatchSaveAt = Date()

        // Immediately record episode start locally (even if not on AniList or closed early)
        store.watchHistory.recordEpisodeStart(
            item: context.item,
            episodeNumber: currentEpisodeNumber,
            episodeTitle: currentEpisodeTitle,
            isDub: activeAudioIsDub,
            provider: selectedProvider
        )

        configureAudioSession()

        var options: [String: Any] = [:]
        if let headers = source.headers, !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }

        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 12

        if isSeamlessSwitch, let existingPlayer = player {
            existingPlayer.automaticallyWaitsToMinimizeStalling = true
            existingPlayer.replaceCurrentItem(with: playerItem)
            attachObservers(to: existingPlayer, item: playerItem)
            existingPlayer.play()
            existingPlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
            isPlaying = true
        } else {
            let newPlayer = AVPlayer(playerItem: playerItem)
            newPlayer.automaticallyWaitsToMinimizeStalling = true
            attachObservers(to: newPlayer, item: playerItem)
            player = newPlayer
            newPlayer.play()
            newPlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
            isPlaying = true
        }
        resetHUDTimer()
    }

    private func applyHLSAudioTrack(to item: AVPlayerItem, preferDub: Bool) async {
        guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) else { return }
        let options = group.options
        guard options.count > 1 else { return }

        let targetCodes = preferDub
            ? ["en", "eng", "english"]
            : ["ja", "jpn", "japanese"]

        let matched = options.first { option in
            let lang = (option.locale?.language.languageCode?.identifier ?? option.extendedLanguageTag ?? "").lowercased()
            let title = option.displayName.lowercased()
            return targetCodes.contains(where: { lang.hasPrefix($0) || title.contains($0) })
        }

        if let matched {
            await MainActor.run {
                item.select(matched, in: group)
            }
        }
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
                    await applyHLSAudioTrack(to: observedItem, preferDub: activeAudioIsDub)
                    if let resumeOffset = pendingResumeSeconds {
                        let skipToast = suppressResumeToastOnce
                        pendingResumeSeconds = nil
                        suppressResumeToastOnce = false
                        if skipToast {
                            if resumeOffset > 0.5 && (duration <= 0 || resumeOffset < duration) {
                                let cm = CMTime(seconds: resumeOffset, preferredTimescale: 600)
                                _ = await avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                                currentTime = resumeOffset
                            }
                        } else if resumeOffset > 5 && (duration <= 0 || resumeOffset < duration * 0.90) {
                            let targetSeek = max(0, resumeOffset - 2.0)
                            let cm = CMTime(seconds: targetSeek, preferredTimescale: 600)
                            _ = await avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                            currentTime = targetSeek
                            showResumedBanner(at: resumeOffset)
                        }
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
                persistCurrentWatchPosition(force: false)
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

    private func detachItemObservers() {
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
    }

    private func cleanupPlayer() {
        persistCurrentWatchPosition(force: true)
        loadedPlayerEpisodeNumber = nil
        detachItemObservers()
        pipController = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            persistCurrentWatchPosition(force: true)
        } else {
            player.play()
            player.rate = isSpeedBoosted ? 2.0 : playbackRate
            isPlaying = true
        }
        resetHUDTimer()
    }

    private func performCumulativeSeek(_ delta: Int) {
        let target = max(0, min(max(duration, currentTime + Double(delta)), currentTime + Double(delta)))
        seekTo(seconds: target)
        skipOverlayTask?.cancel()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
            cumulativeSkipSeconds += delta
        }
        skipOverlayTask = Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                cumulativeSkipSeconds = 0
            }
        }
        resetHUDTimer()
    }

    private func showSkipIndicator(_ text: String) {
        skipOverlayTask?.cancel()
        // Reuses HUD toast feedback for AniSkip jump
        store.showToast(text)
    }

    private func seekTo(seconds: Double) {
        let clamped = max(0, seconds)
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        persistCurrentWatchPosition(force: true)
    }

    private func persistCurrentWatchPosition(force: Bool) {
        guard let activeEp = loadedPlayerEpisodeNumber,
              player != nil,
              !isLoading,
              errorMessage == nil,
              !syncedEpisodes.contains(activeEp),
              currentTime.isFinite,
              currentTime > 1.0 else {
            return
        }
        let now = Date()
        if !force && now.timeIntervalSince(lastWatchSaveAt) < 5.0 {
            return
        }
        lastWatchSaveAt = now
        let epTitle = episodes.first(where: { $0.number == activeEp })?.title
        store.watchHistory.updatePlaybackPosition(
            item: context.item,
            episodeNumber: activeEp,
            episodeTitle: epTitle,
            positionSeconds: currentTime,
            durationSeconds: duration,
            isDub: isDub,
            provider: selectedProvider
        )
        store.sourceMappings.updateAnimePlaybackProgress(
            for: context.item,
            episodeNumber: activeEp,
            positionSeconds: currentTime
        )
    }

    private func showResumedBanner(at seconds: Double) {
        resumeToastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            resumeToastLabel = "Resumed at \(formatTime(seconds))"
        }
        resumeToastTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                resumeToastLabel = nil
            }
        }
    }

    private func startOverFromBeginning() {
        resumeToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            resumeToastLabel = nil
        }
        let cm = CMTime(seconds: 0, preferredTimescale: 600)
        player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = 0
        if let alId = context.item.anilistId {
            store.watchHistory.resetTimestamp(anilistId: alId, episodeNumber: currentEpisodeNumber)
        }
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
            if isPlaying && !isScrubbing && !showSettingsSheet && !isScreenLocked {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showHUD = false
                }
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
        guard let source = selectedSource else {
            store.showToast("Stream is not ready yet.")
            return
        }
        let resolvedStreamURL: URL?
        if activeDirectModule != nil {
            resolvedStreamURL = URL(string: source.url)
        } else {
            resolvedStreamURL = store.seanime.proxiedStreamURL(config: store.seanimeConfig, source: source)?.url
        }
        guard let streamURL = resolvedStreamURL else {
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
            streamURL: streamURL,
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
            externalAlertMessage = "\(target.rawValue) is not installed or could not be opened. You can copy the stream URL and paste it into any player manually."
        }
    }

    private func markCurrentEpisodeComplete() {
        guard !syncedEpisodes.contains(currentEpisodeNumber) else { return }
        syncedEpisodes.insert(currentEpisodeNumber)
        let epNum = currentEpisodeNumber
        store.watchHistory.markEpisodeCompleted(
            item: context.item,
            episodeNumber: epNum,
            episodeTitle: currentEpisodeTitle,
            durationSeconds: duration,
            isDub: isDub,
            provider: selectedProvider
        )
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

// MARK: - AVPlayerLayer Surface + Picture-in-Picture
private final class PlayerSurfaceUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity
    let onPiPReady: (AVPictureInPictureController?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PlayerSurfaceUIView {
        let view = PlayerSurfaceUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity

        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: view.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            context.coordinator.pipController = pip
            DispatchQueue.main.async {
                onPiPReady(pip)
            }
        }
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

    final class Coordinator {
        var pipController: AVPictureInPictureController?
    }
}

// MARK: - AirPlay Route Picker
private struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Hidden MPVolumeView Bridge
private struct SystemVolumeBridge: UIViewRepresentable {
    @Binding var targetVolume: Float?

    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: .zero)
        volumeView.showsVolumeSlider = true
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        guard let target = targetVolume else { return }
        if let slider = uiView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            DispatchQueue.main.async {
                slider.setValue(target, animated: false)
                targetVolume = nil
            }
        }
    }
}

// MARK: - In-Player Settings Sheet
private struct PlayerSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let isDub: Bool
    let canToggleAudio: Bool
    let selectedProvider: String
    let providers: [SeanimeProvider]
    let sources: [SeanimeVideoSource]
    let selectedSource: SeanimeVideoSource?
    @Binding var playbackRate: Float
    let subtitles: [SeanimeSubtitle]
    @Binding var selectedSubtitleId: String
    @Binding var subtitleFontSize: SubtitleFontSizeOption
    @Binding var subtitleVerticalOffset: Double
    @Binding var subtitleBackground: SubtitleBackgroundOption
    let accentColor: Color

    let onToggleDub: (Bool) -> Void
    let onSelectProvider: (String) -> Void
    let onSelectSource: (SeanimeVideoSource) -> Void
    let onSelectRate: (Float) -> Void
    let onSelectSubtitle: (String) -> Void

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            Form {
                Section("Audio") {
                    if canToggleAudio {
                        Picker("Language", selection: Binding(
                            get: { isDub },
                            set: { newVal in
                                if newVal != isDub {
                                    onToggleDub(newVal)
                                    dismiss()
                                }
                            }
                        )) {
                            Text("Japanese (Sub)").tag(false)
                            Text("English (Dub)").tag(true)
                        }
                        .pickerStyle(.segmented)
                    } else {
                        LabeledContent("Language", value: isDub ? "English (Dub Only)" : "Japanese (Sub Only)")
                    }
                }

                if !providers.isEmpty {
                    Section("Provider") {
                        Picker("Source Provider", selection: Binding(
                            get: { selectedProvider },
                            set: { newVal in
                                if newVal != selectedProvider {
                                    onSelectProvider(newVal)
                                    dismiss()
                                }
                            }
                        )) {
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
                                            .foregroundStyle(accentColor)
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
                                Image(systemName: "checkmark").foregroundStyle(accentColor)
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
                                    Image(systemName: "checkmark").foregroundStyle(accentColor)
                                }
                            }
                        }
                    }
                }

                Section("Subtitle Appearance") {
                    Picker("Size", selection: $subtitleFontSize) {
                        ForEach(SubtitleFontSizeOption.allCases) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Background", selection: $subtitleBackground) {
                        ForEach(SubtitleBackgroundOption.allCases) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Vertical Position: \(Int(subtitleVerticalOffset))pt")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $subtitleVerticalOffset, in: 12...96, step: 4)
                            .tint(accentColor)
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
