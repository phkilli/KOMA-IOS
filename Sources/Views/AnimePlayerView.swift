import SwiftUI
import AVFoundation
import AVKit
import Combine
import MediaPlayer
import UIKit

enum AnimeStreamFailoverHelper {
    static func nextCandidate(
        from sources: [SeanimeVideoSource],
        excluding failedURLs: Set<String>
    ) -> SeanimeVideoSource? {
        sources.first { !failedURLs.contains($0.url) }
    }
}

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
    var initialStartSeconds: Double? = nil
    var handoffStreamURL: String? = nil
    var pcBridgeSourceId: String? = nil
    var pcBridgeEpisodes: [PCBridgeEpisode] = []
    var pcBridgeLocalItemId: String? = nil
    var pcBridgeLocalSubtitleCount: Int = 0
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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let context: AnimePlayerLaunchContext

    @State private var activeItem: MediaItem
    @State private var episodes: [SeanimeEpisode]
    @State private var currentEpisodeNumber: Int
    @State private var selectedProvider: String
    @State private var isDub: Bool
    @State private var activeDirectModule: DirectSourceModule?
    @State private var activeDirectMediaId: String?
    @State private var directEpisodes: [DirectEpisode]
    @State private var activePCBridgeSourceId: String?
    @State private var pcBridgeEpisodes: [PCBridgeEpisode]
    @State private var activePCBridgeLocalSubtitleCount: Int

    @State private var sources: [SeanimeVideoSource] = []
    @State private var selectedSource: SeanimeVideoSource?
    @State private var failedSourceURLs: Set<String> = []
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
    @State private var preBoostPlaybackRate: Float = 1.0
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

    // AniSkip & Auto-Skip 3s Countdown
    @AppStorage("koma_auto_skip_oped") private var autoSkipOPED = false
    @State private var skipIntervals: [AniSkipInterval] = []
    @State private var autoSkippedIntervalIds: Set<String> = []
    @State private var didRefetchAniSkipWithDuration = false
    @State private var pendingAutoSkipInterval: AniSkipInterval? = nil
    @State private var autoSkipCountdownSeconds: Int = 3
    @State private var autoSkipCountdownTask: Task<Void, Never>? = nil

    // Unified Metal Video Engine (Anime4K + Split-Screen + Ambient Glow + Quote Studio)
    @State private var metalEngine = KomaMetalVideoEngine()
    @State private var quoteFrames: [CapturedQuoteFrame] = []
    @State private var showQuoteStudioSheet = false

    // LAN Watch Party & Instant Device Handoff
    @State private var syncService = LocalSyncService.shared
    @State private var showWatchPartySheet = false
    @State private var showHandoffSheet = false
    @State private var floatingReactions: [FloatingWatchPartyReaction] = []
    @State private var isApplyingRemoteSync = false
    @State private var didApplyHandoffTimestamp = false

    // v2.0.0 Player Powerhouse (Cast/VA, AI Lore, Ask Frame, EQ/Haptics/Sleep Timer, OP/ED, Slang, Subtitle Offset)
    @State private var showCastSheet = false
    @State private var showLoreSheet = false
    @State private var showAudioEQSheet = false
    @State private var showOPEDSheet = false
    @State private var showSceneFinderSheet = false
    @State private var askFrameImage: UIImage? = nil
    @State private var slangSubtitleToExplain: String? = nil
    @State private var subtitleSyncOffset: Double = 0.0
    @State private var sleepTimerOption: KomaSleepTimerOption = .off
    @State private var sleepTimerEndDate: Date? = nil
    @State private var sleepTimerTask: Task<Void, Never>? = nil
    @State private var preFadeBrightness: CGFloat = UIScreen.main.brightness

    // Subtitles & Appearance
    @State private var subtitles: [SeanimeSubtitle] = []
    @State private var selectedSubtitleId: String = "off"
    @State private var subtitleCues: [SubtitleCue] = []
    @State private var subtitleFontSize: SubtitleFontSizeOption = .medium
    @State private var subtitleVerticalOffset: Double = 24
    @State private var subtitleBackground: SubtitleBackgroundOption = .shadow

    // PiP & External Alerts
    @State private var pipController: AVPictureInPictureController?
    @State private var isPiPActive = false
    @State private var externalAlertMessage: String?

    // Up Next & Post-Series Watch Next
    @State private var showUpNext = false
    @State private var upNextDismissed = false
    @State private var upNextCountdown = 5
    @State private var upNextTimerTask: Task<Void, Never>?
    @State private var showPostSeriesWatchNext = false
    @State private var isLoadingPostSeriesRecs = false
    @State private var hasLoadedPostSeriesRecs = false
    @State private var postSeriesSequel: MediaItem? = nil
    @State private var postSeriesRecommendations: [MediaItem] = []

    // Offline Cache, Rolling Pre-Cache & Watch Time Tracking
    @State private var isPlayingOfflineCache = false
    @State private var activeOfflineRecord: CachedEpisodeRecord? = nil
    @State private var activeHLSServerPort: UInt16 = 0
    @State private var activeHLSServerGeneration: UInt64 = 0
    @State private var savedLockScreenCMTime: CMTime? = nil
    @State private var savedLockScreenWasPlaying: Bool = false
    @State private var didCaptureLockScreenState: Bool = false
    @State private var isRecoveringOfflineHLS: Bool = false
    @State private var didAttemptAutoHLSServerRetry: Bool = false
    @State private var pendingExactRecoveryCMTime: CMTime? = nil
    @State private var pendingRecoveryShouldPlay: Bool = true
    @State private var didTriggerRollingPreCache = false
    @State private var didTriggerPostWatchCleanup = false
    @State private var cleanupPrompt: PendingCacheCleanupPrompt? = nil
    @State private var watchTimeAccumulator: Double = 0
    @State private var lastWatchTickWallClock: Date? = nil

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
        _activeItem = State(initialValue: context.item)
        _episodes = State(initialValue: context.episodes)
        _currentEpisodeNumber = State(initialValue: context.initialEpisodeNumber)
        _selectedProvider = State(initialValue: context.initialProvider)
        _isDub = State(initialValue: context.initialDub)
        _activeAudioIsDub = State(initialValue: context.initialDub)
        _activeDirectModule = State(initialValue: context.directModule)
        _activeDirectMediaId = State(initialValue: context.directMediaId)
        _directEpisodes = State(initialValue: context.directEpisodes)
        _activePCBridgeSourceId = State(initialValue: context.pcBridgeSourceId)
        _pcBridgeEpisodes = State(initialValue: context.pcBridgeEpisodes)
        _activePCBridgeLocalSubtitleCount = State(initialValue: context.pcBridgeLocalSubtitleCount)
        let resolvedName: String
        if let directMod = context.directModule {
            resolvedName = directMod.name
        } else if let bridgeSrc = context.pcBridgeSourceId, !bridgeSrc.isEmpty {
            resolvedName = bridgeSrc == "local:anime" ? "PC Local Folder" : "Windows PC"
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
        if let total = activeItem.totalCount { return currentEpisodeNumber < total }
        return true
    }

    private var nextEpisodeNumberValue: Int {
        if let idx = currentEpisodeIndex, idx + 1 < availableEpisodeNumbers.count {
            return availableEpisodeNumbers[idx + 1]
        }
        return currentEpisodeNumber + 1
    }

    private var currentEpisodeTitle: String? {
        guard let raw = episodes.first(where: { $0.number == currentEpisodeNumber })?.title else { return nil }
        let formatted = SeanimeService.formattedEpisodeTitle(number: currentEpisodeNumber, rawTitle: raw)
        return (formatted == "Episode \(currentEpisodeNumber)") ? nil : formatted
    }

    private var activeSubtitleText: String? {
        guard selectedSubtitleId != "off", !subtitleCues.isEmpty else { return nil }
        let t = (isScrubbing ? scrubTime : currentTime) + subtitleSyncOffset
        return subtitleCues.first(where: { t >= $0.start && t <= $0.end })?.text
    }

    private var sleepTimerRemainingLabel: String? {
        if sleepTimerOption == .endOfEpisode { return "End of Episode" }
        guard let end = sleepTimerEndDate else { return nil }
        let rem = max(0, Int(end.timeIntervalSinceNow.rounded()))
        guard rem > 0 else { return nil }
        return String(format: "%d:%02d", rem / 60, rem % 60)
    }

    private var currentEpisodeCanonTag: EpisodeCanonTag {
        AnimeThemesAndFillerService.classifyEpisode(title: currentEpisodeTitle)
    }

    private var activeSkipInterval: AniSkipInterval? {
        let t = isScrubbing ? scrubTime : currentTime
        return skipIntervals.first(where: { t >= $0.startTime && t < ($0.endTime - 2.0) })
    }

    private var cachedAheadCount: Int {
        store.episodeCache.cachedAheadCount(
            anilistId: activeItem.anilistId,
            afterEpisode: currentEpisodeNumber,
            isDub: activeAudioIsDub,
            maxLookahead: max(store.episodeCache.episodesToCacheAhead, 3)
        )
    }

    private var offlineHUDLabel: String? {
        let ahead = cachedAheadCount
        if isPlayingOfflineCache && ahead > 0 {
            return "Offline Ready · Next \(ahead) Cached"
        } else if isPlayingOfflineCache {
            return "Offline Ready"
        } else if ahead > 0 {
            return "Next \(ahead) Cached"
        }
        return nil
    }

    private var loadTriggerKey: String {
        "\(activeItem.id)-ep\(currentEpisodeNumber)"
    }

    var body: some View {
        GeometryReader { containerGeo in
            let isCompactPortrait = horizontalSizeClass == .compact && containerGeo.size.width < 560

            ZStack {
                Color.black.ignoresSafeArea()

                // Real-Time Ambient Cinema Glow (reactive edges behind video in portrait/letterbox)
                if metalEngine.ambientGlowEnabled && !metalEngine.didFallbackToAVPlayerLayer {
                    ambientCinemaGlowBackdrop
                        .ignoresSafeArea()
                        .animation(.easeInOut(duration: 0.35), value: metalEngine.ambientColors)
                }

                // Hidden MPVolumeView bridge for smooth system volume control
                SystemVolumeBridge(targetVolume: $volumeSetTrigger)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)

                if let player, !isLoading, errorMessage == nil {
                    ZStack {
                        PlayerLayerView(
                            player: player,
                            videoGravity: useFillGravity ? .resizeAspectFill : .resizeAspect,
                            onPiPReady: { controller in
                                pipController = controller
                            },
                            onPiPStateChanged: { active in
                                isPiPActive = active
                            },
                            onRestoreUI: {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    showHUD = true
                                }
                                resetHUDTimer()
                            }
                        )
                        .opacity(metalEngine.shouldRenderWithMetal && metalEngine.hasExtractedPixelBuffer ? 0.01 : 1.0)

                        if metalEngine.shouldRenderWithMetal {
                            KomaMetalVideoView(
                                player: player,
                                engine: metalEngine,
                                upscalerMode: metalEngine.upscalerMode,
                                splitScreenCompare: metalEngine.splitScreenCompare,
                                splitPosition: metalEngine.splitPosition,
                                ambientGlowEnabled: metalEngine.ambientGlowEnabled,
                                useFillGravity: useFillGravity
                            )
                            .opacity(metalEngine.hasExtractedPixelBuffer ? 1.0 : 0.0)
                        }
                    }
                    .ignoresSafeArea()
                }

                // Pro Gesture Surface
                if !isLoading && errorMessage == nil {
                    gestureLayer
                }

                // Split-Screen Compare Draggable Liquid Glass Divider
                if metalEngine.shouldRenderWithMetal && metalEngine.upscalerMode != .off && metalEngine.splitScreenCompare && !isLoading && errorMessage == nil {
                    splitScreenCompareOverlay(width: containerGeo.size.width)
                }

                // Floating Watch Party Emoji Reactions
                ForEach(floatingReactions) { reaction in
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                                .frame(width: max(16, containerGeo.size.width * reaction.xFraction - 30))
                            VStack(spacing: 2) {
                                Text(reaction.emoji)
                                    .font(.system(size: 38))
                                Text(reaction.sender)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            Spacer()
                        }
                        Spacer()
                            .frame(height: 140)
                    }
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .scale.combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)))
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
                        Text("2x Speed >>")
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

            // Cumulative Double-Tap Seek Pill (Positioned DIRECTLY ABOVE Center Play/Pause Button)
            if cumulativeSkipSeconds != 0 && !showPostSeriesWatchNext {
                Text(cumulativeSkipSeconds > 0 ? "+\(cumulativeSkipSeconds)s" : "\(cumulativeSkipSeconds)s")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.35), radius: 8)
                    .offset(y: -70)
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

            // Pause-Screen Quick Power Pills ("Who's That VA?", "Ask AI Frame", "AI Lore", "<1f / 1f>")
            if !isPlaying && !isLoading && errorMessage == nil && !isScreenLocked && !showPostSeriesWatchNext {
                VStack {
                    Spacer()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button {
                                player?.currentItem?.step(byCount: -1)
                            } label: {
                                Text("<1f")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                player?.currentItem?.step(byCount: 1)
                            } label: {
                                Text("1f>")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                showCastSheet = true
                            } label: {
                                Label("Who's That VA?", systemImage: "person.wave.2.fill")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                if let img = metalEngine.captureCleanFrameImage(subtitleText: activeSubtitleText, player: player) {
                                    askFrameImage = img
                                } else {
                                    store.showToast("Frame not ready yet")
                                }
                            } label: {
                                Label("Ask AI Frame", systemImage: "sparkles")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(Color.purple.opacity(0.65), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                showLoreSheet = true
                            } label: {
                                Label("AI Lore", systemImage: "shield.checkered")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            if let subLine = activeSubtitleText, KomaAIEngine.shared.enableSubtitleSlangExplainer {
                                Button {
                                    slangSubtitleToExplain = subLine
                                } label: {
                                    Label("Explain Line", systemImage: "character.bubble.fill")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.bottom, showHUD ? 156 : 56)
                }
                .transition(.opacity)
            }

            // Frosted Cinema HUD
            if showHUD && !isScreenLocked && !isLoading && errorMessage == nil {
                cinemaHUD(isCompactPortrait: isCompactPortrait)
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

            // Smart AniSkip Floating Pill with Progress Ring (visible even if HUD is hidden)
            if let skipInterval = activeSkipInterval, !isScreenLocked, !isLoading, errorMessage == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            cancelAutoSkipCountdown()
                            autoSkippedIntervalIds.insert(skipInterval.id)
                            seekTo(seconds: skipInterval.endTime)
                            showSkipIndicator(skipInterval.skippedToast)
                        } label: {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .stroke(Color.white.opacity(0.24), lineWidth: 2.2)
                                    Circle()
                                        .trim(from: 0, to: skipInterval.progress(at: currentTime))
                                        .stroke(skipInterval.segmentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                    Image(systemName: "forward.end.fill")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .frame(width: 22, height: 22)

                                Text(skipInterval.label)
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(skipInterval.segmentColor.opacity(0.85), lineWidth: 1.2))
                            .shadow(color: .black.opacity(0.4), radius: 10)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 20)
                        .padding(.bottom, showHUD ? 124 : 28)
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // 3-Second Cancellable Auto-Skip Countdown Toast
            if let autoSkip = pendingAutoSkipInterval, !isScreenLocked, !isLoading, errorMessage == nil {
                VStack {
                    HStack(spacing: 12) {
                        Image(systemName: "forward.frame.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(autoSkip.segmentColor)
                        Text("Skipping \(autoSkip.chapterName) in \(autoSkipCountdownSeconds)s")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                        Button("Cancel") {
                            cancelAutoSkipCountdown()
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(autoSkip.segmentColor.opacity(0.75), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 10)
                    .padding(.top, showHUD ? 68 : 20)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Quote Studio Floating Session Tray
            if !quoteFrames.isEmpty && !isScreenLocked && !isLoading && errorMessage == nil && !showPostSeriesWatchNext {
                VStack {
                    Spacer()
                    HStack {
                        HStack(spacing: 8) {
                            Button {
                                showQuoteStudioSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "photo.stack.fill")
                                        .foregroundStyle(accentColor)
                                    Text("Quote Studio (\(quoteFrames.count)/4)")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            if quoteFrames.count < 4 {
                                Button {
                                    captureQuoteFrame()
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(accentColor.opacity(0.65), lineWidth: 0.9))
                        .shadow(color: .black.opacity(0.35), radius: 8)
                        .padding(.leading, 18)
                        .padding(.bottom, showHUD ? 124 : 28)

                        Spacer()
                    }
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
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

            // Up Next Card (Mid-Series) or Final-Episode Watch Next Pill
            if showUpNext && hasNextEpisode && !isLoading && errorMessage == nil && !showPostSeriesWatchNext {
                upNextCard
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if !hasNextEpisode && !showPostSeriesWatchNext && !isLoading && errorMessage == nil && duration > 30 && (duration - currentTime) <= 22 {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            openPostSeriesWatchNextScreen()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles.tv.fill")
                                    .foregroundStyle(accentColor)
                                Text("Series Finale · Watch Next")
                                    .font(.caption.weight(.bold))
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(accentColor.opacity(0.75), lineWidth: 1))
                            .shadow(color: .black.opacity(0.4), radius: 10)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 18)
                        .padding(.bottom, showHUD ? 124 : 26)
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // Non-Blocking Post-Watch Cache Cleanup Banner ("Ask Me" policy)
            if let prompt = cleanupPrompt, !showPostSeriesWatchNext {
                postWatchCleanupBanner(prompt)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Crunchyroll-Style Multi-Show "Watch Next" Post-Series End-Screen
            if showPostSeriesWatchNext {
                postSeriesWatchNextOverlay
                    .transition(.opacity)
            }
            }
        }
        .statusBarHidden(!showHUD || isScreenLocked)
        .komaUndoBanner(
            placement: .playerTop,
            topOffset: (showHUD && !isScreenLocked && !showPostSeriesWatchNext) ? 62 : 14
        )
        .environment(\.colorScheme, .dark)
        .focusable()
        .onKeyPress(.space) {
            togglePlayPause()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            performCumulativeSeek(-10)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            performCumulativeSeek(10)
            return .handled
        }
        .onKeyPress(.upArrow) {
            let next = min(1.0, volumeLevel + 0.1)
            volumeLevel = next
            volumeSetTrigger = next
            return .handled
        }
        .onKeyPress(.downArrow) {
            let next = max(0.0, volumeLevel - 0.1)
            volumeLevel = next
            volumeSetTrigger = next
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in
            useFillGravity.toggle()
            return .handled
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            configureAudioSession()
            metalEngine.reloadPreferencesFromDefaults()
            wireWatchPartyCallbacks()
            OrientationManager.shared.unlockForVideo(preferLandscape: true)
            resetHUDTimer()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            endSpeedBoostIfNeeded()
            cancelAutoSkipCountdown()
            syncService.onWatchPartyStateReceived = nil
            syncService.onWatchPartyReactionReceived = nil
            persistCurrentWatchPosition(force: true)
            store.episodeCache.cancelAutoPreCache()
            store.episodeCache.activePlaybackEpisodeId = nil
            store.watchTime.flushNow()
            store.scheduleCloudSyncPush()
            streamLoadTask?.cancel()
            sleepTimerTask?.cancel()
            hudHideTask?.cancel()
            upNextTimerTask?.cancel()
            skipOverlayTask?.cancel()
            resumeToastTask?.cancel()
            cleanupPlayer()
            store.episodeCache.flushDeferredAutoDeletes()
            OrientationManager.shared.lockPortrait()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                UIApplication.shared.isIdleTimerDisabled = true
            } else if newPhase == .background || newPhase == .inactive {
                UIApplication.shared.isIdleTimerDisabled = false
                endSpeedBoostIfNeeded()
                lastWatchTickWallClock = nil
                captureOfflinePlaybackStateForSuspend()
                persistCurrentWatchPosition(force: true)
                store.watchTime.flushNow()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            captureOfflinePlaybackStateForSuspend()
            persistCurrentWatchPosition(force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            captureOfflinePlaybackStateForSuspend()
            persistCurrentWatchPosition(force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await recoverOfflineHLSPlaybackOnForegroundIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await recoverOfflineHLSPlaybackOnForegroundIfNeeded() }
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
        .sheet(isPresented: $showCastSheet) {
            VoiceActorCastSheet(animeTitle: activeItem.title, anilistId: activeItem.anilistId, accentColor: accentColor)
                .environmentObject(store)
        }
        .sheet(isPresented: $showLoreSheet) {
            SpoilerSafeLoreCompanionSheet(
                title: activeItem.title,
                isManga: false,
                currentUnitNumber: currentEpisodeNumber,
                accentColor: accentColor
            )
        }
        .sheet(isPresented: $showAudioEQSheet) {
            AudioEQAndSleepTimerSheet(
                sleepTimerOption: $sleepTimerOption,
                sleepTimerRemainingText: sleepTimerRemainingLabel,
                accentColor: accentColor,
                onSelectSleepTimer: { opt in
                    configureSleepTimer(opt)
                }
            )
        }
        .sheet(isPresented: $showOPEDSheet) {
            OPEDSongFinderSheet(animeTitle: activeItem.title, accentColor: accentColor)
        }
        .sheet(isPresented: $showSceneFinderSheet) {
            SceneFinderSheet().environmentObject(store)
        }
        .sheet(isPresented: Binding(
            get: { askFrameImage != nil },
            set: { if !$0 { askFrameImage = nil } }
        )) {
            if let img = askFrameImage {
                AskAIAboutFrameSheet(
                    title: activeItem.title,
                    episodeNumber: currentEpisodeNumber,
                    frameImage: img,
                    subtitleText: activeSubtitleText,
                    accentColor: accentColor
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { slangSubtitleToExplain != nil },
            set: { if !$0 { slangSubtitleToExplain = nil } }
        )) {
            if let line = slangSubtitleToExplain {
                SubtitleSlangExplainerSheet(
                    title: activeItem.title,
                    episodeNumber: currentEpisodeNumber,
                    subtitleLine: line,
                    accentColor: accentColor
                )
            }
        }
        .sheet(isPresented: $showQuoteStudioSheet) {
            QuoteStudioCollageSheet(
                animeTitle: activeItem.title,
                episodeNumber: currentEpisodeNumber,
                frames: $quoteFrames,
                accentColor: accentColor,
                onSavedToast: { msg in store.showToast(msg) }
            )
        }
        .sheet(isPresented: $showWatchPartySheet) {
            WatchPartySheet(
                mediaTitle: activeItem.title,
                episodeNumber: currentEpisodeNumber,
                accentColor: accentColor,
                onBroadcastNow: { broadcastWatchPartyStateNow() },
                onSendReaction: { emoji in spawnFloatingReaction(emoji: emoji, sender: syncService.localDisplayName) }
            )
        }
        .sheet(isPresented: $showHandoffSheet) {
            SendToNearbyDeviceSheet(
                payload: DeviceHandoffPayload(
                    id: UUID(),
                    kind: .anime,
                    senderName: syncService.localDisplayName,
                    anilistId: activeItem.anilistId,
                    title: activeItem.title,
                    coverURL: activeItem.coverURL,
                    episodeNumber: currentEpisodeNumber,
                    chapterNumber: nil,
                    timestampSeconds: currentTime,
                    pageIndex: nil,
                    isDub: activeAudioIsDub,
                    sourceURL: selectedSource?.url,
                    providerId: selectedProvider
                ),
                accentColor: accentColor,
                onSent: { msg in store.showToast(msg) }
            )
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
                subtitleSyncOffset: $subtitleSyncOffset,
                upscalerMode: Binding(
                    get: { metalEngine.upscalerMode },
                    set: { metalEngine.upscalerMode = $0 }
                ),
                splitScreenCompare: Binding(
                    get: { metalEngine.splitScreenCompare },
                    set: { metalEngine.splitScreenCompare = $0 }
                ),
                ambientGlowEnabled: Binding(
                    get: { metalEngine.ambientGlowEnabled },
                    set: { metalEngine.ambientGlowEnabled = $0 }
                ),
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

    // MARK: - Gesture Layer (UIKit Recognizer Bridge — Guaranteed 2x Speed Release)
    private var gestureLayer: some View {
        ZStack {
            if showPostSeriesWatchNext {
                EmptyView()
            } else if isScreenLocked {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showUnlockPill.toggle()
                        }
                    }
            } else {
                PlayerProGestureSurface(
                    onSingleTap: {
                        toggleHUD()
                    },
                    onDoubleTapSeek: { deltaSeconds in
                        performCumulativeSeek(deltaSeconds)
                    },
                    onSpeedBoostChanged: { active in
                        if active {
                            beginSpeedBoost()
                        } else {
                            endSpeedBoostIfNeeded()
                        }
                    },
                    onPanBegan: { startX, width, isHorizontal in
                        if isSpeedBoosted { return }
                        if isHorizontal {
                            gestureDragMode = .seek
                            dragStartTime = currentTime
                            isScrubbing = true
                            hudHideTask?.cancel()
                        } else if startX < width * 0.5 {
                            gestureDragMode = .brightness
                            brightnessLevel = UIScreen.main.brightness
                            showBrightnessHUD = true
                        } else {
                            gestureDragMode = .volume
                            volumeLevel = AVAudioSession.sharedInstance().outputVolume
                            showVolumeHUD = true
                        }
                    },
                    onPanChanged: { translationX, translationY, width, height in
                        guard !isSpeedBoosted else { return }
                        let safeW = max(width, 1)
                        let safeH = max(height, 1)
                        switch gestureDragMode {
                        case .seek:
                            let delta = Double(translationX / safeW) * 180.0
                            let target = min(max(0, dragStartTime + delta), max(duration, 1))
                            horizontalSeekDelta = target - dragStartTime
                            scrubTime = target
                        case .brightness:
                            let delta = -translationY / (safeH * 0.65)
                            let next = min(max(0.05, brightnessLevel + delta * 0.12), 1.0)
                            brightnessLevel = next
                            UIScreen.main.brightness = next
                        case .volume:
                            let delta = Float(-translationY / (safeH * 0.65))
                            let next = min(max(0.0, volumeLevel + delta * 0.12), 1.0)
                            volumeLevel = next
                            volumeSetTrigger = next
                        case .none:
                            break
                        }
                    },
                    onPanEnded: {
                        if gestureDragMode == .seek {
                            isScrubbing = false
                            seekTo(seconds: scrubTime)
                            resetHUDTimer()
                        }
                        gestureDragMode = nil
                        showBrightnessHUD = false
                        showVolumeHUD = false
                    },
                    onPinchEnded: { scale in
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            if scale > 1.08 {
                                useFillGravity = true
                            } else if scale < 0.92 {
                                useFillGravity = false
                            }
                        }
                    }
                )
            }
        }
        .ignoresSafeArea()
    }

    private func beginSpeedBoost() {
        guard isPlaying, !isLoading, errorMessage == nil, !isScreenLocked else { return }
        if !isSpeedBoosted {
            preBoostPlaybackRate = playbackRate
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeInOut(duration: 0.14)) {
            isSpeedBoosted = true
        }
        player?.rate = 2.0
    }

    private func endSpeedBoostIfNeeded() {
        guard isSpeedBoosted else { return }
        withAnimation(.easeInOut(duration: 0.14)) {
            isSpeedBoosted = false
        }
        if isPlaying {
            player?.rate = preBoostPlaybackRate
        }
    }

    // MARK: - Ambient Cinema Glow Backdrop & Split-Screen Compare Overlay
    private var ambientCinemaGlowBackdrop: some View {
        let edges = metalEngine.ambientColors
        return ZStack {
            LinearGradient(
                colors: [edges.top.opacity(0.68), Color.black.opacity(0.92), edges.bottom.opacity(0.68)],
                startPoint: .top,
                endPoint: .bottom
            )
            LinearGradient(
                colors: [edges.left.opacity(0.42), Color.clear, edges.right.opacity(0.42)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        .blur(radius: 36)
    }

    private func splitScreenCompareOverlay(width: CGFloat) -> some View {
        let clampedPos = min(max(metalEngine.splitPosition, 0.08), 0.92)
        let xOffset = width * clampedPos
        return ZStack(alignment: .leading) {
            VStack {
                HStack {
                    Text("Original")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                    Spacer()
                    Text(metalEngine.upscalerMode.shortLabel)
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(accentColor.opacity(0.8), lineWidth: 0.9))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                .padding(.top, showHUD ? 74 : 24)
                Spacer()
            }
            .allowsHitTesting(false)

            // Vertical hairline + Liquid Glass draggable handle
            ZStack {
                Rectangle()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 2)
                    .shadow(color: .black.opacity(0.55), radius: 4)

                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 8)
            }
            .frame(width: 48)
            .contentShape(Rectangle())
            .offset(x: xOffset - 24)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let ratio = min(max(value.location.x / max(width, 1), 0.08), 0.92)
                        metalEngine.splitPosition = ratio
                        hudHideTask?.cancel()
                    }
                    .onEnded { _ in
                        resetHUDTimer()
                    }
            )
        }
        .ignoresSafeArea()
    }

    private func captureQuoteFrame() {
        guard quoteFrames.count < 4 else {
            showQuoteStudioSheet = true
            return
        }
        guard let img = metalEngine.captureCleanFrameImage(subtitleText: activeSubtitleText, player: player) else {
            store.showToast("Wait for video frame to load before capturing")
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        quoteFrames.append(
            CapturedQuoteFrame(
                image: img,
                timestampSeconds: currentTime,
                subtitleText: activeSubtitleText
            )
        )
        store.showToast("Captured frame \(quoteFrames.count)/4. Tap Quote Studio to stitch.")
    }

    // MARK: - Frosted Cinema HUD
    private func cinemaHUD(isCompactPortrait: Bool) -> some View {
        let isPad = KomaLayout.isPad
        let glowTint = metalEngine.ambientGlowEnabled ? metalEngine.ambientColors.tint.opacity(0.24) : Color.clear
        return VStack(spacing: 0) {
            // Top Bar (Responsive: Compact Portrait never clips icons!)
            HStack(spacing: isCompactPortrait ? 6 : 10) {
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
                    Text(activeItem.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text("E\(currentEpisodeNumber)" + (isCompactPortrait ? "" : (currentEpisodeTitle.map { " · \($0)" } ?? "")))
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
                            let badgeText = (isCompactPortrait || activeProviderName.isEmpty) ? modeLabel : "\(modeLabel) • \(activeProviderName)"
                            HStack(spacing: 3) {
                                Text(badgeText)
                                    .lineLimit(1)
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 6)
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

                        if !isCompactPortrait, let offlineLabel = offlineHUDLabel {
                            HStack(spacing: 3) {
                                Image(systemName: isPlayingOfflineCache ? "checkmark.icloud.fill" : "arrow.down.circle.fill")
                                    .font(.system(size: 8, weight: .bold))
                                Text(offlineLabel)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.26), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.green.opacity(0.65), lineWidth: 0.6))
                            .foregroundStyle(.white)
                        }
                    }
                }
                .layoutPriority(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                // Primary Controls (Always visible in both Portrait & Landscape)
                AirPlayRoutePicker()
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())

                if AVPictureInPictureController.isPictureInPictureSupported() {
                    Button {
                        if let pip = pipController, !pip.isPictureInPictureActive {
                            pip.startPictureInPicture()
                        }
                    } label: {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }

                Button {
                    OrientationManager.shared.toggleLandscapePortrait()
                    resetHUDTimer()
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }

                if isCompactPortrait {
                    // Portrait Overflow Liquid Glass Menu (Zero Clipping!)
                    Menu {
                        Menu {
                            ForEach(KomaUpscalerMode.allCases) { mode in
                                Button {
                                    metalEngine.upscalerMode = mode
                                    store.showToast("Upscaler: \(mode.rawValue)")
                                } label: {
                                    Label(mode.rawValue, systemImage: metalEngine.upscalerMode == mode ? "checkmark" : "sparkles")
                                }
                            }
                            if metalEngine.upscalerMode != .off {
                                Divider()
                                Button {
                                    metalEngine.splitScreenCompare.toggle()
                                } label: {
                                    Label(
                                        metalEngine.splitScreenCompare ? "Hide Split Compare" : "Split Compare",
                                        systemImage: "rectangle.split.2x1"
                                    )
                                }
                            }
                            Divider()
                            Button {
                                metalEngine.ambientGlowEnabled.toggle()
                            } label: {
                                Label(
                                    "Ambient Glow",
                                    systemImage: metalEngine.ambientGlowEnabled ? "checkmark" : "sun.max"
                                )
                            }
                        } label: {
                            Label("Anime4K & Glow (\(metalEngine.upscalerMode.shortLabel))", systemImage: "wand.and.stars")
                        }

                        Button {
                            captureQuoteFrame()
                        } label: {
                            Label("Quote Studio (Capture Frame)", systemImage: "camera.viewfinder")
                        }

                        if !quoteFrames.isEmpty {
                            Button {
                                showQuoteStudioSheet = true
                            } label: {
                                Label("Open Quote Collage (\(quoteFrames.count))", systemImage: "photo.stack")
                            }
                        }

                        Divider()

                        Button {
                            showWatchPartySheet = true
                        } label: {
                            Label(
                                syncService.watchPartyRole == .none ? "LAN Watch Party" : "Watch Party (Active)",
                                systemImage: "person.2.wave.2.fill"
                            )
                        }

                        Button {
                            showHandoffSheet = true
                        } label: {
                            Label("Send to Nearby Device", systemImage: "iphone.and.arrow.forward")
                        }

                        Button {
                            minimizeToMiniPlayer()
                        } label: {
                            Label("Minimize to Mini Player", systemImage: "pip.swap")
                        }

                        Divider()

                        Button { showCastSheet = true } label: { Label("Who's That VA?", systemImage: "person.wave.2.fill") }
                        Button { showLoreSheet = true } label: { Label("AI Lore", systemImage: "sparkles") }
                        Button { showAudioEQSheet = true } label: { Label("Audio EQ, Haptics & Sleep Timer", systemImage: "slider.vertical.3") }
                        Button { showOPEDSheet = true } label: { Label("OP & ED Song Finder", systemImage: "music.note") }
                        Button { showSceneFinderSheet = true } label: { Label("Scene Finder", systemImage: "viewfinder") }

                        Divider()

                        Button {
                            useFillGravity.toggle()
                            resetHUDTimer()
                        } label: {
                            Label(
                                useFillGravity ? "Aspect Ratio: Fit" : "Aspect Ratio: Fill",
                                systemImage: useFillGravity ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                            )
                        }

                        Button {
                            endSpeedBoostIfNeeded()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isScreenLocked = true
                                showUnlockPill = true
                                showHUD = false
                            }
                        } label: {
                            Label("Lock Screen", systemImage: "lock.fill")
                        }

                        Menu {
                            Button { openCurrentInExternal(.vlc) } label: { Label("Open in VLC", systemImage: "play.circle") }
                            Button { openCurrentInExternal(.infuse) } label: { Label("Open in Infuse", systemImage: "film") }
                            Button { openCurrentInExternal(.outplayer) } label: { Label("Open in Outplayer", systemImage: "play.tv") }
                            Divider()
                            Button { copyActiveStreamURL() } label: { Label("Copy Stream URL", systemImage: "doc.on.doc") }
                        } label: {
                            Label("External Player (VLC / Infuse)", systemImage: "arrow.up.forward.app")
                        }

                        Divider()

                        Button {
                            hudHideTask?.cancel()
                            showSettingsSheet = true
                        } label: {
                            Label("Player Settings", systemImage: "gearshape.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                            .foregroundStyle(.white)
                    }
                } else {
                    // Landscape / iPad Full Horizontal Toolbar
                    Menu {
                        ForEach(KomaUpscalerMode.allCases) { mode in
                            Button {
                                metalEngine.upscalerMode = mode
                                store.showToast("Upscaler: \(mode.rawValue)")
                            } label: {
                                Label(mode.rawValue, systemImage: metalEngine.upscalerMode == mode ? "checkmark" : "sparkles")
                            }
                        }
                        if metalEngine.upscalerMode != .off {
                            Divider()
                            Button {
                                metalEngine.splitScreenCompare.toggle()
                            } label: {
                                Label(
                                    metalEngine.splitScreenCompare ? "Hide Split Compare" : "Split-Screen Compare",
                                    systemImage: "rectangle.split.2x1"
                                )
                            }
                        }
                        Divider()
                        Button {
                            metalEngine.ambientGlowEnabled.toggle()
                        } label: {
                            Label("Ambient Glow", systemImage: metalEngine.ambientGlowEnabled ? "checkmark" : "sun.max")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 11, weight: .bold))
                            if metalEngine.upscalerMode != .off {
                                Text(metalEngine.upscalerMode.shortLabel)
                                    .font(.system(size: 10, weight: .heavy))
                            }
                        }
                        .padding(.horizontal, metalEngine.upscalerMode != .off ? 9 : 0)
                        .frame(minWidth: 34, minHeight: 34)
                        .background(
                            metalEngine.upscalerMode != .off ? accentColor.opacity(0.45) : Color.clear,
                            in: Capsule()
                        )
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                    }

                    Button {
                        captureQuoteFrame()
                    } label: {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        showWatchPartySheet = true
                    } label: {
                        Image(systemName: "person.2.wave.2.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(syncService.watchPartyRole != .none ? accentColor.opacity(0.45) : Color.clear, in: Circle())
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        showHandoffSheet = true
                    } label: {
                        Image(systemName: "iphone.and.arrow.forward")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        endSpeedBoostIfNeeded()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isScreenLocked = true
                            showUnlockPill = true
                            showHUD = false
                        }
                    } label: {
                        Image(systemName: "lock.open")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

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
                        .frame(height: 34)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button { openCurrentInExternal(.vlc) } label: { Label("Open in VLC", systemImage: "play.circle") }
                        Button { openCurrentInExternal(.infuse) } label: { Label("Open in Infuse", systemImage: "film") }
                        Button { openCurrentInExternal(.outplayer) } label: { Label("Open in Outplayer", systemImage: "play.tv") }
                        Divider()
                        Button { copyActiveStreamURL() } label: { Label("Copy Stream URL", systemImage: "doc.on.doc") }
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        showAudioEQSheet = true
                    } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        minimizeToMiniPlayer()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }

                    Button {
                        hudHideTask?.cancel()
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, isPad ? 28 : 14)
            .padding(.top, isPad ? 16 : 10)
            .padding(.bottom, 18)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.75), glowTint, Color.clear],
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

                    if skipIntervals.isEmpty {
                        let customSkip = Int(PlayerPreferencesEngine.shared.customSkipSeconds(for: activeItem.anilistId))
                        Button {
                            performCumulativeSeek(customSkip)
                        } label: {
                            Text("+\(customSkip)s")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                                .foregroundStyle(.white)
                        }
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
            .background(glowTint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
            let hoveredSegment = skipIntervals.first(where: { activeTime >= $0.startTime && activeTime <= $0.endTime })

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: isScrubbing ? 7 : 5)

                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: width * bufferedRatio, height: isScrubbing ? 7 : 5)

                Capsule()
                    .fill(Color.white)
                    .frame(width: width * progressRatio, height: isScrubbing ? 7 : 5)

                // Color-coded AniSkip chapter segment overlays (Cyan OP, Purple ED, Amber Recap)
                if duration > 0 {
                    ForEach(skipIntervals) { interval in
                        let startX = width * min(max(interval.startTime / safeDuration, 0), 1)
                        let endX = width * min(max(interval.endTime / safeDuration, 0), 1)
                        Capsule()
                            .fill(interval.segmentColor.opacity(0.92))
                            .frame(width: max(5, endX - startX), height: isScrubbing ? 8 : 5)
                            .offset(x: startX)
                    }
                }

                // Floating timestamp + segment-name preview pill above scrubber thumb while scrubbing
                if isScrubbing {
                    let thumbX = max(56, min(width - 56, width * progressRatio))
                    HStack(spacing: 5) {
                        Text(formatTime(scrubTime))
                            .font(.caption2.weight(.bold).monospacedDigit())
                        if let hoveredSegment {
                            Text("· \(hoveredSegment.chapterName)")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(hoveredSegment.segmentColor)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            (hoveredSegment?.segmentColor ?? Color.white).opacity(0.65),
                            lineWidth: 0.8
                        )
                    )
                    .fixedSize()
                    .position(x: thumbX, y: -16)
                    .allowsHitTesting(false)
                }

                Circle()
                    .fill(hoveredSegment?.segmentColor ?? Color.white)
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
                    Task { await retryPlaybackFromErrorOverlay() }
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)

                if isPlayingOfflineCache && !store.isEffectivelyOffline {
                    Button("Stream Online") {
                        Task { await loadSources(skipOfflineCache: true) }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                } else if isDub {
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

    private func loadSources(
        skipOfflineCache: Bool = false,
        forceHLSServerRestart: Bool = false,
        overrideResumeSeconds: Double? = nil
    ) async {
        cleanupPlayer()
        store.episodeCache.flushDeferredAutoDeletes()
        isLoading = true
        isBuffering = true
        errorMessage = nil
        failedSourceURLs = []
        showUpNext = false
        upNextDismissed = false
        showPostSeriesWatchNext = false
        isPlayingOfflineCache = false
        activeOfflineRecord = nil
        pendingExactRecoveryCMTime = nil
        didAttemptAutoHLSServerRetry = forceHLSServerRestart
        didTriggerRollingPreCache = false
        didTriggerPostWatchCleanup = false
        cleanupPrompt = nil
        upNextTimerTask?.cancel()
        subtitleCues = []
        skipIntervals = []
        autoSkippedIntervalIds = []
        didRefetchAniSkipWithDuration = false
        cancelAutoSkipCountdown()

        if !didApplyHandoffTimestamp,
           let directURL = context.handoffStreamURL,
           !directURL.isEmpty,
           URL(string: directURL) != nil {
            let handoffSource = SeanimeVideoSource(
                server: "Nearby Device Handoff",
                url: directURL,
                quality: "Handoff",
                type: directURL.lowercased().contains(".m3u8") ? "m3u8" : "mp4",
                headers: nil,
                subtitles: nil
            )
            sources = [handoffSource]
            activeAudioIsDub = isDub
            isLoading = false
            selectSource(handoffSource, preserveTime: overrideResumeSeconds)
            return
        }

        // 1. Offline-First Check: Play directly from EpisodeCacheManager disk/loopback before any network calls!
        if !skipOfflineCache,
           let offline = await store.episodeCache.prepareOfflinePlayback(
            anilistId: activeItem.anilistId,
            episodeNumber: currentEpisodeNumber,
            preferredDub: isDub,
            allowFallbackAudio: true,
            forceServerRestart: forceHLSServerRestart
        ) {
            isPlayingOfflineCache = true
            activeOfflineRecord = offline.record
            if offline.record.isHLS {
                activeHLSServerPort = LocalHLSServer.shared.currentPort
                activeHLSServerGeneration = LocalHLSServer.shared.restartGeneration
            } else {
                activeHLSServerPort = 0
                activeHLSServerGeneration = 0
            }
            activeAudioIsDub = offline.record.isDub
            isDub = offline.record.isDub
            activeProviderName = offline.record.providerName.isEmpty ? "Offline" : offline.record.providerName
            if !offline.record.providerId.isEmpty {
                selectedProvider = offline.record.providerId
            }

            if episodes.isEmpty, let alId = activeItem.anilistId {
                let cachedEps = store.episodeCache.records.values
                    .filter { $0.anilistId == alId }
                    .sorted { $0.episodeNumber < $1.episodeNumber }
                    .map { rec in
                        SeanimeEpisode(number: rec.episodeNumber, title: rec.episodeTitle, image: nil, description: nil)
                    }
                if !cachedEps.isEmpty {
                    episodes = cachedEps
                }
            }

            let localSource = SeanimeVideoSource(
                server: offline.record.isPinnedDownload ? "Offline Download" : "Smart Cache",
                url: offline.playbackURL.absoluteString,
                quality: offline.record.formattedSize,
                type: offline.record.isHLS ? "m3u8" : "mp4",
                headers: nil,
                subtitles: offline.subtitleTracks
            )
            sources = [localSource]
            isLoading = false
            if let overrideResumeSeconds, overrideResumeSeconds > 0.5 {
                pendingExactRecoveryCMTime = CMTime(seconds: overrideResumeSeconds, preferredTimescale: 600)
                pendingRecoveryShouldPlay = true
            }
            selectSource(localSource)

            if !store.isEffectivelyOffline, (activeItem.malId != nil || activeItem.anilistId != nil) {
                let ep = currentEpisodeNumber
                let malId = activeItem.malId
                let alId = activeItem.anilistId
                Task {
                    let fetched = await AniSkipService.fetchSkipTimes(malId: malId, anilistId: alId, episodeNumber: ep, episodeLength: duration)
                    if currentEpisodeNumber == ep && !fetched.isEmpty {
                        skipIntervals = fetched
                    }
                }
            }
            return
        }

        if !store.isEffectivelyOffline, (activeItem.malId != nil || activeItem.anilistId != nil) {
            let ep = currentEpisodeNumber
            let malId = activeItem.malId
            let alId = activeItem.anilistId
            Task {
                let fetched = await AniSkipService.fetchSkipTimes(malId: malId, anilistId: alId, episodeNumber: ep, episodeLength: duration)
                if currentEpisodeNumber == ep && !fetched.isEmpty {
                    skipIntervals = fetched
                }
            }
        }

        if let bridgeSourceId = activePCBridgeSourceId {
            do {
                let bridge = KomaPCBridgeService.shared
                guard bridge.isConfiguredOrDiscovered else {
                    throw SeanimeError.notConfigured
                }
                if pcBridgeEpisodes.isEmpty {
                    let titles = ([activeItem.title, activeItem.romajiTitle, activeItem.subtitle] + (activeItem.synonyms ?? [])).compactMap { $0 }
                    if let matched = await bridge.autoMatchAnimeOnPC(
                        titles: titles,
                        anilistId: activeItem.anilistId,
                        includeNsfw: store.showNSFWContent
                    ) {
                        pcBridgeEpisodes = matched.episodes
                        activePCBridgeSourceId = matched.source.id
                        episodes = matched.episodes.map {
                            SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                        }
                    }
                }
                let effectiveSourceId = activePCBridgeSourceId ?? bridgeSourceId
                let sortedBridgeEps = pcBridgeEpisodes.sorted { $0.episodeNumber < $1.episodeNumber }
                let targetEp = sortedBridgeEps.first(where: { max(1, Int($0.episodeNumber.rounded())) == currentEpisodeNumber })
                    ?? (currentEpisodeNumber >= 1 && currentEpisodeNumber <= sortedBridgeEps.count ? sortedBridgeEps[currentEpisodeNumber - 1] : sortedBridgeEps.first)
                guard let targetEp else {
                    throw SeanimeError.noSources
                }

                let videos = try await bridge.fetchVideos(sourceId: effectiveSourceId, url: targetEp.url)
                let localSubs: [SeanimeSubtitle] = {
                    guard effectiveSourceId == "local:anime" else { return [] }
                    let itemId = targetEp.url
                        .replacingOccurrences(of: "/api/v1/local/stream/", with: "")
                        .components(separatedBy: "/")
                        .first?
                        .components(separatedBy: "?")
                        .first ?? ""
                    guard !itemId.isEmpty else { return [] }
                    let subCount: Int
                    if let cachedMatch = bridge.cachedLocalLibrary.first(where: { $0.id == itemId }) {
                        subCount = cachedMatch.subtitleCount
                    } else {
                        subCount = activePCBridgeLocalSubtitleCount
                    }
                    return bridge.localSubtitleTracks(for: itemId, count: subCount)
                }()

                let mappedSources: [SeanimeVideoSource] = videos.compactMap { v in
                    guard let proxied = bridge.proxiedURL(pathOrURL: v.url)?.absoluteString else { return nil }
                    let isHLS = (v.isM3u8 == true) || v.url.lowercased().contains(".m3u8")
                    return SeanimeVideoSource(
                        server: effectiveSourceId == "local:anime" ? "PC Local Folder" : "Windows PC",
                        url: proxied,
                        quality: v.quality,
                        type: isHLS ? "m3u8" : "mp4",
                        headers: nil,
                        subtitles: localSubs.isEmpty ? nil : localSubs
                    )
                }

                guard let preferred = mappedSources.first else {
                    throw SeanimeError.noSources
                }

                activeProviderName = effectiveSourceId == "local:anime" ? "PC Local Folder" : (bridge.discoveredBridgeName ?? "Windows PC")
                selectedProvider = effectiveSourceId
                sources = mappedSources
                isLoading = false
                selectSource(preferred, preserveTime: overrideResumeSeconds)
                return
            } catch {
                if error is CancellationError { return }
                isLoading = false
                isBuffering = false
                errorMessage = "PC connection error: \(error.localizedDescription)"
                return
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
                        query: activeItem.title,
                        alternativeQueries: [activeItem.subtitle].compactMap { $0 }
                    )
                    guard let best = hits.first else {
                        throw JSExtensionError.invalidReturnValue("No match found in \(directMod.name) for \"\(activeItem.title)\".", logs: [])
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

        guard let mediaId = activeItem.anilistId else {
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
        if activePCBridgeSourceId != nil {
            store.showToast("Audio switching is not available on this PC source")
            return
        }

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
            store.watchHistory.setPreferredAudio(item: activeItem, isDub: targetDub, provider: directMod.id)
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
                    store.watchHistory.setPreferredAudio(item: activeItem, isDub: previousDub, provider: directMod.id)
                    withAnimation(.easeOut(duration: 0.2)) {
                        switchingBannerText = nil
                    }
                    store.showToast("No \(targetDub ? "English Dub" : "Sub") found — staying on \(previousDub ? "Dub" : "Sub")")
                }
            }
            return
        }

        guard let mediaId = activeItem.anilistId else { return }
        let previousDub = activeAudioIsDub
        let previousProvider = selectedProvider
        let previousProviderName = activeProviderName
        let capturedTime = currentTime

        streamLoadTask?.cancel()
        isDub = targetDub
        store.watchHistory.setPreferredAudio(item: activeItem, isDub: targetDub, provider: selectedProvider)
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
                store.watchHistory.setPreferredAudio(item: activeItem, isDub: targetDub, provider: resolved.providerId)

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
                store.watchHistory.setPreferredAudio(item: activeItem, isDub: previousDub, provider: previousProvider)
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
                        query: activeItem.title,
                        alternativeQueries: [activeItem.subtitle].compactMap { $0 }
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
                    store.watchHistory.setPreferredAudio(item: activeItem, isDub: effectiveDub, provider: directMod.id)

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

        guard let mediaId = activeItem.anilistId else { return }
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
                store.watchHistory.setPreferredAudio(item: activeItem, isDub: activeAudioIsDub, provider: resolved.providerId)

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
        if !didApplyHandoffTimestamp, let handoffSeconds = context.initialStartSeconds, handoffSeconds > 1 {
            didApplyHandoffTimestamp = true
            pendingResumeSeconds = handoffSeconds
            suppressResumeToastOnce = false
        } else if isSeamlessSwitch || isSwitchingQualityOnSameEp {
            pendingResumeSeconds = inMemoryPosition
            suppressResumeToastOnce = true
        } else {
            pendingResumeSeconds = store.watchHistory
                .record(for: activeItem.anilistId)?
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
            item: activeItem,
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
        playerItem.preferredForwardBufferDuration = 120
        metalEngine.attach(to: playerItem)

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
                        if skipIntervals.isEmpty && !didRefetchAniSkipWithDuration && !store.isEffectivelyOffline {
                            didRefetchAniSkipWithDuration = true
                            let ep = currentEpisodeNumber
                            let malId = activeItem.malId
                            let alId = activeItem.anilistId
                            Task {
                                let fetched = await AniSkipService.fetchSkipTimes(malId: malId, anilistId: alId, episodeNumber: ep, episodeLength: dur)
                                if currentEpisodeNumber == ep && !fetched.isEmpty {
                                    skipIntervals = fetched
                                }
                            }
                        }
                    }
                    await applyHLSAudioTrack(to: observedItem, preferDub: activeAudioIsDub)
                    if let recoveryCM = pendingExactRecoveryCMTime {
                        let shouldPlayAfterRecovery = pendingRecoveryShouldPlay
                        pendingExactRecoveryCMTime = nil
                        pendingResumeSeconds = nil
                        suppressResumeToastOnce = false
                        let sec = recoveryCM.seconds
                        if sec.isFinite && sec > 0.2 && (duration <= 0 || sec < duration) {
                            _ = await avPlayer.seek(to: recoveryCM, toleranceBefore: .zero, toleranceAfter: .zero)
                            currentTime = sec
                        }
                        if shouldPlayAfterRecovery {
                            avPlayer.play()
                            avPlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
                            isPlaying = true
                        } else {
                            avPlayer.pause()
                            isPlaying = false
                        }
                    } else if let resumeOffset = pendingResumeSeconds {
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
                    let itemErr = observedItem.error as NSError?
                    let underlying = itemErr?.userInfo[NSUnderlyingErrorKey] as? NSError
                    let primary = underlying ?? itemErr
                    let domain = primary?.domain ?? "UnknownDomain"
                    let code = primary?.code ?? -1
                    let reason = primary?.localizedDescription ?? observedItem.error?.localizedDescription ?? "Stream playback failed."
                    let sourceURLDesc = selectedSource?.url ?? "nil"
                    print("[AnimePlayerView] AVPlayerItem failed (offline=\(isPlayingOfflineCache), url=\(sourceURLDesc), domain=\(domain), code=\(code)): \(reason)")

                    if isPlayingOfflineCache, activeOfflineRecord?.isHLS == true {
                        // If suspended/locked in background, wait for foreground recovery instead of flashing an error.
                        if scenePhase != .active {
                            return
                        }
                        // One automatic server restart + seamless item recreation before ever surfacing an error.
                        if !didAttemptAutoHLSServerRetry {
                            didAttemptAutoHLSServerRetry = true
                            let savedTime = savedLockScreenCMTime
                                ?? CMTime(seconds: max(0, currentTime), preferredTimescale: 600)
                            await reloadCachedHLSItemSeamlessly(
                                at: savedTime,
                                autoPlay: true,
                                forceServerRestart: true
                            )
                            return
                        }
                    }

                    if !isPlayingOfflineCache,
                       let currentURL = selectedSource?.url,
                       !currentURL.isEmpty {
                        failedSourceURLs.insert(currentURL)
                        if let nextMirror = AnimeStreamFailoverHelper.nextCandidate(from: sources, excluding: failedSourceURLs) {
                            store.showToast("Stream failed — trying \(nextMirror.displayLabel)...")
                            selectSource(
                                nextMirror,
                                preserveTime: currentTime > 2 ? currentTime : nil,
                                useReplaceCurrentItem: player != nil
                            )
                            return
                        }
                    }

                    if isPlayingOfflineCache {
                        let isLoopback = sourceURLDesc.hasPrefix("http://127.0.0.1")
                        let prefix = isLoopback ? "Cached HLS local server error" : "Cached file playback error"
                        errorMessage = "\(prefix) (\(domain) \(code)): \(reason)"
                    } else {
                        errorMessage = "Remote stream error (\(domain) \(code)): \(reason)"
                    }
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

                // Active Anime Watch Time Tracking (only while actively playing, not paused/buffering/scrubbing)
                let pipActive = isPiPActive || pipController?.isPictureInPictureActive == true
                let activelyPlaying = avPlayer.timeControlStatus == .playing
                    && avPlayer.rate > 0
                    && !isBuffering
                    && !isScrubbing
                    && (scenePhase == .active || pipActive)
                if activelyPlaying {
                    let now = Date()
                    if let prev = lastWatchTickWallClock {
                        let delta = now.timeIntervalSince(prev)
                        if delta > 0 && delta <= 1.6 {
                            watchTimeAccumulator += delta
                            if watchTimeAccumulator >= 1.0 {
                                let wholeSeconds = Int(watchTimeAccumulator)
                                watchTimeAccumulator -= Double(wholeSeconds)
                                store.watchTime.recordAnimeActiveSecond(count: wholeSeconds)
                            }
                        }
                    }
                    lastWatchTickWallClock = now
                } else {
                    lastWatchTickWallClock = nil
                }

                // Auto-Skip OP / ED / Recap with 3-second cancellable countdown toast
                if autoSkipOPED,
                   !isScrubbing,
                   let skip = activeSkipInterval,
                   !autoSkippedIntervalIds.contains(skip.id),
                   pendingAutoSkipInterval?.id != skip.id {
                    startAutoSkipCountdown(for: skip)
                } else if let pending = pendingAutoSkipInterval,
                          activeSkipInterval?.id != pending.id {
                    cancelAutoSkipCountdown()
                }

                // Trigger rolling pre-cache ONLY after >= 30% watched of current episode
                if !didTriggerRollingPreCache && duration > 30 && (currentTime / duration) >= 0.30 {
                    didTriggerRollingPreCache = true
                    let resolver = store.makeEpisodeStreamResolver(
                        for: activeItem,
                        preferredProvider: selectedProvider,
                        isDub: activeAudioIsDub,
                        directModule: activeDirectModule
                    )
                    store.episodeCache.triggerRollingPreCacheIfEligible(
                        item: activeItem,
                        currentEpisodeNumber: currentEpisodeNumber,
                        availableEpisodeNumbers: availableEpisodeNumbers,
                        isDub: activeAudioIsDub,
                        streamResolver: resolver
                    )
                }

                if duration > 10 && (currentTime / duration) >= 0.85 {
                    markCurrentEpisodeComplete()
                    if !hasNextEpisode && !hasLoadedPostSeriesRecs && !isLoadingPostSeriesRecs {
                        preloadPostSeriesRecommendations()
                    }
                }

                if !didTriggerPostWatchCleanup && duration > 10 && (currentTime / duration) >= 0.90 {
                    triggerPostWatchCleanupCheck()
                    if let alId = activeItem.anilistId {
                        let epKey = EpisodeCacheManager.episodeKey(anilistId: alId, episodeNumber: currentEpisodeNumber, isDub: activeAudioIsDub)
                        KomaCacheEngine.shared.handlePlaybackReached90Percent(episodeKey: epKey, store: store)
                    }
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
                endSpeedBoostIfNeeded()
                lastWatchTickWallClock = nil
                cancelAutoSkipCountdown()
                if sleepTimerOption == .endOfEpisode {
                    sleepTimerOption = .off
                    sleepTimerEndDate = nil
                    player?.pause()
                    isPlaying = false
                    store.showToast("Sleep Timer paused at end of episode")
                    return
                }
                markCurrentEpisodeComplete()
                store.scheduleCloudSyncPush()
                if !didTriggerPostWatchCleanup {
                    triggerPostWatchCleanupCheck()
                }
                if hasNextEpisode && !upNextDismissed {
                    triggerUpNextCountdown()
                } else if !hasNextEpisode {
                    openPostSeriesWatchNextScreen()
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
        endSpeedBoostIfNeeded()
        lastWatchTickWallClock = nil
        cancelAutoSkipCountdown()
        metalEngine.detach()
        persistCurrentWatchPosition(force: true)
        loadedPlayerEpisodeNumber = nil
        detachItemObservers()
        pipController = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    // MARK: - Lock-Screen / Background Loopback HLS Recovery & Retry

    private func captureOfflinePlaybackStateForSuspend() {
        guard isPlayingOfflineCache else { return }
        let liveCM: CMTime = {
            if let p = player {
                let ct = p.currentTime()
                if ct.seconds.isFinite && ct.seconds > 0.2 {
                    return ct
                }
            }
            return CMTime(seconds: max(0, currentTime), preferredTimescale: 600)
        }()
        let currentlyPlaying = isPlaying || ((player?.rate ?? 0) > 0) || (player?.timeControlStatus == .playing)

        if !didCaptureLockScreenState {
            didCaptureLockScreenState = true
            savedLockScreenCMTime = liveCM
            savedLockScreenWasPlaying = currentlyPlaying
        } else {
            if liveCM.seconds.isFinite && liveCM.seconds > (savedLockScreenCMTime?.seconds ?? 0) {
                savedLockScreenCMTime = liveCM
            }
            savedLockScreenWasPlaying = savedLockScreenWasPlaying || currentlyPlaying
        }
    }

    private func recoverOfflineHLSPlaybackOnForegroundIfNeeded() async {
        guard !isRecoveringOfflineHLS else { return }
        isRecoveringOfflineHLS = true
        defer { isRecoveringOfflineHLS = false }

        // 1. Unconditionally verify loopback socket health (restarts automatically if iOS suspended/killed it)
        let verifiedPort: UInt16
        if let p = try? await LocalHLSServer.shared.ensureRunning(forceRestart: false) {
            verifiedPort = p
        } else if let p = try? await LocalHLSServer.shared.ensureRunning(forceRestart: true) {
            verifiedPort = p
        } else {
            verifiedPort = 0
        }
        let verifiedGen = LocalHLSServer.shared.restartGeneration

        guard isPlayingOfflineCache,
              let rec = activeOfflineRecord,
              rec.isHLS,
              !showPostSeriesWatchNext else {
            didCaptureLockScreenState = false
            return
        }

        let targetTime: CMTime = savedLockScreenCMTime
            ?? (currentTime > 0.2 ? CMTime(seconds: currentTime, preferredTimescale: 600) : .zero)
        let shouldResumePlay = didCaptureLockScreenState ? savedLockScreenWasPlaying : isPlaying

        didCaptureLockScreenState = false
        savedLockScreenCMTime = nil
        savedLockScreenWasPlaying = false

        let serverRestartedOrPortChanged = (verifiedPort == 0)
            || (verifiedPort != activeHLSServerPort)
            || (verifiedGen != activeHLSServerGeneration)

        let item = player?.currentItem
        let itemFailedOrMissing = (player == nil)
            || (item == nil)
            || (item?.status == .failed)
            || (item?.error != nil)
            || (errorMessage != nil)
        let itemStalled = (item?.isPlaybackBufferEmpty == true && item?.isPlaybackLikelyToKeepUp == false)
            || (player?.timeControlStatus == .waitingToPlayAtSpecifiedRate)

        if serverRestartedOrPortChanged || itemFailedOrMissing || itemStalled {
            await reloadCachedHLSItemSeamlessly(
                at: targetTime,
                autoPlay: shouldResumePlay,
                forceServerRestart: verifiedPort == 0
            )
            return
        }

        // Socket stayed alive on the same port — resume if user was playing before lock, then verify it doesn't stall on dead HTTP session.
        if shouldResumePlay, let activePlayer = player {
            configureAudioSession()
            activePlayer.play()
            activePlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
            isPlaying = true

            try? await Task.sleep(nanoseconds: 550_000_000)
            if isPlayingOfflineCache,
               activeOfflineRecord?.id == rec.id,
               (player?.currentItem?.status == .failed
                || player?.currentItem?.error != nil
                || player?.timeControlStatus == .waitingToPlayAtSpecifiedRate) {
                let latestTime = (currentTime > targetTime.seconds)
                    ? CMTime(seconds: currentTime, preferredTimescale: 600)
                    : targetTime
                await reloadCachedHLSItemSeamlessly(
                    at: latestTime,
                    autoPlay: true,
                    forceServerRestart: false
                )
            }
        }
    }

    private func reloadCachedHLSItemSeamlessly(
        at targetTime: CMTime,
        autoPlay: Bool,
        forceServerRestart: Bool
    ) async {
        guard let offline = await store.episodeCache.prepareOfflinePlayback(
            anilistId: activeItem.anilistId,
            episodeNumber: currentEpisodeNumber,
            preferredDub: activeAudioIsDub,
            allowFallbackAudio: true,
            forceServerRestart: forceServerRestart
        ) else {
            return
        }

        isPlayingOfflineCache = true
        activeOfflineRecord = offline.record
        activeHLSServerPort = LocalHLSServer.shared.currentPort
        activeHLSServerGeneration = LocalHLSServer.shared.restartGeneration
        errorMessage = nil
        isLoading = false
        isBuffering = true

        let localSource = SeanimeVideoSource(
            server: offline.record.isPinnedDownload ? "Offline Download" : "Smart Cache",
            url: offline.playbackURL.absoluteString,
            quality: offline.record.formattedSize,
            type: offline.record.isHLS ? "m3u8" : "mp4",
            headers: nil,
            subtitles: offline.subtitleTracks
        )
        sources = [localSource]
        selectedSource = localSource

        detachItemObservers()
        metalEngine.detach()

        configureAudioSession()
        let asset = AVURLAsset(url: offline.playbackURL)
        let newItem = AVPlayerItem(asset: asset)
        newItem.preferredForwardBufferDuration = 120
        metalEngine.attach(to: newItem)

        pendingExactRecoveryCMTime = targetTime
        pendingRecoveryShouldPlay = autoPlay
        pendingResumeSeconds = nil
        suppressResumeToastOnce = true
        loadedPlayerEpisodeNumber = currentEpisodeNumber

        if let existingPlayer = player {
            existingPlayer.automaticallyWaitsToMinimizeStalling = true
            existingPlayer.replaceCurrentItem(with: newItem)
            attachObservers(to: existingPlayer, item: newItem)
            if autoPlay {
                existingPlayer.play()
                existingPlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
                isPlaying = true
            }
        } else {
            let newPlayer = AVPlayer(playerItem: newItem)
            newPlayer.automaticallyWaitsToMinimizeStalling = true
            attachObservers(to: newPlayer, item: newItem)
            player = newPlayer
            if autoPlay {
                newPlayer.play()
                newPlayer.rate = isSpeedBoosted ? 2.0 : playbackRate
                isPlaying = true
            }
        }
    }

    private func retryPlaybackFromErrorOverlay() async {
        let savedSeconds: Double = {
            if currentTime.isFinite && currentTime > 0.5 {
                return currentTime
            }
            if let lockSec = savedLockScreenCMTime?.seconds, lockSec.isFinite && lockSec > 0.5 {
                return lockSec
            }
            return store.watchHistory
                .record(for: activeItem.anilistId)?
                .resumablePosition(for: currentEpisodeNumber) ?? 0
        }()

        // Force-restart loopback POSIX server first
        _ = try? await LocalHLSServer.shared.ensureRunning(forceRestart: true)

        if isPlayingOfflineCache, activeOfflineRecord?.isHLS == true {
            didAttemptAutoHLSServerRetry = false
            await reloadCachedHLSItemSeamlessly(
                at: CMTime(seconds: max(0, savedSeconds), preferredTimescale: 600),
                autoPlay: true,
                forceServerRestart: false
            )
        } else {
            await loadSources(
                skipOfflineCache: false,
                forceHLSServerRestart: true,
                overrideResumeSeconds: savedSeconds > 0.5 ? savedSeconds : nil
            )
        }
    }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            endSpeedBoostIfNeeded()
            player.pause()
            isPlaying = false
            lastWatchTickWallClock = nil
            persistCurrentWatchPosition(force: true)
            store.watchTime.flushNow()
            store.scheduleCloudSyncPush()
            broadcastWatchPartyStateNow()
        } else {
            player.play()
            player.rate = isSpeedBoosted ? 2.0 : playbackRate
            isPlaying = true
            broadcastWatchPartyStateNow()
        }
        resetHUDTimer()
    }

    private func startAutoSkipCountdown(for interval: AniSkipInterval) {
        autoSkipCountdownTask?.cancel()
        pendingAutoSkipInterval = interval
        autoSkipCountdownSeconds = 3
        autoSkipCountdownTask = Task {
            for remaining in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    autoSkipCountdownSeconds = remaining
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if let current = pendingAutoSkipInterval, current.id == interval.id {
                    autoSkippedIntervalIds.insert(interval.id)
                    pendingAutoSkipInterval = nil
                    seekTo(seconds: interval.endTime)
                    showSkipIndicator(interval.skippedToast)
                }
            }
        }
    }

    private func cancelAutoSkipCountdown() {
        autoSkipCountdownTask?.cancel()
        autoSkipCountdownTask = nil
        if let pending = pendingAutoSkipInterval {
            autoSkippedIntervalIds.insert(pending.id)
            pendingAutoSkipInterval = nil
        }
    }

    private func minimizeToMiniPlayer() {
        persistCurrentWatchPosition(force: true)
        let ctx = AnimePlayerLaunchContext(
            item: activeItem,
            episodes: episodes,
            initialEpisodeNumber: currentEpisodeNumber,
            initialProvider: selectedProvider,
            initialDub: activeAudioIsDub,
            providers: context.providers,
            directModule: activeDirectModule,
            directMediaId: activeDirectMediaId,
            directEpisodes: directEpisodes,
            initialStartSeconds: currentTime,
            handoffStreamURL: selectedSource?.url
        )
        GlobalOverlayCoordinator.shared.minimizeAnime(
            item: activeItem,
            episodeNumber: currentEpisodeNumber,
            subtitle: formatTime(currentTime),
            context: ctx
        )
        cleanupPlayer()
        dismiss()
    }

    private func configureSleepTimer(_ option: KomaSleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerOption = option

        guard option != .off else {
            sleepTimerEndDate = nil
            player?.volume = 1.0
            return
        }

        if option == .endOfEpisode {
            sleepTimerEndDate = nil
            store.showToast("Sleep Timer: pause at end of episode")
            return
        }

        let totalSeconds = Double(option.rawValue * 60)
        sleepTimerEndDate = Date().addingTimeInterval(totalSeconds)
        preFadeBrightness = UIScreen.main.brightness
        store.showToast("Sleep Timer set for \(option.label)")

        sleepTimerTask = Task {
            let fadeDuration = min(30.0, totalSeconds)
            let waitBeforeFade = max(0, totalSeconds - fadeDuration)
            if waitBeforeFade > 0 {
                try? await Task.sleep(nanoseconds: UInt64(waitBeforeFade * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }

            let steps = 30
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                let ratio = 1.0 - (Double(step) / Double(steps))
                await MainActor.run {
                    player?.volume = Float(max(0.0, ratio))
                    UIScreen.main.brightness = max(0.05, preFadeBrightness * CGFloat(ratio))
                }
                try? await Task.sleep(nanoseconds: UInt64((fadeDuration / Double(steps)) * 1_000_000_000))
            }

            guard !Task.isCancelled else { return }
            await MainActor.run {
                player?.pause()
                player?.volume = 1.0
                isPlaying = false
                sleepTimerOption = .off
                sleepTimerEndDate = nil
                store.showToast("Sleep Timer paused playback")
            }
        }
    }

    private func copyActiveStreamURL() {
        guard let src = selectedSource else { return }
        if activeDirectModule != nil, let directURL = URL(string: src.url) {
            ExternalPlayerLauncher.copyStreamURL(directURL)
            store.showToast("Stream URL copied")
        } else if let proxied = store.seanime.proxiedStreamURL(config: store.seanimeConfig, source: src) {
            ExternalPlayerLauncher.copyStreamURL(proxied.url)
            store.showToast("Stream URL copied")
        }
    }

    private func wireWatchPartyCallbacks() {
        syncService.onWatchPartyStateReceived = { payload, halfTripSeconds in
            guard !isApplyingRemoteSync else { return }
            isApplyingRemoteSync = true
            defer { isApplyingRemoteSync = false }

            let adjustedTarget = payload.timestampSeconds + (payload.isPlaying ? halfTripSeconds : 0)
            if abs(currentTime - adjustedTarget) > 0.6 {
                let cm = CMTime(seconds: max(0, adjustedTarget), preferredTimescale: 600)
                player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                currentTime = max(0, adjustedTarget)
            }
            playbackRate = payload.playbackRate
            if payload.isPlaying {
                if !isPlaying {
                    player?.play()
                    isPlaying = true
                }
                player?.rate = payload.playbackRate
            } else if isPlaying {
                player?.pause()
                isPlaying = false
            }
        }

        syncService.onWatchPartyReactionReceived = { emoji, sender in
            spawnFloatingReaction(emoji: emoji, sender: sender)
        }
    }

    private func broadcastWatchPartyStateNow() {
        guard !isApplyingRemoteSync, syncService.watchPartyRole != .none else { return }
        let payload = WatchPartyStatePayload(
            anilistId: activeItem.anilistId,
            title: activeItem.title,
            episodeNumber: currentEpisodeNumber,
            isDub: activeAudioIsDub,
            isPlaying: isPlaying,
            timestampSeconds: currentTime,
            playbackRate: playbackRate,
            sentAtUnixMs: Date().timeIntervalSince1970 * 1000.0,
            streamURL: selectedSource?.url,
            providerId: selectedProvider
        )
        syncService.broadcastWatchPartyState(payload)
    }

    private func spawnFloatingReaction(emoji: String, sender: String) {
        let reaction = FloatingWatchPartyReaction(
            emoji: emoji,
            sender: sender,
            xFraction: CGFloat.random(in: 0.18...0.82)
        )
        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
            floatingReactions.append(reaction)
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.45)) {
                    floatingReactions.removeAll { $0.id == reaction.id }
                }
            }
        }
    }

    private func performCumulativeSeek(_ delta: Int) {
        let target = max(0, min(max(duration, currentTime + Double(delta)), currentTime + Double(delta)))
        seekTo(seconds: target)
        skipOverlayTask?.cancel()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
            cumulativeSkipSeconds += delta
        }
        skipOverlayTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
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
        broadcastWatchPartyStateNow()
    }

    private func persistCurrentWatchPosition(force: Bool) {
        guard !PrivacyVaultManager.shared.incognitoMode else { return }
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
            item: activeItem,
            episodeNumber: activeEp,
            episodeTitle: epTitle,
            positionSeconds: currentTime,
            durationSeconds: duration,
            isDub: isDub,
            provider: selectedProvider
        )
        store.sourceMappings.updateAnimePlaybackProgress(
            for: activeItem,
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
        if let alId = activeItem.anilistId {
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

        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            if let headers = selectedSource?.headers {
                for (k, v) in headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
            }
            data = (try? await URLSession.shared.data(for: req))?.0
        }

        guard let data,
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
                item: activeItem,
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
            item: activeItem,
            episodeNumber: epNum,
            episodeTitle: currentEpisodeTitle,
            durationSeconds: duration,
            isDub: isDub,
            provider: selectedProvider
        )
        Task {
            await store.completeAnimeEpisode(item: activeItem, episodeNumber: epNum)
        }
    }

    private func triggerPostWatchCleanupCheck() {
        didTriggerPostWatchCleanup = true
        if let prompt = store.episodeCache.handleEpisodeWatchedThreshold(
            anilistId: activeItem.anilistId,
            episodeNumber: currentEpisodeNumber,
            isDub: activeAudioIsDub
        ) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                cleanupPrompt = prompt
            }
        }
    }

    private func postWatchCleanupBanner(_ prompt: PendingCacheCleanupPrompt) -> some View {
        VStack {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accentColor)

                Text("Finished Ep \(prompt.record.episodeNumber) — Delete \(prompt.record.formattedSize)?")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Button("Delete") {
                    let recId = prompt.record.id
                    let epNum = prompt.record.episodeNumber
                    withAnimation(.easeOut(duration: 0.2)) {
                        cleanupPrompt = nil
                    }
                    if isPlayingOfflineCache && loadedPlayerEpisodeNumber == epNum && isPlaying {
                        cleanupPlayer()
                    }
                    store.episodeCache.deleteCachedEpisode(id: recId)
                    store.showToast("Deleted cached Ep \(epNum)")
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.red.opacity(0.85), in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

                Button("Keep") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        cleanupPrompt = nil
                    }
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.18), in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.4), radius: 10)
            .padding(.top, showHUD ? 68 : 20)

            Spacer()
        }
    }

    // MARK: - Post-Series Multi-Show "Watch Next" Screen

    private func preloadPostSeriesRecommendations() {
        guard !isLoadingPostSeriesRecs else { return }
        isLoadingPostSeriesRecs = true
        let finishedItem = activeItem
        Task {
            let result = await store.fetchPostSeriesWatchNextRecommendations(for: finishedItem)
            if finishedItem.id == activeItem.id {
                postSeriesSequel = result.sequel
                postSeriesRecommendations = result.recommendations
                hasLoadedPostSeriesRecs = true
            }
            isLoadingPostSeriesRecs = false
        }
    }

    private func openPostSeriesWatchNextScreen() {
        endSpeedBoostIfNeeded()
        player?.pause()
        isPlaying = false
        lastWatchTickWallClock = nil
        hudHideTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
            showPostSeriesWatchNext = true
        }
        if !hasLoadedPostSeriesRecs && !isLoadingPostSeriesRecs {
            preloadPostSeriesRecommendations()
        }
    }

    private func startWatchingNewShow(_ target: MediaItem) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        cleanupPlayer()
        store.episodeCache.cancelAutoPreCache()
        store.episodeCache.flushDeferredAutoDeletes()

        showPostSeriesWatchNext = false
        hasLoadedPostSeriesRecs = false
        postSeriesSequel = nil
        postSeriesRecommendations = []
        syncedEpisodes = []
        episodes = []
        directEpisodes = []
        activeDirectMediaId = nil

        if let pinned = store.sourceMappings.animeMapping(for: target) {
            isDub = pinned.preferDub
            activeAudioIsDub = pinned.preferDub
            selectedProvider = pinned.providerId
        } else if let saved = store.watchHistory.record(for: target.anilistId) {
            isDub = saved.prefersDub
            activeAudioIsDub = saved.prefersDub
            if let prov = saved.preferredProvider, !prov.isEmpty {
                selectedProvider = prov
            }
        }

        activeItem = target
        currentEpisodeNumber = 1
    }

    private var postSeriesWatchNextOverlay: some View {
        GeometryReader { geo in
            let isPad = KomaLayout.isPad
            let isCompactHeader = (horizontalSizeClass == .compact) || (geo.size.width < 580)
            let minColWidth: CGFloat = isPad ? 176 : (geo.size.width > geo.size.height ? 156 : 150)
            let columns = [GridItem(.adaptive(minimum: minColWidth, maximum: 235), spacing: 14)]

            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.68))
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        // Responsive Header Bar (Stacks cleanly into 2 rows in Portrait / Compact width)
                        if isCompactHeader {
                            VStack(alignment: .leading, spacing: 12) {
                                watchNextTitleBlock(isPad: isPad)
                                watchNextActionButtons(expandFullWidth: true)
                            }
                        } else {
                            HStack(alignment: .center, spacing: 16) {
                                watchNextTitleBlock(isPad: isPad)
                                watchNextActionButtons(expandFullWidth: false)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        // Featured Sequel / Next Season Banner
                        if let sequel = postSeriesSequel {
                            featuredSequelCard(sequel)
                        }

                        // Multi-Show Recommendations Grid (8-12+ Unseen Anime)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Watch Next")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text("Excludes already-watched titles")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.6))
                            }

                            if isLoadingPostSeriesRecs && postSeriesRecommendations.isEmpty {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .tint(.white)
                                    Text("Curating your next anime lineup...")
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.78))
                                }
                                .padding(.vertical, 28)
                                .frame(maxWidth: .infinity)
                            } else if postSeriesRecommendations.isEmpty {
                                Text("No additional recommendations available right now.")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .padding(.vertical, 20)
                            } else {
                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(postSeriesRecommendations) { rec in
                                        watchNextRecommendationCard(rec)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, isPad ? 32 : 18)
                    .padding(.top, isPad ? 28 : 18)
                    .padding(.bottom, 40)
                }
            }
        }
    }

    private func watchNextTitleBlock(isPad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accentColor)
                Text("FINISHED WATCHING")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(0.7)
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
            }
            Text("More Like \(activeItem.title)")
                .font(.system(size: isPad ? 28 : 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func watchNextActionButtons(expandFullWidth: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.22)) {
                    showPostSeriesWatchNext = false
                }
                seekTo(seconds: 0)
                player?.play()
                player?.rate = playbackRate
                isPlaying = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption.weight(.bold))
                    Text("Replay")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: expandFullWidth ? .infinity : nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                persistCurrentWatchPosition(force: true)
                cleanupPlayer()
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                    Text("Back to Details")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: expandFullWidth ? .infinity : nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
    }

    private func featuredSequelCard(_ sequel: MediaItem) -> some View {
        let isBookmarked = store.isSaved(sequel)
        let hasDub = store.hasEnglishDub(sequel)
        return HStack(spacing: 16) {
            PosterImage(urlString: sequel.coverURL, cornerRadius: 12)
                .frame(width: 92, height: 130)
                .clipped()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("UP NEXT · SEQUEL")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accentColor, in: Capsule())
                        .foregroundStyle(.white)

                    if hasDub {
                        Text("DUB")
                            .font(.system(size: 9.5, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.2), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }

                Text(sequel.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if let avg = sequel.averageScore, avg > 0 {
                        Label("\(avg)%", systemImage: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                    if let eps = sequel.totalCount, eps > 0 {
                        Text("\(eps) eps")
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    if let yr = sequel.year {
                        Text("\(yr)")
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .font(.caption.weight(.semibold).monospacedDigit())

                HStack(spacing: 10) {
                    Button {
                        startWatchingNewShow(sequel)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.caption2.weight(.bold))
                            Text("Start Watching E1")
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(store.selectedTheme.accentGradient, in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.toggleSaved(sequel)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                                .font(.caption2.weight(.bold))
                            Text(isBookmarked ? "Saved" : "Watch Later")
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(isBookmarked ? accentColor : .white)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accentColor.opacity(0.55), lineWidth: 1)
        )
    }

    private func watchNextRecommendationCard(_ rec: MediaItem) -> some View {
        let isBookmarked = store.isSaved(rec)
        let hasDub = store.hasEnglishDub(rec)

        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .top) {
                PosterImage(urlString: rec.coverURL, cornerRadius: 12)
                    .frame(height: 205)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack {
                    Text(hasDub ? "SUB · DUB" : "SUB")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .foregroundStyle(.white)

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.toggleSaved(rec)
                    } label: {
                        Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.72), in: Circle())
                            .foregroundStyle(isBookmarked ? accentColor : .white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
            }

            Text(rec.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .topLeading)

            HStack(spacing: 6) {
                if let avg = rec.averageScore, avg > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.yellow)
                        Text("\(avg)%")
                    }
                }
                if let eps = rec.totalCount, eps > 0 {
                    Text("· \(eps) eps")
                } else {
                    Text("· Anime")
                }
            }
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.72))
            .lineLimit(1)

            Button {
                startWatchingNewShow(rec)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("Start Watching E1")
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
        )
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
    let onPiPStateChanged: (Bool) -> Void
    let onRestoreUI: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPiPStateChanged: onPiPStateChanged, onRestoreUI: onRestoreUI)
    }

    func makeUIView(context: Context) -> PlayerSurfaceUIView {
        let view = PlayerSurfaceUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity

        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: view.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            pip?.delegate = context.coordinator
            context.coordinator.pipController = pip
            DispatchQueue.main.async {
                onPiPReady(pip)
            }
        }
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceUIView, context: Context) {
        context.coordinator.onPiPStateChanged = onPiPStateChanged
        context.coordinator.onRestoreUI = onRestoreUI
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
    }

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        var pipController: AVPictureInPictureController?
        var onPiPStateChanged: (Bool) -> Void
        var onRestoreUI: () -> Void

        init(onPiPStateChanged: @escaping (Bool) -> Void, onRestoreUI: @escaping () -> Void) {
            self.onPiPStateChanged = onPiPStateChanged
            self.onRestoreUI = onRestoreUI
        }

        func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            DispatchQueue.main.async {
                self.onPiPStateChanged(true)
            }
        }

        func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            DispatchQueue.main.async {
                self.onPiPStateChanged(false)
            }
        }

        func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            DispatchQueue.main.async {
                self.onPiPStateChanged(false)
                self.onRestoreUI()
                completionHandler(true)
            }
        }
    }
}

// MARK: - UIKit Pro Gesture Surface (Guaranteed Long-Press 2x Release on Ended/Cancelled/Failed)

private struct PlayerProGestureSurface: UIViewRepresentable {
    let onSingleTap: () -> Void
    let onDoubleTapSeek: (Int) -> Void
    let onSpeedBoostChanged: (Bool) -> Void
    let onPanBegan: (_ startX: CGFloat, _ width: CGFloat, _ isHorizontal: Bool) -> Void
    let onPanChanged: (_ translationX: CGFloat, _ translationY: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Void
    let onPanEnded: () -> Void
    let onPinchEnded: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)

        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.allowableMovement = 28
        longPress.cancelsTouchesInView = false

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = context.coordinator

        context.coordinator.longPressRecognizer = longPress
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(pinch)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerProGestureSurface
        weak var longPressRecognizer: UILongPressGestureRecognizer?
        private var panStartX: CGFloat = 0
        private var panLockedAxis = false

        init(parent: PlayerProGestureSurface) {
            self.parent = parent
        }

        @objc func handleSingleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended else { return }
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let v = gr.view else { return }
            let x = gr.location(in: v).x
            let w = max(v.bounds.width, 1)
            if x < w * 0.36 {
                parent.onDoubleTapSeek(-10)
            } else if x > w * 0.64 {
                parent.onDoubleTapSeek(10)
            } else {
                parent.onSingleTap()
            }
        }

        @objc func handleLongPress(_ gr: UILongPressGestureRecognizer) {
            switch gr.state {
            case .began:
                parent.onSpeedBoostChanged(true)
            case .ended, .cancelled, .failed:
                parent.onSpeedBoostChanged(false)
            default:
                break
            }
        }

        @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            guard let v = gr.view else { return }
            let w = max(v.bounds.width, 1)
            let h = max(v.bounds.height, 1)
            let t = gr.translation(in: v)

            switch gr.state {
            case .began:
                panStartX = gr.location(in: v).x
                panLockedAxis = false
            case .changed:
                if let lp = longPressRecognizer, (lp.state == .began || lp.state == .changed) {
                    return
                }
                if !panLockedAxis {
                    if hypot(t.x, t.y) < 12 { return }
                    panLockedAxis = true
                    let isHorizontal = abs(t.x) > abs(t.y)
                    parent.onPanBegan(panStartX, w, isHorizontal)
                }
                parent.onPanChanged(t.x, t.y, w, h)
            case .ended, .cancelled, .failed:
                if panLockedAxis {
                    parent.onPanEnded()
                }
                panLockedAxis = false
            default:
                break
            }
        }

        @objc func handlePinch(_ gr: UIPinchGestureRecognizer) {
            if gr.state == .ended {
                parent.onPinchEnded(gr.scale)
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UIPanGestureRecognizer,
               let lp = longPressRecognizer,
               (lp.state == .began || lp.state == .changed) {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if (gestureRecognizer is UILongPressGestureRecognizer && otherGestureRecognizer is UITapGestureRecognizer)
                || (gestureRecognizer is UITapGestureRecognizer && otherGestureRecognizer is UILongPressGestureRecognizer) {
                return false
            }
            return true
        }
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
    @Binding var subtitleSyncOffset: Double
    @Binding var upscalerMode: KomaUpscalerMode
    @Binding var splitScreenCompare: Bool
    @Binding var ambientGlowEnabled: Bool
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
                Section("Metal Video Engine") {
                    Picker("Anime4K Upscaler", selection: $upscalerMode) {
                        ForEach(KomaUpscalerMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    if upscalerMode != .off {
                        Toggle("Split-Screen Compare", isOn: $splitScreenCompare)
                    }

                    Toggle("Ambient Cinema Glow", isOn: $ambientGlowEnabled)
                }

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
                        Text(String(format: "Subtitle Timing Offset: %+.1fs", subtitleSyncOffset))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Slider(value: $subtitleSyncOffset, in: -5.0...5.0, step: 0.1)
                            .tint(accentColor)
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
