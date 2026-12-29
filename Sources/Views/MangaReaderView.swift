import SwiftUI
import UIKit

struct ReaderLaunchContext: Identifiable {
    let id = UUID()
    let item: MediaItem
    let chapters: [SuwayomiChapter] // Sorted ascending by chapterNumber
    let initialIndex: Int
    var initialPageIndex: Int = 0
    var directModule: DirectSourceModule? = nil
    var directChapters: [DirectChapter] = []
    var directMangaId: String? = nil
    var pcBridgeSourceId: String? = nil
    var pcBridgeChapterURLs: [String] = []
}

enum MangaReaderMode: String, CaseIterable, Identifiable {
    case webtoon = "Webtoon Scroll"
    case pagedRTL = "Manga (R→L)"
    case pagedLTR = "Paged (L→R)"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .webtoon: return "arrow.up.arrow.down.square"
        case .pagedRTL: return "book.pages"
        case .pagedLTR: return "rectangle.split.2x1"
        }
    }
}

struct MangaReaderView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let context: ReaderLaunchContext

    @State private var currentChapterIndex: Int
    @State private var readerMode: MangaReaderMode
    @State private var showHUD = true

    @State private var pageCount = 0
    @State private var currentPage = 0
    @State private var remotePages: [DirectPage] = []
    @State private var pageImages: [Int: UIImage] = [:]
    @State private var loadingPages: Set<Int> = []
    @State private var failedPages: Set<Int> = []

    @State private var isReadingOffline = false
    @State private var isLoadingChapter = true
    @State private var errorMessage: String?
    @State private var syncedChapterIds: Set<Int> = []
    @State private var prefetchedChapterPages: [Int: [DirectPage]] = [:]
    @State private var prefetchingChapterIds: Set<Int> = []
    @State private var didApplyInitialPage = false
    @State private var dualPageSpreadEnabled = true
    @State private var isLandscapePad = false
    @State private var lastReaderInteractionAt: Date = Date()

    @AppStorage("koma_webtoon_seamless") private var seamlessWebtoonEnabled: Bool = true
    @AppStorage("koma_reader_autoscroll_speed") private var autoScrollSpeed: Double = 1.0
    @AppStorage("koma_airpods_reader_mode") private var airPodsModeRaw: String = AirPodsControlMode.off.rawValue
    @State private var isAutoScrolling = false
    @State private var autoScrollPausedByDrag = false
    @State private var airPodsController = AirPodsReaderController()
    @State private var showReaderSettingsSheet = false
    @State private var autoAdvanceTriggeredForChapterId: Int? = nil

    // Vision Smart Panel Guided View & Offline Tap-to-Translate & Nearby Device Handoff
    @State private var guidedViewEnabled = false
    @State private var detectedPanelsByPage: [Int: [CGRect]] = [:]
    @State private var activePanelIndex: Int? = nil
    @State private var translateModeEnabled = false
    @State private var isRunningOCR = false
    @State private var activeBubbleOCR: BubbleOCRResult? = nil
    @State private var showHandoffSheet = false

    // v2.0.0 Reader Powerhouse (Metal Shaders, ARKit Gaze Scroll, Cover Shift, Tap Zones, Scrapbook, AI Lore)
    @AppStorage("koma_manga_shader_mode") private var mangaShaderRaw: String = KomaMangaShaderMode.off.rawValue
    @AppStorage("koma_manga_auto_trim") private var autoTrimBorders: Bool = false
    @AppStorage("koma_manga_tap_zone") private var tapZoneRaw: String = MangaTapZonePreset.standard.rawValue
    @AppStorage("koma_manga_gaze_scroll") private var gazeScrollEnabled: Bool = false
    @State private var coverOffsetShiftEnabled: Bool = false
    @State private var processedPageImages: [Int: UIImage] = [:]
    @State private var gazeController = GazeScrollController()
    @State private var showLoreSheet = false

    private var activeMangaShaderMode: KomaMangaShaderMode {
        KomaMangaShaderMode(rawValue: mangaShaderRaw) ?? .off
    }

    private func displayedImage(for pageIndex: Int) -> UIImage? {
        if activeMangaShaderMode == .off && !autoTrimBorders {
            return pageImages[pageIndex]
        }
        return processedPageImages[pageIndex] ?? pageImages[pageIndex]
    }

    private var selectedAirPodsMode: AirPodsControlMode {
        AirPodsControlMode(rawValue: airPodsModeRaw) ?? .off
    }

    init(context: ReaderLaunchContext) {
        self.context = context
        let clamped = min(max(0, context.initialIndex), max(0, context.chapters.count - 1))
        _currentChapterIndex = State(initialValue: clamped)

        let subType = context.item.mangaSubType
        let defaultMode: MangaReaderMode = (subType == .manhwa || subType == .manhua) ? .webtoon : .pagedRTL
        _readerMode = State(initialValue: defaultMode)
    }

    private var activeChapter: SuwayomiChapter? {
        guard context.chapters.indices.contains(currentChapterIndex) else { return nil }
        return context.chapters[currentChapterIndex]
    }

    private var activeDirectChapter: DirectChapter? {
        guard context.directModule != nil else { return nil }
        if context.directChapters.indices.contains(currentChapterIndex) {
            return context.directChapters[currentChapterIndex]
        }
        if let ch = activeChapter {
            return context.directChapters.first(where: { $0.stableNegativeIntId == ch.id })
        }
        return nil
    }

    private var hasPreviousChapter: Bool {
        currentChapterIndex > 0
    }

    private var hasNextChapter: Bool {
        currentChapterIndex + 1 < context.chapters.count
    }

    var body: some View {
        GeometryReader { geo in
            let landscapePad = KomaLayout.isPad && geo.size.width > geo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                if isLoadingChapter {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.2)
                        Text("Loading Chapter \(activeChapter?.formattedChapterNumber ?? "")...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.8))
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
                                Task { await loadActiveChapter() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(store.selectedTheme.accentColor)

                            Button("Close") {
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }
                } else if pageCount == 0 {
                    VStack(spacing: 12) {
                        Text("No pages found for this chapter.")
                            .foregroundStyle(.white.opacity(0.8))
                        Button("Close") { dismiss() }
                            .buttonStyle(.bordered)
                            .tint(.white)
                    }
                } else {
                    readerCanvas(isLandscapePad: landscapePad)
                }

                if showHUD {
                    hudOverlay
                        .transition(.opacity)
                }

                // Vision Guided View Indicator Badge
                if guidedViewEnabled && !isLoadingChapter && errorMessage == nil && pageCount > 0 {
                    VStack {
                        HStack {
                            Spacer()
                            let panels = detectedPanelsByPage[currentPage] ?? []
                            let badgeLabel: String = {
                                if let pIdx = activePanelIndex, !panels.isEmpty {
                                    return "Guided Panel \(pIdx + 1)/\(panels.count)"
                                }
                                return "Guided View · Full Page"
                            }()
                            HStack(spacing: 6) {
                                Image(systemName: "viewfinder")
                                Text(badgeLabel)
                            }
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(store.selectedTheme.accentColor.opacity(0.7), lineWidth: 0.8))
                            .padding(.top, showHUD ? 66 : 16)
                            Spacer()
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // Translate Mode Indicator Pill
                if translateModeEnabled && activeBubbleOCR == nil && !isLoadingChapter && errorMessage == nil {
                    VStack {
                        HStack(spacing: 8) {
                            if isRunningOCR {
                                ProgressView().tint(.white).scaleEffect(0.75)
                                Text("Scanning speech bubble...")
                            } else {
                                Image(systemName: "character.bubble.fill")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                Text("Tap any speech bubble to translate")
                            }
                            Button("Done") {
                                translateModeEnabled = false
                            }
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.18), in: Capsule())
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(store.selectedTheme.accentColor.opacity(0.75), lineWidth: 0.9))
                        .padding(.top, showHUD ? 66 : 16)
                        Spacer()
                    }
                }

                // Floating Liquid Glass Offline Tap-to-Translate Overlay anchored near tapped bubble
                if let ocr = activeBubbleOCR {
                    let anchorX = min(max(geo.size.width * ocr.normalizedAnchor.x, 168), max(168, geo.size.width - 168))
                    let anchorY = min(max(geo.size.height * ocr.normalizedAnchor.y, 130), max(130, geo.size.height - 150))
                    ZStack {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .onTapGesture {
                                activeBubbleOCR = nil
                            }

                        MangaBubbleTranslationOverlay(
                            ocrResult: ocr,
                            accentColor: store.selectedTheme.accentColor,
                            onCopy: { text in
                                UIPasteboard.general.string = text
                                store.showToast("Copied to clipboard")
                            },
                            onDismiss: {
                                activeBubbleOCR = nil
                            }
                        )
                        .position(x: anchorX, y: anchorY)
                    }
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .zIndex(15)
                }

                if readerMode == .webtoon && autoScrollPausedByDrag && !isAutoScrolling {
                    VStack {
                        Spacer()
                        Button {
                            autoScrollPausedByDrag = false
                            isAutoScrolling = true
                        } label: {
                            Label("Resume Auto-Scroll", systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(store.selectedTheme.accentColor.opacity(0.75), lineWidth: 1))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.35), radius: 10)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, showHUD ? 148 : 34)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear {
                isLandscapePad = landscapePad
            }
            .onChange(of: geo.size) { _, newSize in
                isLandscapePad = KomaLayout.isPad && newSize.width > newSize.height
            }
        }
        .statusBarHidden(!showHUD)
        .komaUndoBanner()
        .focusable()
        .onKeyPress(.rightArrow) {
            noteReaderInteraction()
            turnPage(isLeftEdge: false)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            noteReaderInteraction()
            turnPage(isLeftEdge: true)
            return .handled
        }
        .onKeyPress(.space) {
            noteReaderInteraction()
            turnPage(isLeftEdge: readerMode == .pagedRTL)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            noteReaderInteraction()
            configureAirPodsController()
            configureGazeScrollIfNeeded()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            isAutoScrolling = false
            airPodsController.deactivate()
            gazeController.stop()
            saveCurrentReadingProgress()
            store.watchTime.flushNow()
            store.scheduleCloudSyncPush()
        }
        .onChange(of: gazeScrollEnabled) { _, _ in
            configureGazeScrollIfNeeded()
        }
        .onChange(of: mangaShaderRaw) { _, _ in
            processedPageImages.removeAll()
            reprocessVisiblePages()
        }
        .onChange(of: autoTrimBorders) { _, _ in
            processedPageImages.removeAll()
            reprocessVisiblePages()
        }
        .sheet(isPresented: $showLoreSheet) {
            SpoilerSafeLoreCompanionSheet(
                title: context.item.title,
                isManga: true,
                currentUnitNumber: Int(floor(activeChapter?.chapterNumber ?? Double(currentChapterIndex + 1))),
                accentColor: store.selectedTheme.accentColor
            )
        }
        .onChange(of: airPodsModeRaw) { _, _ in
            configureAirPodsController()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                noteReaderInteraction()
            } else if newPhase == .background || newPhase == .inactive {
                UIApplication.shared.isIdleTimerDisabled = false
                isAutoScrolling = false
                saveCurrentReadingProgress()
                store.watchTime.flushNow()
                store.scheduleCloudSyncPush()
            }
        }
        .sheet(isPresented: $showReaderSettingsSheet) {
            ReaderSettingsSheet(
                seamlessWebtoonEnabled: $seamlessWebtoonEnabled,
                autoScrollSpeed: $autoScrollSpeed,
                airPodsModeRaw: $airPodsModeRaw,
                isHeadMotionAvailable: airPodsController.isHeadMotionAvailable,
                accentColor: store.selectedTheme.accentColor
            )
        }
        .sheet(isPresented: $showHandoffSheet) {
            SendToNearbyDeviceSheet(
                payload: DeviceHandoffPayload(
                    id: UUID(),
                    kind: .manga,
                    senderName: LocalSyncService.shared.localDisplayName,
                    anilistId: context.item.anilistId,
                    title: context.item.title,
                    coverURL: context.item.coverURL,
                    episodeNumber: nil,
                    chapterNumber: activeChapter?.chapterNumber,
                    timestampSeconds: nil,
                    pageIndex: currentPage,
                    isDub: false,
                    sourceURL: nil,
                    providerId: context.directModule?.id
                ),
                accentColor: store.selectedTheme.accentColor,
                onSent: { msg in store.showToast(msg) }
            )
        }
        .onChange(of: guidedViewEnabled) { _, enabled in
            activePanelIndex = nil
            if enabled {
                Task { await ensurePanelsDetected(for: currentPage) }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                if scenePhase == .active,
                   !isLoadingChapter,
                   errorMessage == nil,
                   pageCount > 0,
                   Date().timeIntervalSince(lastReaderInteractionAt) <= 120 {
                    store.watchTime.recordMangaActiveSecond(count: 1)
                }
            }
        }
        .task(id: currentChapterIndex) {
            noteReaderInteraction()
            await loadActiveChapter()
        }
        .onChange(of: currentPage) { _, newPage in
            noteReaderInteraction()
            activePanelIndex = nil
            guard !isLoadingChapter, pageCount > 0 else { return }
            prefetchAround(index: newPage)
            saveCurrentReadingProgress()
            if guidedViewEnabled {
                Task { await ensurePanelsDetected(for: newPage) }
            }
            if newPage >= max(0, pageCount - 3) {
                prefetchNextChapterMetadataIfNeeded()
            }
            if newPage >= pageCount - 1 {
                markCurrentChapterComplete()
            }
        }
    }

    // MARK: - Reader Canvas
    private func isWideSpreadPage(_ index: Int) -> Bool {
        guard let img = pageImages[index], img.size.height > 0 else { return false }
        return img.size.width > img.size.height * 1.15
    }

    private func noteReaderInteraction() {
        lastReaderInteractionAt = Date()
    }

    private func buildPageSpreads() -> [[Int]] {
        var spreads: [[Int]] = []
        var i = 0
        if coverOffsetShiftEnabled && pageCount > 1 && !isWideSpreadPage(0) {
            spreads.append([0])
            i = 1
        }
        while i < pageCount {
            if isWideSpreadPage(i) || i + 1 >= pageCount || isWideSpreadPage(i + 1) {
                spreads.append([i])
                i += 1
            } else {
                spreads.append([i, i + 1])
                i += 2
            }
        }
        return spreads
    }

    @ViewBuilder
    private func readerCanvas(isLandscapePad: Bool) -> some View {
        if readerMode == .webtoon {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    WebtoonAutoScrollBridge(
                        isScrolling: isAutoScrolling,
                        speedMultiplier: autoScrollSpeed,
                        onUserDrag: {
                            if isAutoScrolling {
                                isAutoScrolling = false
                                autoScrollPausedByDrag = true
                            }
                            noteReaderInteraction()
                        },
                        onReachedBottom: {
                            if seamlessWebtoonEnabled,
                               hasNextChapter,
                               let ch = activeChapter,
                               autoAdvanceTriggeredForChapterId != ch.id {
                                autoAdvanceTriggeredForChapterId = ch.id
                                markCurrentChapterComplete()
                                currentChapterIndex += 1
                            }
                        }
                    )
                    .frame(height: 0)

                    ForEach(0..<pageCount, id: \.self) { index in
                        webtoonPageView(index: index)
                            .onAppear {
                                noteReaderInteraction()
                                currentPage = index
                                ensurePageLoaded(index: index)
                                prefetchAround(index: index)
                                if index >= max(0, pageCount - 3) {
                                    prefetchNextChapterMetadataIfNeeded()
                                }
                                if index >= pageCount - 1 {
                                    markCurrentChapterComplete()
                                }
                            }
                    }

                    chapterEndFooter
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { _ in
                        noteReaderInteraction()
                        if isAutoScrolling {
                            isAutoScrolling = false
                            autoScrollPausedByDrag = true
                        }
                    }
            )
            .contentShape(Rectangle())
            .onTapGesture {
                noteReaderInteraction()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHUD.toggle()
                }
            }
        } else if isLandscapePad && dualPageSpreadEnabled {
            let spreads = buildPageSpreads()
            let spreadSelection = Binding<Int>(
                get: {
                    spreads.firstIndex(where: { $0.contains(currentPage) }) ?? 0
                },
                set: { newSpreadIdx in
                    guard spreads.indices.contains(newSpreadIdx),
                          let firstPage = spreads[newSpreadIdx].first else { return }
                    currentPage = firstPage
                }
            )
            TabView(selection: spreadSelection) {
                ForEach(spreads.indices, id: \.self) { spreadIdx in
                    let pages = spreads[spreadIdx]
                    ReaderDualSpreadPage(
                        pageIndices: pages,
                        pageImages: pageImages,
                        failedPages: failedPages,
                        isRTL: readerMode == .pagedRTL,
                        onRetry: { idx in
                            failedPages.remove(idx)
                            ensurePageLoaded(index: idx)
                        },
                        onTapCenter: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showHUD.toggle()
                            }
                        },
                        onTapLeftEdge: {
                            turnPage(isLeftEdge: true)
                        },
                        onTapRightEdge: {
                            turnPage(isLeftEdge: false)
                        }
                    )
                    .tag(spreadIdx)
                    .onAppear {
                        for p in pages {
                            ensurePageLoaded(index: p)
                            prefetchAround(index: p)
                        }
                        if pages.contains(where: { $0 >= pageCount - 1 }) {
                            markCurrentChapterComplete()
                        }
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, readerMode == .pagedRTL ? .rightToLeft : .leftToRight)
            .ignoresSafeArea()
        } else {
            TabView(selection: $currentPage) {
                ForEach(0..<pageCount, id: \.self) { index in
                    ReaderZoomablePage(
                        image: displayedImage(for: index),
                        isFailed: failedPages.contains(index),
                        pageNumber: index + 1,
                        guidedPanelRect: (guidedViewEnabled && index == currentPage)
                            ? activeGuidedPanelRect(for: index)
                            : nil,
                        translateModeEnabled: translateModeEnabled,
                        onRetry: {
                            failedPages.remove(index)
                            ensurePageLoaded(index: index)
                        },
                        onTapCenter: {
                            if guidedViewEnabled {
                                advanceGuidedPanel(forward: true)
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showHUD.toggle()
                                }
                            }
                        },
                        onTapLeftEdge: {
                            if guidedViewEnabled {
                                advanceGuidedPanel(forward: readerMode == .pagedRTL)
                            } else {
                                turnPage(isLeftEdge: true)
                            }
                        },
                        onTapRightEdge: {
                            if guidedViewEnabled {
                                advanceGuidedPanel(forward: readerMode != .pagedRTL)
                            } else {
                                turnPage(isLeftEdge: false)
                            }
                        },
                        onTranslateAtPoint: { normalizedPt in
                            triggerBubbleTranslation(pageIndex: index, normalizedPoint: normalizedPt)
                        }
                    )
                    .tag(index)
                    .onAppear {
                        ensurePageLoaded(index: index)
                        prefetchAround(index: index)
                        processPageShaderIfNeeded(index: index)
                        if guidedViewEnabled {
                            Task { await ensurePanelsDetected(for: index) }
                        }
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, readerMode == .pagedRTL ? .rightToLeft : .leftToRight)
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func webtoonPageView(index: Int) -> some View {
        if let image = displayedImage(for: index) {
            GeometryReader { cellGeo in
                let displayWidth = min(cellGeo.size.width, horizontalSizeClass == .regular ? 820 : cellGeo.size.width)
                let aspect = max(image.size.height / max(image.size.width, 1), 0.1)
                let displayHeight = displayWidth * aspect

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: displayWidth, height: displayHeight)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        if translateModeEnabled {
                            let normX = min(max(loc.x / max(cellGeo.size.width, 1), 0), 1)
                            let normY = min(max(loc.y / max(displayHeight, 1), 0), 1)
                            triggerBubbleTranslation(pageIndex: index, normalizedPoint: CGPoint(x: normX, y: normY))
                        } else {
                            noteReaderInteraction()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showHUD.toggle()
                            }
                        }
                    }
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.45)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onEnded { value in
                                if case .second(true, let drag) = value {
                                    let pt = drag?.startLocation ?? CGPoint(x: cellGeo.size.width * 0.5, y: displayHeight * 0.5)
                                    let normX = min(max(pt.x / max(cellGeo.size.width, 1), 0), 1)
                                    let normY = min(max(pt.y / max(displayHeight, 1), 0), 1)
                                    triggerBubbleTranslation(pageIndex: index, normalizedPoint: CGPoint(x: normX, y: normY))
                                }
                            }
                    )
            }
            .frame(height: {
                let maxW = horizontalSizeClass == .regular ? 820.0 : Double(UIScreen.main.bounds.width)
                let aspect = Double(image.size.height / max(image.size.width, 1))
                return CGFloat(maxW * aspect)
            }())
        } else if failedPages.contains(index) {
            VStack(spacing: 10) {
                Text("Failed to load page \(index + 1)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                Button("Retry") {
                    failedPages.remove(index)
                    ensurePageLoaded(index: index)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 320)
            .background(Color.white.opacity(0.05))
        } else {
            VStack(spacing: 8) {
                ProgressView()
                    .tint(.white)
                Text("Page \(index + 1)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 420)
            .background(Color.white.opacity(0.03))
        }
    }

    private var chapterEndFooter: some View {
        VStack(spacing: 14) {
            if let ch = activeChapter {
                Text("Finished Ch. \(ch.formattedChapterNumber)")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            HStack(spacing: 12) {
                if hasNextChapter {
                    Button {
                        markCurrentChapterComplete()
                        currentChapterIndex += 1
                    } label: {
                        Label("Next Chapter", systemImage: "arrow.right.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        markCurrentChapterComplete()
                        dismiss()
                    } label: {
                        Label("Finish & Close", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Color.black)
    }

    // MARK: - HUD Overlay
    private var hudOverlay: some View {
        VStack {
            // Top Bar
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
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
                        if let ch = activeChapter {
                            Text("Ch. \(ch.formattedChapterNumber)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        if isReadingOffline {
                            Text("OFFLINE")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.85), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }

                Spacer()

                // ARKit Gaze Active Status Dot
                if gazeController.isRunning {
                    Circle()
                        .fill(gazeController.isAttentive ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                }

                // Guaranteed Vision Smart Guided View Toggle (Visible in BOTH Paged & Vertical Modes!)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        if readerMode == .webtoon && !guidedViewEnabled {
                            readerMode = .pagedLTR
                        }
                        guidedViewEnabled.toggle()
                    }
                } label: {
                    Image(systemName: guidedViewEnabled ? "viewfinder.circle.fill" : "viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(guidedViewEnabled ? store.selectedTheme.accentColor.opacity(0.65) : Color.clear, in: Circle())
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Guided Panel View")

                // Offline Tap-to-Translate Toggle
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        translateModeEnabled.toggle()
                    }
                    if translateModeEnabled {
                        store.showToast("Tap or long-press any speech bubble to translate")
                    }
                } label: {
                    Image(systemName: "character.bubble.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(translateModeEnabled ? store.selectedTheme.accentColor.opacity(0.65) : Color.clear, in: Circle())
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Tap-to-Translate")

                // Instant Device Handoff
                Button {
                    showHandoffSheet = true
                } label: {
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Send to Nearby Device")

                if let ch = activeChapter,
                   !store.offlineChapters.isDownloaded(suwayomiChapterId: ch.id),
                   (context.directModule != nil || store.suwayomiConfig.isConfigured) {
                    let isDownloading = store.offlineChapters.activeDownloads[ch.id] != nil
                    Button {
                        Task {
                            if let directMod = context.directModule, let directCh = activeDirectChapter {
                                await store.downloadDirectChapter(
                                    item: context.item,
                                    module: directMod,
                                    mangaId: context.directMangaId ?? context.item.id,
                                    chapter: directCh
                                )
                            } else {
                                await store.downloadChapter(
                                    item: context.item,
                                    suwayomiMangaId: ch.mangaId,
                                    chapter: ch
                                )
                            }
                        }
                    } label: {
                        if isDownloading {
                            ProgressView()
                                .tint(.white)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                                .foregroundStyle(.white)
                        }
                    }
                    .disabled(isDownloading)
                }

                Menu {
                    ForEach(MangaReaderMode.allCases) { mode in
                        Button {
                            readerMode = mode
                        } label: {
                            Label(
                                mode.rawValue,
                                systemImage: readerMode == mode ? "checkmark" : mode.icon
                            )
                        }
                    }
                    if KomaLayout.isPad && readerMode != .webtoon {
                        Divider()
                        Button {
                            dualPageSpreadEnabled.toggle()
                        } label: {
                            Label(
                                "Dual-Page Spread",
                                systemImage: dualPageSpreadEnabled ? "checkmark" : "rectangle.split.2x1"
                            )
                        }
                        Button {
                            coverOffsetShiftEnabled.toggle()
                        } label: {
                            Label(
                                "Cover-Page Offset Shift",
                                systemImage: coverOffsetShiftEnabled ? "checkmark" : "arrow.left.arrow.right"
                            )
                        }
                    }
                    Divider()
                    Menu {
                        ForEach(KomaMangaShaderMode.allCases) { mode in
                            Button {
                                mangaShaderRaw = mode.rawValue
                            } label: {
                                Label(mode.rawValue, systemImage: activeMangaShaderMode == mode ? "checkmark" : mode.icon)
                            }
                        }
                        Divider()
                        Button {
                            autoTrimBorders.toggle()
                        } label: {
                            Label("Auto-Trim White Borders", systemImage: autoTrimBorders ? "checkmark" : "crop")
                        }
                    } label: {
                        Label("Metal Manga Shaders", systemImage: "moon.stars.fill")
                    }
                    if GazeScrollController.isSupportedOnDevice {
                        Button {
                            gazeScrollEnabled.toggle()
                        } label: {
                            Label("ARKit Gaze Scroll", systemImage: gazeScrollEnabled ? "checkmark" : "eye")
                        }
                    }
                    Button {
                        clipCurrentPageToScrapbook()
                    } label: {
                        Label("Clip Page to Scrapbook", systemImage: "scissors")
                    }
                    Button {
                        showLoreSheet = true
                    } label: {
                        Label("Spoiler-Safe AI Lore", systemImage: "sparkles")
                    }
                    Button {
                        minimizeToNowReadingBar()
                    } label: {
                        Label("Minimize to Now-Reading Bar", systemImage: "chevron.down.circle")
                    }
                    Divider()
                    Button {
                        showReaderSettingsSheet = true
                    } label: {
                        Label("Reader & AirPods Settings", systemImage: "airpodspro")
                    }
                } label: {
                    Image(systemName: readerMode.icon)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.75), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .top)
            )

            Spacer()

            // Bottom Bar
            if pageCount > 0 {
                VStack(spacing: 10) {
                    if readerMode == .webtoon {
                        HStack(spacing: 10) {
                            Button {
                                autoScrollPausedByDrag = false
                                isAutoScrolling.toggle()
                            } label: {
                                Label(
                                    isAutoScrolling ? "Pause" : "Auto-Scroll",
                                    systemImage: isAutoScrolling ? "pause.fill" : "play.fill"
                                )
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    isAutoScrolling ? store.selectedTheme.accentColor : Color.white.opacity(0.16),
                                    in: Capsule()
                                )
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Slider(value: $autoScrollSpeed, in: 0.25...4.0, step: 0.25)
                                .tint(store.selectedTheme.accentColor)

                            Text(String(format: "%.2gx", autoScrollSpeed))
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 36, alignment: .trailing)

                            Button {
                                showReaderSettingsSheet = true
                            } label: {
                                Image(systemName: selectedAirPodsMode == .off ? "airpodspro" : "airpodspro.chargingcase.wireless.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selectedAirPodsMode == .off ? .white.opacity(0.75) : store.selectedTheme.accentColor)
                                    .frame(width: 30, height: 30)
                                    .background(Color.white.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("AirPods Reader Controls")
                        }
                    }

                    if pageCount > 1 {
                        Slider(
                            value: Binding(
                                get: { Double(currentPage) },
                                set: { currentPage = min(max(0, Int($0.rounded())), pageCount - 1) }
                            ),
                            in: 0...Double(pageCount - 1),
                            step: 1
                        )
                        .tint(store.selectedTheme.accentColor)
                    }

                    HStack {
                        Button {
                            if hasPreviousChapter {
                                currentChapterIndex -= 1
                            }
                        } label: {
                            Label("Prev Ch", systemImage: "chevron.left")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .foregroundStyle(hasPreviousChapter ? .white : .white.opacity(0.35))
                        }
                        .disabled(!hasPreviousChapter)

                        Spacer()

                        Text("Page \(min(currentPage + 1, pageCount)) / \(pageCount)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)

                        Spacer()

                        Button {
                            if hasNextChapter {
                                markCurrentChapterComplete()
                                currentChapterIndex += 1
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Next Ch")
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(hasNextChapter ? .white : .white.opacity(0.35))
                        }
                        .disabled(!hasNextChapter)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Vision Panel Guided View & Bubble Translation Helpers
    private func activeGuidedPanelRect(for pageIndex: Int) -> CGRect? {
        guard let panelIdx = activePanelIndex,
              let panels = detectedPanelsByPage[pageIndex],
              panels.indices.contains(panelIdx) else {
            return nil
        }
        return panels[panelIdx]
    }

    private func ensurePanelsDetected(for pageIndex: Int) async {
        guard let img = pageImages[pageIndex] else { return }
        if detectedPanelsByPage[pageIndex] != nil { return }
        let chId = activeChapter?.id ?? currentChapterIndex
        let isRTL = (readerMode == .pagedRTL)
        let panels = await MangaPanelDetector.shared.detectPanels(
            in: img,
            cacheKey: "\(chId)-\(pageIndex)",
            isRTL: isRTL
        )
        detectedPanelsByPage[pageIndex] = panels
    }

    private func advanceGuidedPanel(forward: Bool) {
        noteReaderInteraction()
        let panels = detectedPanelsByPage[currentPage] ?? []
        if panels.isEmpty {
            Task { await ensurePanelsDetected(for: currentPage) }
            turnPage(isLeftEdge: forward ? (readerMode == .pagedRTL) : (readerMode != .pagedRTL))
            return
        }

        if forward {
            if let idx = activePanelIndex {
                if idx + 1 < panels.count {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        activePanelIndex = idx + 1
                    }
                } else {
                    // Brief full-page exit then next page
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        activePanelIndex = nil
                    }
                    if currentPage + 1 < pageCount {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentPage += 1
                            }
                        }
                    } else if hasNextChapter {
                        markCurrentChapterComplete()
                        currentChapterIndex += 1
                    }
                }
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    activePanelIndex = 0
                }
            }
        } else {
            if let idx = activePanelIndex {
                if idx > 0 {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        activePanelIndex = idx - 1
                    }
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        activePanelIndex = nil
                    }
                }
            } else if currentPage > 0 {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPage -= 1
                }
            }
        }
    }

    private func triggerBubbleTranslation(pageIndex: Int, normalizedPoint: CGPoint) {
        guard let img = pageImages[pageIndex], !isRunningOCR else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isRunningOCR = true
        Task {
            let result = await MangaBubbleOCR.recognizeBubble(in: img, normalizedPoint: normalizedPoint)
            await MainActor.run {
                isRunningOCR = false
                if let result {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        activeBubbleOCR = result
                    }
                } else {
                    store.showToast("No readable text detected in that bubble")
                }
            }
        }
    }

    private func configureGazeScrollIfNeeded() {
        guard GazeScrollController.isSupportedOnDevice else { return }
        if gazeScrollEnabled {
            gazeController.onAttentionChanged = { attentive in
                guard readerMode == .webtoon else { return }
                if !attentive && isAutoScrolling {
                    isAutoScrolling = false
                    autoScrollPausedByDrag = true
                } else if attentive && autoScrollPausedByDrag {
                    autoScrollPausedByDrag = false
                    isAutoScrolling = true
                }
            }
            gazeController.onSpeedNudge = { delta in
                autoScrollSpeed = min(max(autoScrollSpeed + delta, 0.25), 4.0)
            }
            gazeController.start()
        } else {
            gazeController.stop()
        }
    }

    private func processPageShaderIfNeeded(index: Int) {
        guard (activeMangaShaderMode != .off || autoTrimBorders),
              processedPageImages[index] == nil,
              let rawImg = pageImages[index] else { return }
        let mode = activeMangaShaderMode
        let trim = autoTrimBorders
        let chId = activeChapter?.id ?? currentChapterIndex
        Task {
            let processed = await MangaMetalShaderEngine.shared.process(
                image: rawImg,
                cacheKey: "\(chId)-\(index)",
                mode: mode,
                autoTrimBorders: trim
            )
            processedPageImages[index] = processed
        }
    }

    private func reprocessVisiblePages() {
        for idx in max(0, currentPage - 1)...min(max(0, pageCount - 1), currentPage + 2) {
            processPageShaderIfNeeded(index: idx)
        }
    }

    private func clipCurrentPageToScrapbook() {
        guard let img = displayedImage(for: currentPage) else {
            store.showToast("Page not loaded yet")
            return
        }
        let chLabel = activeChapter?.formattedChapterNumber ?? "\(currentChapterIndex + 1)"
        if KomaUserVaultStore.shared.saveClip(
            image: img,
            title: context.item.title,
            chapterLabel: chLabel,
            pageNumber: currentPage + 1
        ) != nil {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            store.showToast("Clipped p.\(currentPage + 1) to Panel Scrapbook")
        }
    }

    private func minimizeToNowReadingBar() {
        saveCurrentReadingProgress()
        var ctx = context
        ctx = ReaderLaunchContext(
            item: context.item,
            chapters: context.chapters,
            initialIndex: currentChapterIndex,
            initialPageIndex: currentPage,
            directModule: context.directModule,
            directChapters: context.directChapters,
            directMangaId: context.directMangaId
        )
        GlobalOverlayCoordinator.shared.minimizeManga(
            item: context.item,
            chapterLabel: activeChapter?.formattedChapterNumber ?? "\(currentChapterIndex + 1)",
            pageNumber: currentPage + 1,
            context: ctx
        )
        dismiss()
    }

    // MARK: - AirPods & Loading
    private func configureAirPodsController() {
        airPodsController.onToggleAutoScroll = { [self] in
            guard self.readerMode == .webtoon else { return }
            self.autoScrollPausedByDrag = false
            self.isAutoScrolling.toggle()
            self.store.showToast(self.isAutoScrolling ? "Auto-Scroll On" : "Auto-Scroll Paused")
        }
        airPodsController.onIncreaseSpeed = { [self] in
            let next = min(4.0, (self.autoScrollSpeed + 0.5).roundedToQuarter())
            self.autoScrollSpeed = next
            self.store.showToast(String(format: "Scroll Speed %.2gx", next))
        }
        airPodsController.onDecreaseSpeed = { [self] in
            let next = max(0.25, (self.autoScrollSpeed - 0.5).roundedToQuarter())
            self.autoScrollSpeed = next
            self.store.showToast(String(format: "Scroll Speed %.2gx", next))
        }
        airPodsController.activate(mode: selectedAirPodsMode)
    }

    // MARK: - Loading & Syncing
    private func loadActiveChapter() async {
        guard let chapter = activeChapter else {
            isLoadingChapter = false
            errorMessage = "Chapter not found."
            return
        }

        isLoadingChapter = true
        errorMessage = nil
        pageImages = [:]
        loadingPages = []
        failedPages = []
        remotePages = []
        currentPage = 0
        pageCount = 0

        if let localURLs = store.offlineChapters.localPageURLs(suwayomiChapterId: chapter.id) {
            isReadingOffline = true
            pageCount = localURLs.count
            if !didApplyInitialPage && context.initialPageIndex > 0 {
                didApplyInitialPage = true
                currentPage = min(context.initialPageIndex, max(0, pageCount - 1))
            }
            for (idx, fileURL) in localURLs.enumerated() {
                if let img = UIImage(contentsOfFile: fileURL.path) {
                    pageImages[idx] = img
                } else {
                    failedPages.insert(idx)
                }
            }
            isLoadingChapter = false
            return
        }

        isReadingOffline = false

        if let prefetched = prefetchedChapterPages[chapter.id], !prefetched.isEmpty {
            remotePages = prefetched
            pageCount = prefetched.count
            let startPage = (!didApplyInitialPage && context.initialPageIndex > 0)
                ? min(context.initialPageIndex, max(0, pageCount - 1))
                : 0
            didApplyInitialPage = true
            currentPage = startPage
            isLoadingChapter = false
            ensurePageLoaded(index: startPage)
            prefetchAround(index: startPage)
            return
        }

        if let directMod = context.directModule, let directCh = activeDirectChapter {
            do {
                let pages = try await store.jsRuntime.getPages(module: directMod, chapterId: directCh.id)
                remotePages = pages
                pageCount = pages.count
                let startPage = (!didApplyInitialPage && context.initialPageIndex > 0)
                    ? min(context.initialPageIndex, max(0, pageCount - 1))
                    : 0
                didApplyInitialPage = true
                currentPage = startPage
                isLoadingChapter = false

                ensurePageLoaded(index: startPage)
                prefetchAround(index: startPage)
            } catch {
                isLoadingChapter = false
                errorMessage = error.localizedDescription
            }
            return
        }

        if let bridgeSourceId = context.pcBridgeSourceId,
           context.pcBridgeChapterURLs.indices.contains(currentChapterIndex) {
            do {
                let bridgePages = try await KomaPCBridgeService.shared.fetchPages(
                    sourceId: bridgeSourceId,
                    url: context.pcBridgeChapterURLs[currentChapterIndex]
                )
                let pages = bridgePages.map { p in
                    let resolved = KomaPCBridgeService.shared.proxiedURL(pathOrURL: p.imageUrl)?.absoluteString ?? p.imageUrl
                    return DirectPage(index: p.index, url: resolved, headers: [:])
                }
                remotePages = pages
                pageCount = pages.count
                let startPage = (!didApplyInitialPage && context.initialPageIndex > 0)
                    ? min(context.initialPageIndex, max(0, pageCount - 1))
                    : 0
                didApplyInitialPage = true
                currentPage = startPage
                isLoadingChapter = false

                ensurePageLoaded(index: startPage)
                prefetchAround(index: startPage)
            } catch {
                isLoadingChapter = false
                errorMessage = error.localizedDescription
            }
            return
        }

        guard store.suwayomiConfig.isConfigured else {
            isLoadingChapter = false
            errorMessage = "This chapter is not downloaded and Suwayomi server is not configured."
            return
        }

        do {
            let pages = try await store.suwayomi.fetchChapterPages(
                config: store.suwayomiConfig,
                chapterId: chapter.id
            )
            remotePages = pages.enumerated().map { DirectPage(index: $0.offset, url: $0.element, headers: [:]) }
            pageCount = pages.count
            let startPage = (!didApplyInitialPage && context.initialPageIndex > 0)
                ? min(context.initialPageIndex, max(0, pageCount - 1))
                : 0
            didApplyInitialPage = true
            currentPage = startPage
            isLoadingChapter = false

            ensurePageLoaded(index: startPage)
            prefetchAround(index: startPage)
        } catch {
            isLoadingChapter = false
            errorMessage = error.localizedDescription
        }
    }

    private func saveCurrentReadingProgress() {
        guard let ch = activeChapter else { return }
        store.sourceMappings.updateMangaReadingProgress(
            for: context.item,
            chapterId: ch.id,
            chapterNumber: ch.chapterNumber,
            pageIndex: currentPage
        )
    }

    private func prefetchNextChapterMetadataIfNeeded() {
        let nextIdx = currentChapterIndex + 1
        guard context.chapters.indices.contains(nextIdx) else { return }
        let nextChapter = context.chapters[nextIdx]
        guard prefetchedChapterPages[nextChapter.id] == nil,
              !prefetchingChapterIds.contains(nextChapter.id),
              store.offlineChapters.localPageURLs(suwayomiChapterId: nextChapter.id) == nil else {
            return
        }

        prefetchingChapterIds.insert(nextChapter.id)
        let directMod = context.directModule
        let directCh = context.directChapters.indices.contains(nextIdx)
            ? context.directChapters[nextIdx]
            : context.directChapters.first(where: { $0.stableNegativeIntId == nextChapter.id })
        let config = store.suwayomiConfig
        let suwayomi = store.suwayomi
        let runtime = store.jsRuntime

        Task {
            if let directMod, let directCh {
                if let pages = try? await runtime.getPages(module: directMod, chapterId: directCh.id), !pages.isEmpty {
                    prefetchedChapterPages[nextChapter.id] = pages
                }
            } else if config.isConfigured {
                if let pages = try? await suwayomi.fetchChapterPages(config: config, chapterId: nextChapter.id), !pages.isEmpty {
                    prefetchedChapterPages[nextChapter.id] = pages.enumerated().map {
                        DirectPage(index: $0.offset, url: $0.element, headers: [:])
                    }
                }
            }
            prefetchingChapterIds.remove(nextChapter.id)
        }
    }

    private func ensurePageLoaded(index: Int) {
        guard !isReadingOffline,
              remotePages.indices.contains(index),
              pageImages[index] == nil,
              !loadingPages.contains(index) else {
            return
        }

        loadingPages.insert(index)
        let page = remotePages[index]
        let isDirect = context.directModule != nil
        let config = store.suwayomiConfig
        let service = store.suwayomi

        Task {
            do {
                let data: Data
                if isDirect {
                    guard let pageURL = URL(string: page.url) else {
                        throw DirectRepoError.invalidURL
                    }
                    var req = URLRequest(url: pageURL)
                    req.timeoutInterval = 30
                    for (k, v) in page.headers {
                        req.setValue(v, forHTTPHeaderField: k)
                    }
                    let (respData, response) = try await URLSession.shared.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        throw DirectRepoError.httpError(http.statusCode)
                    }
                    data = respData
                } else {
                    data = try await service.downloadImageData(config: config, urlString: page.url)
                }

                let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                    guard let rawImg = UIImage(data: data) else { return nil }
                    return rawImg.preparingForDisplay() ?? rawImg
                }.value
                if let decoded {
                    pageImages[index] = decoded
                    failedPages.remove(index)
                } else {
                    failedPages.insert(index)
                }
            } catch {
                failedPages.insert(index)
            }
            loadingPages.remove(index)
        }
    }

    private func prefetchAround(index: Int) {
        guard !isReadingOffline else { return }
        for offset in 1...4 {
            let next = index + offset
            if remotePages.indices.contains(next) {
                ensurePageLoaded(index: next)
            }
        }
    }

    private func turnPage(isLeftEdge: Bool) {
        let goForward: Bool
        if readerMode == .pagedRTL {
            goForward = isLeftEdge
        } else {
            goForward = !isLeftEdge
        }

        let step: Int
        if isLandscapePad && dualPageSpreadEnabled && readerMode != .webtoon {
            let spreads = buildPageSpreads()
            if let currentSpreadIdx = spreads.firstIndex(where: { $0.contains(currentPage) }) {
                let targetSpreadIdx = goForward ? currentSpreadIdx + 1 : currentSpreadIdx - 1
                if spreads.indices.contains(targetSpreadIdx), let targetPage = spreads[targetSpreadIdx].first {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        currentPage = targetPage
                    }
                }
                return
            }
            step = 2
        } else {
            step = 1
        }

        if goForward {
            if currentPage + step < pageCount {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPage += step
                }
            } else if currentPage + 1 < pageCount {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPage = pageCount - 1
                }
            }
        } else {
            if currentPage - step >= 0 {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPage -= step
                }
            } else if currentPage > 0 {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPage = 0
                }
            }
        }
    }

    private func markCurrentChapterComplete() {
        guard let chapter = activeChapter,
              !syncedChapterIds.contains(chapter.id) else {
            return
        }
        syncedChapterIds.insert(chapter.id)
        let directCh = activeDirectChapter
        Task {
            if let directCh {
                await store.completeDirectChapter(item: context.item, chapter: directCh)
            } else {
                await store.completeChapter(item: context.item, chapter: chapter, pageCount: pageCount)
            }
        }
    }
}

// MARK: - Zoomable Paged Reader Cell (with Vision Guided View & Tap-to-Translate)
private struct ReaderZoomablePage: View {
    let image: UIImage?
    let isFailed: Bool
    let pageNumber: Int
    var guidedPanelRect: CGRect? = nil
    var translateModeEnabled: Bool = false
    let onRetry: () -> Void
    let onTapCenter: () -> Void
    let onTapLeftEdge: () -> Void
    let onTapRightEdge: () -> Void
    var onTranslateAtPoint: ((CGPoint) -> Void)? = nil

    @State private var scale: CGFloat = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if let image {
                    let fitted = fittedImageRect(imageSize: image.size, containerSize: geo.size)
                    let guidedTransform = computeGuidedTransform(panel: guidedPanelRect, fittedRect: fitted, containerSize: geo.size)
                    let effectiveScale = guidedPanelRect != nil ? guidedTransform.scale : scale
                    let effectiveOffset = guidedPanelRect != nil ? guidedTransform.offset : .zero

                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(effectiveScale)
                        .offset(effectiveOffset)
                        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: guidedPanelRect)
                        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: scale)
                } else if isFailed {
                    VStack(spacing: 12) {
                        Text("Failed to load page \(pageNumber)")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                        Button("Retry", action: onRetry)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text("Page \(pageNumber)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !translateModeEnabled, guidedPanelRect == nil else { return }
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    scale = scale > 1.05 ? 1.0 : 2.2
                }
            }
            .onTapGesture { location in
                if translateModeEnabled, let image {
                    let norm = normalizedPointInImage(tap: location, imageSize: image.size, containerSize: geo.size)
                    onTranslateAtPoint?(norm)
                    return
                }
                let width = max(geo.size.width, 1)
                let relX = location.x / width
                if relX < 0.25 {
                    onTapLeftEdge()
                } else if relX > 0.75 {
                    onTapRightEdge()
                } else {
                    onTapCenter()
                }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onEnded { value in
                        if case .second(true, let drag) = value, let image {
                            let loc = drag?.startLocation ?? CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                            let norm = normalizedPointInImage(tap: loc, imageSize: image.size, containerSize: geo.size)
                            onTranslateAtPoint?(norm)
                        }
                    }
            )
        }
    }

    private func fittedImageRect(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        let imgW = max(imageSize.width, 1)
        let imgH = max(imageSize.height, 1)
        let contW = max(containerSize.width, 1)
        let contH = max(containerSize.height, 1)
        let ratio = min(contW / imgW, contH / imgH)
        let w = imgW * ratio
        let h = imgH * ratio
        return CGRect(x: (contW - w) * 0.5, y: (contH - h) * 0.5, width: w, height: h)
    }

    private func normalizedPointInImage(tap: CGPoint, imageSize: CGSize, containerSize: CGSize) -> CGPoint {
        let fitted = fittedImageRect(imageSize: imageSize, containerSize: containerSize)
        let nx = (tap.x - fitted.minX) / max(fitted.width, 1)
        let ny = (tap.y - fitted.minY) / max(fitted.height, 1)
        return CGPoint(x: min(max(nx, 0.02), 0.98), y: min(max(ny, 0.02), 0.98))
    }

    private func computeGuidedTransform(panel: CGRect?, fittedRect: CGRect, containerSize: CGSize) -> (scale: CGFloat, offset: CGSize) {
        guard let panel else { return (1.0, .zero) }
        let padFactor: CGFloat = 0.90
        let panelW = max(panel.width * fittedRect.width, 1)
        let panelH = max(panel.height * fittedRect.height, 1)
        let zoomX = (containerSize.width * padFactor) / panelW
        let zoomY = (containerSize.height * padFactor) / panelH
        let targetScale = min(max(min(zoomX, zoomY), 1.15), 3.4)

        let panelCenterX = fittedRect.minX + panel.midX * fittedRect.width
        let panelCenterY = fittedRect.minY + panel.midY * fittedRect.height
        let dx = (containerSize.width * 0.5 - panelCenterX) * targetScale
        let dy = (containerSize.height * 0.5 - panelCenterY) * targetScale
        return (targetScale, CGSize(width: dx, height: dy))
    }
}

// MARK: - iPad Landscape Dual-Page Spread Cell
private struct ReaderDualSpreadPage: View {
    let pageIndices: [Int]
    let pageImages: [Int: UIImage]
    let failedPages: Set<Int>
    let isRTL: Bool
    let onRetry: (Int) -> Void
    let onTapCenter: () -> Void
    let onTapLeftEdge: () -> Void
    let onTapRightEdge: () -> Void

    @State private var scale: CGFloat = 1.0

    var body: some View {
        GeometryReader { geo in
            let orderedIndices: [Int] = {
                guard pageIndices.count == 2 else { return pageIndices }
                return isRTL ? [pageIndices[1], pageIndices[0]] : pageIndices
            }()

            ZStack {
                Color.black

                HStack(spacing: 2) {
                    ForEach(orderedIndices, id: \.self) { idx in
                        if let img = pageImages[idx] {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: geo.size.height)
                        } else if failedPages.contains(idx) {
                            VStack(spacing: 10) {
                                Text("Failed page \(idx + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.8))
                                Button("Retry") { onRetry(idx) }
                                    .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, maxHeight: geo.size.height)
                        } else {
                            VStack(spacing: 8) {
                                ProgressView().tint(.white)
                                Text("Page \(idx + 1)")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity, maxHeight: geo.size.height)
                        }
                    }
                }
                .scaleEffect(scale)
                .animation(.spring(response: 0.25, dampingFraction: 0.85), value: scale)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    scale = scale > 1.05 ? 1.0 : 2.0
                }
            }
            .onTapGesture { location in
                let width = max(geo.size.width, 1)
                let relX = location.x / width
                if relX < 0.25 {
                    onTapLeftEdge()
                } else if relX > 0.75 {
                    onTapRightEdge()
                } else {
                    onTapCenter()
                }
            }
        }
    }
}

// MARK: - Offline Downloads Management Sheet
struct DownloadsSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var readerContext: ReaderLaunchContext?

    private struct MangaDownloadGroup: Identifiable {
        let id: String
        let title: String
        let coverURL: String?
        let records: [DownloadedChapterRecord]
    }

    private var groupedDownloads: [MangaDownloadGroup] {
        let grouped = Dictionary(grouping: store.offlineChapters.downloadedChapters) { $0.mediaItemId }
        return grouped.map { key, records in
            let sorted = records.sorted { $0.chapterNumber > $1.chapterNumber }
            let first = sorted.first
            return MangaDownloadGroup(
                id: key,
                title: first?.mangaTitle ?? "Manga",
                coverURL: first?.coverURL,
                records: sorted
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(imageURL: nil, accentHex: nil)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryCard

                        if groupedDownloads.isEmpty {
                            emptyStateCard
                        } else {
                            ForEach(groupedDownloads) { group in
                                mangaGroupCard(group)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !store.offlineChapters.downloadedChapters.isEmpty {
                        Button("Clear All", role: .destructive) {
                            store.offlineChapters.deleteAllDownloads()
                            store.showToast("Cleared all offline chapters")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fullScreenCover(item: $readerContext) { ctx in
                MangaReaderView(context: ctx)
                    .environmentObject(store)
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Offline Storage")
                        .font(.headline)
                    Text("\(store.offlineChapters.downloadedChapters.count) chapters · \(store.offlineChapters.formattedTotalSize)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "internaldrive.fill")
                    .font(.title2)
                    .foregroundStyle(store.selectedTheme.accentColor)
            }

            if store.offlineChapters.pendingSyncCount > 0 {
                Divider()
                HStack {
                    Label(
                        "\(store.offlineChapters.pendingSyncCount) offline read(s) queued to sync",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)

                    Spacer()

                    Button("Sync Now") {
                        Task {
                            await store.flushPendingOfflineSyncs()
                            store.showToast("Sync attempt finished")
                        }
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No Offline Chapters")
                .font(.headline)
            Text("Open any manga in your library and tap Download next to a chapter to read it offline.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .komaEditorialCard(cornerRadius: 18)
    }

    private func mangaGroupCard(_ group: MangaDownloadGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PosterImage(urlString: group.coverURL, cornerRadius: 10)
                    .frame(width: 44, height: 62)

                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title)
                        .font(.headline)
                        .lineLimit(2)
                    Text("\(group.records.count) chapter(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(role: .destructive) {
                    store.offlineChapters.deleteAllForManga(mediaItemId: group.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }

            Divider()

            ForEach(group.records) { rec in
                HStack(spacing: 10) {
                    Button {
                        openDownloadedChapter(rec, fromGroup: group)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("Ch. \(rec.formattedChapterNumber)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if rec.isRead {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                    if rec.needsAniListSync || rec.needsSuwayomiSync {
                                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text("\(rec.chapterName) · \(rec.formattedSize)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "book.fill")
                                .font(.caption)
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        store.offlineChapters.deleteChapter(recordId: rec.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
    }

    private func openDownloadedChapter(_ record: DownloadedChapterRecord, fromGroup group: MangaDownloadGroup) {
        let ascending = group.records
            .sorted { $0.chapterNumber < $1.chapterNumber }
            .map { $0.asSuwayomiChapter }
        let startIndex = ascending.firstIndex(where: { $0.id == record.suwayomiChapterId }) ?? 0

        let resolvedItem = store.library.first(where: { $0.id == group.id }) ?? fallbackMediaItem(from: record)
        readerContext = ReaderLaunchContext(
            item: resolvedItem,
            chapters: ascending,
            initialIndex: startIndex
        )
    }

    private func fallbackMediaItem(from record: DownloadedChapterRecord) -> MediaItem {
        let subType = MangaSubFilter(rawValue: record.mangaSubTypeRaw)
        let country: String?
        let format: String?
        switch subType {
        case .manhwa:
            country = "KR"
            format = "MANGA"
        case .manhua:
            country = "CN"
            format = "MANGA"
        case .novel:
            country = "JP"
            format = "NOVEL"
        default:
            country = "JP"
            format = "MANGA"
        }

        return MediaItem(
            id: record.mediaItemId,
            source: .anilist,
            category: .manga,
            anilistId: record.anilistId,
            traktId: nil,
            tmdbId: nil,
            title: record.mangaTitle,
            subtitle: nil,
            synopsis: "",
            coverURL: record.coverURL,
            bannerURL: nil,
            accentHex: nil,
            status: .current,
            progress: Int(floor(record.chapterNumber)),
            totalCount: nil,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: format,
            countryOfOrigin: country,
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )
    }
}

private extension Double {
    func roundedToQuarter() -> Double {
        (self * 4.0).rounded() / 4.0
    }
}

// MARK: - CADisplayLink Webtoon Auto-Scroll Bridge

private struct WebtoonAutoScrollBridge: UIViewRepresentable {
    let isScrolling: Bool
    let speedMultiplier: Double
    let onUserDrag: () -> Void
    let onReachedBottom: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        context.coordinator.anchorView = view
        context.coordinator.updateRunning(isScrolling: isScrolling)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.anchorView = uiView
        context.coordinator.updateRunning(isScrolling: isScrolling)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject {
        var parent: WebtoonAutoScrollBridge
        weak var anchorView: UIView?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval = 0

        init(parent: WebtoonAutoScrollBridge) {
            self.parent = parent
        }

        func updateRunning(isScrolling: Bool) {
            if isScrolling {
                if displayLink == nil {
                    lastTimestamp = 0
                    let link = CADisplayLink(target: self, selector: #selector(step(_:)))
                    link.add(to: .main, forMode: .common)
                    displayLink = link
                }
            } else {
                stop()
            }
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
            lastTimestamp = 0
        }

        @objc private func step(_ link: CADisplayLink) {
            if lastTimestamp == 0 {
                lastTimestamp = link.timestamp
                return
            }
            let dt = min(max(link.timestamp - lastTimestamp, 0), 0.1)
            lastTimestamp = link.timestamp

            guard let scrollView = findEnclosingScrollView(from: anchorView) else { return }

            if scrollView.isTracking || scrollView.isDragging {
                DispatchQueue.main.async {
                    self.parent.onUserDrag()
                }
                return
            }

            let maxOffsetY = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            guard maxOffsetY > 0 else { return }

            let pointsPerSecond = max(0.25, parent.speedMultiplier) * 90.0
            let nextY = scrollView.contentOffset.y + CGFloat(pointsPerSecond * dt)

            if nextY >= maxOffsetY - 2 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: maxOffsetY), animated: false)
                DispatchQueue.main.async {
                    self.parent.onReachedBottom()
                }
            } else {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: nextY), animated: false)
            }
        }

        private func findEnclosingScrollView(from view: UIView?) -> UIScrollView? {
            var current = view?.superview
            while let candidate = current {
                if let sv = candidate as? UIScrollView {
                    return sv
                }
                current = candidate.superview
            }
            return nil
        }
    }
}

// MARK: - Reader & AirPods Settings Sheet

private struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var seamlessWebtoonEnabled: Bool
    @Binding var autoScrollSpeed: Double
    @Binding var airPodsModeRaw: String
    let isHeadMotionAvailable: Bool
    let accentColor: Color

    var body: some View {
        NavigationStack {
            Form {
                Section("Webtoon Reader") {
                    Toggle("Seamless Chapter Transition", isOn: $seamlessWebtoonEnabled)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Auto-Scroll Speed")
                            Spacer()
                            Text(String(format: "%.2gx", autoScrollSpeed))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $autoScrollSpeed, in: 0.25...4.0, step: 0.25)
                            .tint(accentColor)
                    }
                }

                Section {
                    Picker("AirPods Controls", selection: $airPodsModeRaw) {
                        ForEach(AirPodsControlMode.allCases) { mode in
                            VStack(alignment: .leading) {
                                Text(mode.rawValue)
                            }
                            .tag(mode.rawValue)
                        }
                    }

                    if let selected = AirPodsControlMode(rawValue: airPodsModeRaw) {
                        Text(selected.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if airPodsModeRaw == AirPodsControlMode.headMotion.rawValue && !isHeadMotionAvailable {
                        Label("Connect AirPods Pro/Max for head motion control.", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("AirPods Hands-Free")
                } footer: {
                    Text("Stem Squeeze uses a silent audio loop to capture single/double/triple squeezes. Head Motion keeps your music playing while detecting a quick nod to toggle auto-scroll.")
                }
            }
            .navigationTitle("Reader Settings")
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
