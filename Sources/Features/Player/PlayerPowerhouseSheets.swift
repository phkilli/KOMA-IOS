import PhotosUI
import SwiftUI
import UIKit

// MARK: - 1. Pause-Screen "Who's That VA?" Overlay Sheet

struct VoiceActorCastSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let animeTitle: String
    let anilistId: Int?
    let accentColor: Color

    @State private var entries: [VoiceActorCharacterEntry] = []
    @State private var selectedLang = "JAPANESE"
    @State private var isLoading = true

    private var watchedIds: Set<Int> {
        Set(store.library.compactMap(\.anilistId))
    }

    private var filteredEntries: [VoiceActorCharacterEntry] {
        entries.filter { $0.vaLanguage == selectedLang }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Language", selection: $selectedLang) {
                    Text("Japanese VA").tag("JAPANESE")
                    Text("English VA").tag("ENGLISH")
                }
                .pickerStyle(.segmented)
                .padding(14)

                if isLoading {
                    Spacer()
                    ProgressView("Loading voice actors...")
                    Spacer()
                } else if filteredEntries.isEmpty {
                    Spacer()
                    KomaStateCard(
                        icon: "person.wave.2",
                        title: "No \(selectedLang == "JAPANESE" ? "Japanese" : "English") Cast Listed",
                        subtitle: "AniList did not return \(selectedLang.lowercased()) voice actor entries for this anime.",
                        accentColor: accentColor
                    )
                    .padding(20)
                    Spacer()
                } else {
                    List(filteredEntries) { entry in
                        let matchingRoles = entry.otherRoles.filter { watchedIds.contains($0.mediaId) }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                PosterImage(urlString: entry.characterImageURL, cornerRadius: 20)
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.characterName)
                                        .font(.subheadline.weight(.bold))
                                    Text("Voiced by \(entry.vaName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                PosterImage(urlString: entry.vaImageURL, cornerRadius: 20)
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())
                            }

                            if let overlap = matchingRoles.first {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.caption2)
                                    Text("Also voices \(overlap.characterName.isEmpty ? "a role" : overlap.characterName) in \(overlap.mediaTitle)")
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(2)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(accentColor)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Who's That VA?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                guard let alId = anilistId else {
                    isLoading = false
                    return
                }
                entries = await VoiceActorCatalogService.shared.fetchCast(anilistId: alId)
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 2. 1-Tap trace.moe Scene & Clip Finder Sheet

struct SceneFinderSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    var onJumpToMatch: ((MediaItem, Int, Double) -> Void)? = nil

    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var previewImage: UIImage? = nil
    @State private var matches: [TraceMoeMatch] = []
    @State private var isSearching = false
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label("Pick Screenshot", systemImage: "photo.on.rectangle")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(store.selectedTheme.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundStyle(.white)
                        }

                        Button {
                            if let pasted = UIPasteboard.general.image {
                                previewImage = pasted
                                runSearch(image: pasted)
                            } else {
                                errorMessage = "No image found in clipboard."
                            }
                        } label: {
                            Label("Paste Clipboard", systemImage: "doc.on.clipboard")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .komaLiquidGlass(.elevatedCard, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }

                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if isSearching {
                        ProgressView("Matching scene on trace.moe...")
                            .padding(.vertical, 24)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    ForEach(matches) { match in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                PosterImage(urlString: match.previewImageURL, cornerRadius: 10)
                                    .frame(width: 96, height: 58)
                                    .clipped()

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(match.title)
                                        .font(.subheadline.weight(.bold))
                                        .lineLimit(2)
                                    Text("Ep. \(match.episode) · \(formatSeconds(match.timestampSeconds)) · \(Int((match.similarity * 100).rounded()))% match")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(match.similarity >= 0.87 ? .green : .orange)
                                }
                                Spacer()
                            }

                            HStack(spacing: 10) {
                                Button {
                                    Task { await addToWatchlist(match) }
                                } label: {
                                    Label("Watchlist", systemImage: "bookmark.fill")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Color.secondary.opacity(0.18), in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    Task { await jumpToEpisode(match) }
                                } label: {
                                    Label("Jump to Ep. \(match.episode)", systemImage: "play.fill")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(store.selectedTheme.accentColor, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                        .komaLiquidGlass(.elevatedCard)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Scene Finder (trace.moe)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        previewImage = img
                        runSearch(image: img)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func runSearch(image: UIImage) {
        guard let jpeg = image.jpegData(compressionQuality: 0.78) else { return }
        isSearching = true
        errorMessage = nil
        matches = []
        Task {
            do {
                matches = try await TraceMoeService.search(imageData: jpeg)
                if matches.isEmpty {
                    errorMessage = "No matching anime scene found."
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isSearching = false
        }
    }

    private func resolveMediaItem(for match: TraceMoeMatch) async -> MediaItem {
        if let existing = store.library.first(where: { $0.anilistId == match.anilistId }) {
            return existing
        }
        if let searched = (try? await store.aniList.search(query: match.title, category: .anime, includeAdult: store.showNSFWContent))?.first {
            return searched
        }
        return MediaItem(
            id: "al-\(match.anilistId)",
            source: .anilist,
            category: .anime,
            anilistId: match.anilistId > 0 ? match.anilistId : nil,
            traktId: nil,
            tmdbId: nil,
            title: match.title,
            subtitle: nil,
            synopsis: "",
            coverURL: match.previewImageURL,
            bannerURL: match.previewImageURL,
            accentHex: nil,
            status: .planning,
            progress: 0,
            totalCount: nil,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: "TV",
            countryOfOrigin: "JP",
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )
    }

    private func addToWatchlist(_ match: TraceMoeMatch) async {
        let item = await resolveMediaItem(for: match)
        store.toggleSaved(item)
        store.showToast("Saved \(match.title)")
    }

    private func jumpToEpisode(_ match: TraceMoeMatch) async {
        let item = await resolveMediaItem(for: match)
        dismiss()
        onJumpToMatch?(item, match.episode, match.timestampSeconds)
    }

    private func formatSeconds(_ s: Double) -> String {
        let total = max(0, Int(s.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - 3. Audio EQ, 4D Haptics & Sleep Timer Detent Sheet

struct AudioEQAndSleepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var sleepTimerOption: KomaSleepTimerOption
    let sleepTimerRemainingText: String?
    let accentColor: Color
    let onSelectSleepTimer: (KomaSleepTimerOption) -> Void

    @State private var prefs = PlayerPreferencesEngine.shared
    @State private var haptics = ImpactHapticsEngine.shared

    private let bandLabels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Audio EQ Preset") {
                    Picker("Preset", selection: $prefs.audioEQPreset) {
                        ForEach(KomaAudioEQPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("10-Band Equalizer (dB)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .bottom, spacing: 4) {
                            ForEach(0..<10, id: \.self) { idx in
                                VStack(spacing: 4) {
                                    Text(String(format: "%+.0f", prefs.eqBands[idx]))
                                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                    GeometryReader { g in
                                        let norm = CGFloat((prefs.eqBands[idx] + 6.0) / 12.0)
                                        ZStack(alignment: .bottom) {
                                            Capsule().fill(Color.secondary.opacity(0.2))
                                            Capsule()
                                                .fill(accentColor)
                                                .frame(height: max(6, g.size.height * min(max(norm, 0.05), 1)))
                                        }
                                    }
                                    .frame(width: 14, height: 64)
                                    .onTapGesture {
                                        let next = prefs.eqBands[idx] >= 6 ? -6 : prefs.eqBands[idx] + 2
                                        prefs.eqBands[idx] = next
                                    }
                                    Text(bandLabels[idx])
                                        .font(.system(size: 8))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Picker("4D Impact Haptics", selection: $haptics.intensity) {
                        ForEach(ImpactHapticsIntensity.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("4D CoreHaptics")
                } footer: {
                    Text(haptics.isHardwareSupported
                         ? "Triggers subtle haptic punches on sudden luminance flashes and impact frames."
                         : "This device does not support CoreHaptics.")
                }

                Section {
                    Picker("Sleep Timer", selection: Binding(
                        get: { sleepTimerOption },
                        set: { onSelectSleepTimer($0) }
                    )) {
                        ForEach(KomaSleepTimerOption.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }

                    if let sleepTimerRemainingText {
                        LabeledContent("Fade & Pause In", value: sleepTimerRemainingText)
                    }
                } header: {
                    Text("Smart Sleep Timer")
                } footer: {
                    Text("Smoothly fades volume and brightness over the final 30 seconds before pausing playback.")
                }
            }
            .navigationTitle("Audio, Haptics & Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 4. OP / ED Song Finder Sheet

struct OPEDSongFinderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let animeTitle: String
    let accentColor: Color

    @State private var songs: [AnimeThemeSong] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Looking up Opening & Ending themes...")
                } else if songs.isEmpty {
                    KomaStateCard(
                        icon: "music.note.list",
                        title: "No Theme Songs Indexed",
                        subtitle: "Could not locate OP/ED entries on AnimeThemes for \"\(animeTitle)\".",
                        accentColor: accentColor
                    )
                    .padding(20)
                } else {
                    List(songs) { song in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(song.kind)
                                    .font(.caption2.weight(.heavy))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(accentColor.opacity(0.2), in: Capsule())
                                    .foregroundStyle(accentColor)
                                Text(song.title)
                                    .font(.subheadline.weight(.bold))
                            }
                            Text(song.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 10) {
                                if let appleURL = song.appleMusicSearchURL {
                                    Link(destination: appleURL) {
                                        Label("Apple Music", systemImage: "music.note")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Color.pink.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.pink)
                                    }
                                }
                                if let spotifyURL = song.spotifySearchURL {
                                    Link(destination: spotifyURL) {
                                        Label("Spotify", systemImage: "waveform")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Color.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("OP & ED Themes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                songs = await AnimeThemesAndFillerService.shared.fetchThemeSongs(animeTitle: animeTitle)
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }
}
