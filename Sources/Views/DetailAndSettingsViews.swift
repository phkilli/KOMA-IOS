import SwiftUI

// MARK: - Media Detail Screen (Apple Music Full-Bleed Glass Style)
struct MediaDetailView: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem

    @State private var status: TrackStatus
    @State private var progress: Int
    @State private var score: Double // 0...100
    @State private var relatedToOpen: MediaItem?
    @State private var showAIAssistant = false

    init(item: MediaItem) {
        self.item = item
        _status = State(initialValue: item.status ?? .planning)
        _progress = State(initialValue: item.progress)
        _score = State(initialValue: Double(item.score))
    }

    var body: some View {
        ZStack {
            AmbientGlassBackground(imageURL: item.coverURL, accentHex: item.accentHex)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    // Full-bleed Header Artwork
                    ZStack(alignment: .bottomLeading) {
                        PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: 28)
                            .frame(height: 290)
                            .frame(maxWidth: .infinity)

                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.55), Color.black.opacity(0.92)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))

                        HStack(alignment: .bottom, spacing: 14) {
                            PosterImage(urlString: item.coverURL, cornerRadius: 14)
                                .frame(width: 92, height: 132)
                                .shadow(radius: 10)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.badgeText)
                                    .font(.system(size: 10, weight: .heavy))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: item.accentHex), in: Capsule())
                                    .foregroundStyle(.white)

                                Text(item.title)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(3)

                                HStack(spacing: 10) {
                                    if let year = item.year {
                                        Text(String(year))
                                    }
                                    if let avg = item.averageScore, avg > 0 {
                                        Label("\(avg)%", systemImage: "star.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                    Text(item.source == .anilist ? "AniList" : "Trakt · TMDB")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        .padding(16)
                    }
                    .padding(.horizontal, 16)

                    // Tracking Controls Glass Card
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("Your Progress")
                                .font(.headline)
                            Spacer()
                            Menu {
                                ForEach(TrackStatus.allCases) { st in
                                    Button(st.displayName(for: item.category)) {
                                        status = st
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: status.icon)
                                    Text(status.displayName(for: item.category))
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                }
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.pink.opacity(0.22), in: Capsule())
                                .foregroundStyle(.pink)
                            }
                        }

                        if item.category != .movie {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.category == .manga ? "Chapters Read" : "Episodes Watched")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("\(progress)" + (item.totalCount.map { " / \($0)" } ?? ""))
                                        .font(.title3.weight(.bold))
                                }
                                Spacer()
                                HStack(spacing: 10) {
                                    Button {
                                        if progress > 0 { progress -= 1 }
                                    } label: {
                                        Image(systemName: "minus")
                                            .frame(width: 38, height: 38)
                                            .background(.ultraThinMaterial, in: Circle())
                                    }
                                    Button {
                                        progress += 1
                                        if let total = item.totalCount, progress >= total {
                                            status = .completed
                                        } else if status == .planning {
                                            status = .current
                                        }
                                    } label: {
                                        Image(systemName: "plus")
                                            .frame(width: 38, height: 38)
                                            .background(Color(hex: item.accentHex), in: Circle())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Rating")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(score > 0 ? String(format: "%.1f / 10", score / 10.0) : "Not rated")
                                    .font(.subheadline.weight(.bold))
                            }
                            Slider(value: $score, in: 0...100, step: 5)
                                .tint(Color(hex: item.accentHex))
                        }

                        Button {
                            Task {
                                await store.saveItemUpdate(
                                    item,
                                    status: status,
                                    progress: progress,
                                    score: Int(score)
                                )
                            }
                        } label: {
                            Text("Save Changes")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color(hex: item.accentHex).gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(18)
                    .liquidGlass(cornerRadius: 24)
                    .padding(.horizontal, 16)

                    if item.category == .anime {
                        SeanimeAnimeSection(item: item)
                            .padding(.horizontal, 16)
                    }

                    if item.category == .manga {
                        SuwayomiMangaSection(item: item)
                            .padding(.horizontal, 16)
                    }

                    // Synopsis & Genres
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Overview")
                            .font(.headline)
                        Text(item.synopsis)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if !item.genres.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(item.genres, id: \.self) { genre in
                                        Text(genre)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(.ultraThinMaterial, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                    .liquidGlass(cornerRadius: 24)
                    .padding(.horizontal, 16)

                    // Relations (Sequels, Prequels, Source Manga/Manhwa/Novels)
                    if !item.relations.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Related & Source")
                                .font(.headline)
                                .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(item.relations) { rel in
                                        Button {
                                            Task {
                                                if let fetched = await store.fetchAniListItem(id: rel.id) {
                                                    relatedToOpen = fetched
                                                }
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                PosterImage(urlString: rel.coverURL, cornerRadius: 14)
                                                    .frame(width: 112, height: 158)
                                                Text(rel.formattedRelation)
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(.pink)
                                                Text(rel.title)
                                                    .font(.caption.weight(.semibold))
                                                    .lineLimit(2)
                                                    .frame(width: 112, alignment: .leading)
                                                    .foregroundStyle(.primary)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 160)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
                } label: {
                    Label("Ask AI", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                }
            }
        }
        .sheet(isPresented: $showAIAssistant) {
            KomaAIAssistantView(focusedItem: item)
                .environmentObject(store)
        }
        .navigationDestination(item: $relatedToOpen) { nextItem in
            MediaDetailView(item: nextItem)
        }
        .onChange(of: store.library.first(where: { $0.id == item.id })?.progress) { _, newProgress in
            if let newProgress {
                progress = newProgress
            }
        }
        .onChange(of: store.library.first(where: { $0.id == item.id })?.status) { _, newStatus in
            if let newStatus {
                status = newStatus
            }
        }
    }
}

// MARK: - Settings Screen (Dark/Light Toggle + Accounts + API Keys)
struct SettingsView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var isTestingAI = false
    @State private var aiTestMessage: String?
    @State private var aiTestSuccess = false
    @State private var isTestingSeanime = false
    @State private var seanimeTestMessage: String?
    @State private var seanimeTestSuccess = false
    @State private var isTestingSuwayomi = false
    @State private var suwayomiTestMessage: String?
    @State private var suwayomiTestSuccess = false
    @State private var showDownloads = false

    var body: some View {
        ZStack {
            AmbientGlassBackground(imageURL: nil, accentHex: "#E84393")

            Form {
                // Appearance Switch
                Section("Appearance") {
                    Picker("Glass Theme", selection: $store.themeMode) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // AniList Connection
                Section("AniList (Anime, Manga, Manhwa, Novels)") {
                    TextField("AniList Client ID", text: $store.aniListClientId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if store.auth.aniListToken != nil {
                        HStack {
                            Label(store.auth.aniListUsername ?? "Connected", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                            Spacer()
                            Button("Sign Out", role: .destructive) {
                                store.auth.logoutAniList()
                                Task { await store.refreshAll() }
                            }
                        }
                    } else {
                        Button {
                            Task { await store.connectAniList() }
                        } label: {
                            Label("Sign in with AniList", systemImage: "person.badge.key.fill")
                                .font(.headline)
                        }
                    }
                }

                // Trakt + TMDB Connection
                Section("Trakt & TMDB (TV Shows & Movies)") {
                    TextField("Trakt Client ID", text: $store.traktClientId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Trakt Client Secret", text: $store.traktClientSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("TMDB API Key (v3)", text: $store.tmdbApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if store.auth.traktToken != nil {
                        HStack {
                            Label(store.auth.traktUsername ?? "Connected", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                            Spacer()
                            Button("Sign Out", role: .destructive) {
                                store.auth.logoutTrakt()
                                Task { await store.refreshAll() }
                            }
                        }
                    } else {
                        Button {
                            Task { await store.connectTrakt() }
                        } label: {
                            Label("Sign in with Trakt", systemImage: "tv.fill")
                                .font(.headline)
                        }
                    }
                }

                if let err = store.auth.authError {
                    Section("Auth Status") {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                // Koma AI Assistant
                Section("Koma AI Assistant") {
                    Picker("Provider", selection: $store.aiProvider) {
                        ForEach(KomaAIProvider.allCases) { prov in
                            Text(prov.rawValue).tag(prov)
                        }
                    }

                    switch store.aiProvider {
                    case .gemini:
                        SecureField("Gemini API Key", text: $store.geminiApiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        HStack {
                            TextField("Model (e.g. gemini-3.8-flash)", text: $store.geminiModel)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            Menu("Presets") {
                                Button("gemini-3.8-flash") { store.geminiModel = "gemini-3.8-flash" }
                                Button("gemini-4-hydrogen") { store.geminiModel = "gemini-4-hydrogen" }
                                Button("gemini-3.5-flash-lite") { store.geminiModel = "gemini-3.5-flash-lite" }
                            }
                            .font(.caption.weight(.semibold))
                        }

                        Picker("Thinking Level", selection: $store.geminiThinkingLevel) {
                            ForEach(KomaAIThinkingLevel.allCases) { level in
                                Text(level.displayName).tag(level)
                            }
                        }
                        .pickerStyle(.segmented)

                    case .openAICompatible:
                        TextField("Base URL (e.g. http://100.x.y.z:11434)", text: $store.openAIBaseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        SecureField("API Key (Optional)", text: $store.openAIAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("Model Name", text: $store.openAIModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                    case .appleOnDevice:
                        Text("Uses Apple Foundation Models on iOS 26+ when available on your device.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Spoiler Shield by Default", isOn: $store.aiSpoilerShieldDefault)

                    Button {
                        Task {
                            isTestingAI = true
                            aiTestMessage = nil
                            do {
                                let reply = try await store.testAIConnection()
                                aiTestSuccess = true
                                aiTestMessage = "Connected: \(reply)"
                            } catch {
                                aiTestSuccess = false
                                aiTestMessage = error.localizedDescription
                            }
                            isTestingAI = false
                        }
                    } label: {
                        HStack {
                            Label("Test AI Connection", systemImage: "sparkles")
                            Spacer()
                            if isTestingAI {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!store.aiConfig.isConfigured || isTestingAI)

                    if let aiTestMessage {
                        Text(aiTestMessage)
                            .font(.caption)
                            .foregroundStyle(aiTestSuccess ? .green : .red)
                    }
                }

                // Seanime Server
                Section("Seanime Server (Anime Streaming)") {
                    TextField("Server URL (e.g. http://100.x.y.z:43211)", text: $store.seanimeServerURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Password / Auth Token (Optional)", text: $store.seanimeAuthToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Toggle("Prefer Dubbed Audio", isOn: $store.seanimePreferDub)

                    Picker("Default Anime Player", selection: $store.defaultAnimePlayer) {
                        ForEach(AnimePlayerPreference.allCases) { pref in
                            Text(pref.rawValue).tag(pref)
                        }
                    }

                    if !store.seanimeProviders.isEmpty {
                        Picker("Default Provider", selection: $store.seanimeDefaultProvider) {
                            ForEach(store.seanimeProviders) { prov in
                                Text(prov.supportsDubAudio ? "\(prov.name) · DUB" : prov.name)
                                    .tag(prov.id)
                            }
                        }
                    }

                    Button {
                        Task {
                            isTestingSeanime = true
                            seanimeTestMessage = nil
                            do {
                                let res = try await store.testSeanimeConnection()
                                seanimeTestSuccess = true
                                seanimeTestMessage = "Connected to Seanime v\(res.status.version) · \(res.providers.count) providers"
                            } catch {
                                seanimeTestSuccess = false
                                seanimeTestMessage = error.localizedDescription
                            }
                            isTestingSeanime = false
                        }
                    } label: {
                        HStack {
                            Label("Test Seanime Connection", systemImage: "play.tv")
                            Spacer()
                            if isTestingSeanime {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!store.seanimeConfig.isConfigured || isTestingSeanime)

                    if let seanimeTestMessage {
                        Text(seanimeTestMessage)
                            .font(.caption)
                            .foregroundStyle(seanimeTestSuccess ? .green : .red)
                    }
                }

                // Suwayomi Server
                Section("Suwayomi Server (Reader & Downloads)") {
                    TextField("Server URL (e.g. http://100.x.y.z:4567)", text: $store.suwayomiServerURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("Username (Optional)", text: $store.suwayomiUsername)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Password (Optional)", text: $store.suwayomiPassword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task {
                            isTestingSuwayomi = true
                            suwayomiTestMessage = nil
                            do {
                                let info = try await store.testSuwayomiConnection()
                                suwayomiTestSuccess = true
                                suwayomiTestMessage = "Connected to \(info.name) v\(info.version)"
                            } catch {
                                suwayomiTestSuccess = false
                                suwayomiTestMessage = error.localizedDescription
                            }
                            isTestingSuwayomi = false
                        }
                    } label: {
                        HStack {
                            Label("Test Suwayomi Connection", systemImage: "antenna.radiowaves.left.and.right")
                            Spacer()
                            if isTestingSuwayomi {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!store.suwayomiConfig.isConfigured || isTestingSuwayomi)

                    if let suwayomiTestMessage {
                        Text(suwayomiTestMessage)
                            .font(.caption)
                            .foregroundStyle(suwayomiTestSuccess ? .green : .red)
                    }

                    Button {
                        showDownloads = true
                    } label: {
                        HStack {
                            Label("Offline Downloads", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            Text("\(store.offlineChapters.downloadedChapters.count) ch · \(store.offlineChapters.formattedTotalSize)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Redirect URIs (For Developer Dashboards)") {
                    LabeledContent("AniList", value: AppConfig.aniListRedirectURI)
                    LabeledContent("Trakt", value: AppConfig.traktRedirectURI)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsSheet()
                .environmentObject(store)
        }
    }
}

// MARK: - Seanime Anime Streaming Section
private struct SeanimeAnimeSection: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem

    @State private var selectedProvider: String = ""
    @State private var isDub: Bool = false
    @State private var episodes: [SeanimeEpisode] = []
    @State private var richMetadata: [Int: RichEpisodeMetadata] = [:]
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var episodeSearch = ""
    @State private var selectedRangeIndex = 0
    @State private var sortDescending = false
    @State private var blurUnwatchedThumbnails = false
    @State private var playerContext: AnimePlayerLaunchContext?
    @State private var askEpisodeNumber: Int?
    @State private var showPlayerPicker = false

    private var currentProgress: Int {
        store.library.first(where: { $0.id == item.id })?.progress ?? item.progress
    }

    private var nextEpisodeNumber: Int {
        let target = currentProgress + 1
        if episodes.contains(where: { $0.number == target }) {
            return target
        }
        return episodes.first?.number ?? max(1, target)
    }

    private var activeProviderName: String {
        store.seanimeProviders.first(where: { $0.id == selectedProvider })?.name ?? selectedProvider
    }

    private var episodeRanges: [(label: String, range: ClosedRange<Int>)] {
        let maxNum = episodes.map(\.number).max() ?? 0
        guard maxNum > 24 else { return [] }
        var ranges: [(String, ClosedRange<Int>)] = []
        var start = 1
        while start <= maxNum {
            let end = min(start + 24, maxNum)
            ranges.append(("\(start)–\(end)", start...end))
            start += 25
        }
        return ranges
    }

    private var filteredEpisodes: [SeanimeEpisode] {
        var list = episodes
        let trimmed = episodeSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            list = list.filter { ep in
                let richTitle = richMetadata[ep.number]?.title ?? ep.title ?? ""
                return String(ep.number).contains(trimmed)
                    || richTitle.localizedCaseInsensitiveContains(trimmed)
            }
        } else if !episodeRanges.isEmpty, episodeRanges.indices.contains(selectedRangeIndex) {
            let r = episodeRanges[selectedRangeIndex].range
            list = list.filter { r.contains($0.number) }
        }
        return sortDescending ? list.sorted { $0.number > $1.number } : list.sorted { $0.number < $1.number }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch & Episodes")
                        .font(.headline)
                    if !selectedProvider.isEmpty {
                        Text("Seanime · \(activeProviderName) (\(isDub ? "Dub" : "Sub"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if store.seanimeConfig.isConfigured {
                    Button {
                        isDub.toggle()
                        episodes = []
                        Task { await loadEpisodes() }
                    } label: {
                        Text(isDub ? "DUB" : "SUB")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                isDub
                                    ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                    : AnyShapeStyle(.ultraThinMaterial),
                                in: Capsule()
                            )
                            .foregroundStyle(isDub ? .white : .primary)
                    }
                    .buttonStyle(.plain)

                    if !store.seanimeProviders.isEmpty {
                        Menu {
                            ForEach(store.seanimeProviders) { prov in
                                Button {
                                    selectedProvider = prov.id
                                    episodes = []
                                    Task { await loadEpisodes() }
                                } label: {
                                    Label(
                                        prov.supportsDubAudio ? "\(prov.name) (DUB)" : prov.name,
                                        systemImage: selectedProvider == prov.id ? "checkmark" : "play.rectangle"
                                    )
                                }
                            }
                        } label: {
                            Image(systemName: "server.rack")
                                .font(.caption.weight(.bold))
                                .frame(width: 28, height: 28)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                    }

                    Button {
                        Task { await loadEpisodes() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .disabled(isLoading)
                }
            }

            if store.seanimeConfig.isConfigured && item.anilistId != nil {
                Button {
                    launchPlayer(episodeNumber: nextEpisodeNumber)
                } label: {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Watch Ep. \(nextEpisodeNumber)")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading episodes from Seanime...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if !store.seanimeConfig.isConfigured {
                Text("Configure your Seanime server in Settings to stream episodes directly in Koma.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let errorMessage, episodes.isEmpty {
                Text("Couldn't reach Seanime or load episodes: \(errorMessage)")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !episodes.isEmpty {
                // Search, Sort & Spoiler-Blur Controls
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Filter episodes...", text: $episodeSearch)
                            .font(.caption)
                            .textFieldStyle(.plain)
                        if !episodeSearch.isEmpty {
                            Button { episodeSearch = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            blurUnwatchedThumbnails.toggle()
                        }
                    } label: {
                        Image(systemName: blurUnwatchedThumbnails ? "eye.slash.fill" : "eye.fill")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(blurUnwatchedThumbnails ? store.selectedTheme.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Circle())
                            .foregroundStyle(blurUnwatchedThumbnails ? store.selectedTheme.accentColor : .primary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortDescending.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(Color.primary.opacity(0.06), in: Circle())
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

                if !episodeRanges.isEmpty && episodeSearch.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(episodeRanges.indices, id: \.self) { idx in
                                let active = selectedRangeIndex == idx
                                Button {
                                    selectedRangeIndex = idx
                                } label: {
                                    Text(episodeRanges[idx].label)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            active
                                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                                : AnyShapeStyle(Color.primary.opacity(0.07)),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                LazyVStack(spacing: 10) {
                    ForEach(filteredEpisodes) { ep in
                        episodeRow(ep)
                    }
                }
            }
        }
        .padding(18)
        .liquidGlass(cornerRadius: 24)
        .task(id: item.id) {
            isDub = store.seanimePreferDub
            await store.loadSeanimeProvidersIfNeeded()
            if selectedProvider.isEmpty {
                selectedProvider = store.seanimeDefaultProvider
            }
            if store.seanimeConfig.isConfigured && !selectedProvider.isEmpty && episodes.isEmpty {
                await loadEpisodes()
            }
        }
        .fullScreenCover(item: $playerContext) { ctx in
            AnimePlayerView(context: ctx)
                .environmentObject(store)
        }
        .confirmationDialog("Choose Player", isPresented: $showPlayerPicker, titleVisibility: .visible) {
            let ep = askEpisodeNumber ?? nextEpisodeNumber
            Button("Koma Player (Built-in)") {
                openInternalPlayer(episodeNumber: ep)
            }
            if ExternalPlayerLauncher.isInstalled(.vlc) {
                Button("VLC") {
                    Task { await openExternal(.vlc, episodeNumber: ep) }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.infuse) {
                Button("Infuse") {
                    Task { await openExternal(.infuse, episodeNumber: ep) }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.outplayer) {
                Button("Outplayer") {
                    Task { await openExternal(.outplayer, episodeNumber: ep) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func episodeRow(_ ep: SeanimeEpisode) -> some View {
        let watched = ep.number <= currentProgress
        let rich = richMetadata[ep.number]
        let thumbURL = rich?.thumbnailURL ?? ep.image ?? item.bannerURL ?? item.coverURL
        let epTitle = (rich?.title?.isEmpty == false ? rich?.title : ep.title) ?? "Episode \(ep.number)"
        let shouldBlur = blurUnwatchedThumbnails && !watched

        return HStack(spacing: 12) {
            Button {
                launchPlayer(episodeNumber: ep.number)
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomLeading) {
                        PosterImage(urlString: thumbURL, cornerRadius: 10)
                            .frame(width: 112, height: 64)
                            .blur(radius: shouldBlur ? 8 : 0)
                            .clipped()

                        Text("E\(ep.number)")
                            .font(.system(size: 10, weight: .heavy).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(5)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(epTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(watched ? .secondary : .primary)
                                .lineLimit(2)
                            if watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 6) {
                            if let mins = rich?.runtimeMinutes, mins > 0 {
                                Text("\(mins)m")
                            }
                            if let air = rich?.airDate, !air.isEmpty {
                                Text(air)
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    openInternalPlayer(episodeNumber: ep.number)
                } label: {
                    Label("Play in Koma Player", systemImage: "play.rectangle.fill")
                }
                Button {
                    Task { await openExternal(.vlc, episodeNumber: ep.number) }
                } label: {
                    Label("Open in VLC", systemImage: "play.circle")
                }
                Button {
                    Task { await openExternal(.infuse, episodeNumber: ep.number) }
                } label: {
                    Label("Open in Infuse", systemImage: "film")
                }
                Button {
                    Task { await openExternal(.outplayer, episodeNumber: ep.number) }
                } label: {
                    Label("Open in Outplayer", systemImage: "play.tv")
                }
                Divider()
                Button {
                    Task {
                        let prov = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
                        await store.copyAnimeStreamURL(
                            item: item,
                            episodeNumber: ep.number,
                            preferredProvider: prov,
                            dub: isDub
                        )
                    }
                } label: {
                    Label("Copy Stream URL", systemImage: "doc.on.doc")
                }
                Button {
                    Task { await store.completeAnimeEpisode(item: item, episodeNumber: ep.number) }
                } label: {
                    Label("Mark Watched", systemImage: "checkmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func launchPlayer(episodeNumber: Int) {
        switch store.defaultAnimePlayer {
        case .koma:
            openInternalPlayer(episodeNumber: episodeNumber)
        case .vlc, .infuse, .outplayer:
            let target = store.defaultAnimePlayer
            Task { await openExternal(target, episodeNumber: episodeNumber) }
        case .ask:
            askEpisodeNumber = episodeNumber
            showPlayerPicker = true
        }
    }

    private func openInternalPlayer(episodeNumber: Int) {
        let provider = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        let epList = episodes.isEmpty
            ? [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)]
            : episodes

        playerContext = AnimePlayerLaunchContext(
            item: item,
            episodes: epList,
            initialEpisodeNumber: episodeNumber,
            initialProvider: provider,
            initialDub: isDub,
            providers: store.seanimeProviders
        )
    }

    private func openExternal(_ target: AnimePlayerPreference, episodeNumber: Int) async {
        let provider = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        await store.launchExternalAnimePlayer(
            item: item,
            episodeNumber: episodeNumber,
            preferredProvider: provider,
            dub: isDub,
            player: target
        )
    }

    private func loadEpisodes() async {
        guard store.seanimeConfig.isConfigured,
              let mediaId = item.anilistId else { return }
        await store.loadSeanimeProvidersIfNeeded()
        if selectedProvider.isEmpty {
            selectedProvider = store.seanimeDefaultProvider
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let metaTask = EpisodeMetadataService.shared.fetchMetadata(anilistId: mediaId)

        do {
            let result = try await store.seanime.fetchEpisodesWithFallback(
                config: store.seanimeConfig,
                anilistId: mediaId,
                preferredProvider: selectedProvider,
                allProviders: store.seanimeProviders,
                dub: isDub
            )
            episodes = result.episodes
            if selectedProvider != result.providerId {
                selectedProvider = result.providerId
            }
        } catch {
            episodes = []
            errorMessage = error.localizedDescription
        }

        richMetadata = await metaTask
    }
}

// MARK: - Suwayomi Reader & Chapters Section
private struct SuwayomiMangaSection: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem

    @State private var matchedManga: SuwayomiManga?
    @State private var chapters: [SuwayomiChapter] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sortDescending = true
    @State private var selectedRangeIndex = 0
    @State private var showMatchPicker = false
    @State private var readerContext: ReaderLaunchContext?

    private var chapterRanges: [(label: String, slice: ArraySlice<SuwayomiChapter>)] {
        let sorted = sortDescending ? effectiveChaptersDescending : ascendingChapters
        guard sorted.count > 30 else { return [] }
        var ranges: [(String, ArraySlice<SuwayomiChapter>)] = []
        var idx = 0
        while idx < sorted.count {
            let end = min(idx + 30, sorted.count)
            let slice = sorted[idx..<end]
            let firstNum = slice.first?.formattedChapterNumber ?? ""
            let lastNum = slice.last?.formattedChapterNumber ?? ""
            ranges.append(("\(firstNum)–\(lastNum)", slice))
            idx += 30
        }
        return ranges
    }

    private var displayedChapters: [SuwayomiChapter] {
        let sorted = sortDescending ? effectiveChaptersDescending : ascendingChapters
        if !chapterRanges.isEmpty, chapterRanges.indices.contains(selectedRangeIndex) {
            return Array(chapterRanges[selectedRangeIndex].slice)
        }
        return sorted
    }

    private var offlineRecords: [DownloadedChapterRecord] {
        store.offlineChapters.chapters(for: item.id)
    }

    private var effectiveChaptersDescending: [SuwayomiChapter] {
        if !chapters.isEmpty {
            return chapters
        }
        return offlineRecords.map { $0.asSuwayomiChapter }
    }

    private var ascendingChapters: [SuwayomiChapter] {
        effectiveChaptersDescending.sorted {
            if $0.chapterNumber != $1.chapterNumber {
                return $0.chapterNumber < $1.chapterNumber
            }
            return $0.id < $1.id
        }
    }

    private var nextChapterToRead: SuwayomiChapter? {
        let currentProg = store.library.first(where: { $0.id == item.id })?.progress ?? item.progress
        let unread = ascendingChapters.first { $0.chapterNumber > Double(currentProg) && !$0.isRead }
        return unread ?? ascendingChapters.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reader & Chapters")
                        .font(.headline)
                    if let matchedManga {
                        Text("\(matchedManga.title)\(matchedManga.sourceName.map { " · \($0)" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if !offlineRecords.isEmpty {
                        Text("\(offlineRecords.count) chapter(s) downloaded offline")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                Spacer()

                if store.suwayomiConfig.isConfigured {
                    Button("Match") {
                        showMatchPicker = true
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())

                    Button {
                        Task { await loadChapters(refreshOnline: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .disabled(isLoading)
                }
            }

            if let nextCh = nextChapterToRead {
                Button {
                    openChapter(nextCh)
                } label: {
                    HStack {
                        Image(systemName: "book.fill")
                        Text("Read Ch. \(nextCh.formattedChapterNumber)")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading chapters from Suwayomi...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if !store.suwayomiConfig.isConfigured && offlineRecords.isEmpty {
                Text("Configure your Suwayomi server in Settings to read and download chapters.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let errorMessage, effectiveChaptersDescending.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    if store.suwayomiConfig.isConfigured {
                        Button("Search Suwayomi Manually") {
                            showMatchPicker = true
                        }
                        .font(.caption.weight(.bold))
                    }
                }
            }

            if !effectiveChaptersDescending.isEmpty {
                HStack {
                    Text("\(effectiveChaptersDescending.count) Chapters")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortDescending.toggle()
                            selectedRangeIndex = 0
                        }
                    } label: {
                        Label(sortDescending ? "Newest" : "Oldest", systemImage: "arrow.up.arrow.down")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if !chapterRanges.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(chapterRanges.indices, id: \.self) { idx in
                                let active = selectedRangeIndex == idx
                                Button {
                                    selectedRangeIndex = idx
                                } label: {
                                    Text(chapterRanges[idx].label)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            active
                                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                                : AnyShapeStyle(Color.primary.opacity(0.07)),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                LazyVStack(spacing: 8) {
                    ForEach(displayedChapters) { ch in
                        chapterRow(ch)
                    }
                }
            }
        }
        .padding(18)
        .liquidGlass(cornerRadius: 24)
        .task(id: item.id) {
            if store.suwayomiConfig.isConfigured && chapters.isEmpty {
                await loadChapters(refreshOnline: false)
            }
        }
        .sheet(isPresented: $showMatchPicker) {
            SuwayomiMatchPickerSheet(
                initialQuery: item.title,
                onSelect: { selected in
                    store.saveSuwayomiMangaId(selected.id, for: item.id)
                    matchedManga = selected
                    Task { await loadChapters(refreshOnline: false) }
                }
            )
            .environmentObject(store)
        }
        .fullScreenCover(item: $readerContext) { ctx in
            MangaReaderView(context: ctx)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private func chapterRow(_ ch: SuwayomiChapter) -> some View {
        let isOffline = store.offlineChapters.isDownloaded(suwayomiChapterId: ch.id)
        let dlProgress = store.offlineChapters.activeDownloads[ch.id]

        HStack(spacing: 12) {
            Button {
                openChapter(ch)
            } label: {
                HStack(spacing: 10) {
                    Text(ch.formattedChapterNumber)
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .frame(minWidth: 38)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            ch.isRead
                                ? Color.primary.opacity(0.06)
                                : store.selectedTheme.accentColor.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .foregroundStyle(ch.isRead ? Color.secondary : store.selectedTheme.accentColor)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ch.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ch.isRead ? .secondary : .primary)
                                .lineLimit(1)
                            if ch.isRead {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 6) {
                            if let scan = ch.scanlator, !scan.isEmpty {
                                Text(scan)
                            }
                            if ch.pageCount > 0 {
                                Text("· \(ch.pageCount)p")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let dlProgress {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: dlProgress.fraction)
                        .stroke(store.selectedTheme.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 24, height: 24)
            } else if isOffline {
                Image(systemName: "checkmark.icloud.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
                    .contextMenu {
                        if let rec = store.offlineChapters.record(for: ch.id) {
                            Button("Delete Offline Chapter", role: .destructive) {
                                store.offlineChapters.deleteChapter(recordId: rec.id)
                            }
                        }
                    }
            } else if store.suwayomiConfig.isConfigured {
                Button {
                    Task {
                        await store.downloadChapter(item: item, suwayomiMangaId: ch.mangaId, chapter: ch)
                    }
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.subheadline)
                        .foregroundStyle(store.selectedTheme.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu {
            Button {
                openChapter(ch)
            } label: {
                Label("Read Chapter", systemImage: "book.fill")
            }
            if !isOffline && store.suwayomiConfig.isConfigured {
                Button {
                    Task {
                        await store.downloadChapter(item: item, suwayomiMangaId: ch.mangaId, chapter: ch)
                    }
                } label: {
                    Label("Download Offline", systemImage: "arrow.down.circle")
                }
            }
            if isOffline, let rec = store.offlineChapters.record(for: ch.id) {
                Button("Delete Offline Chapter", role: .destructive) {
                    store.offlineChapters.deleteChapter(recordId: rec.id)
                }
            }
        }
    }

    private func openChapter(_ chapter: SuwayomiChapter) {
        let asc = ascendingChapters
        let idx = asc.firstIndex(where: { $0.id == chapter.id }) ?? 0
        readerContext = ReaderLaunchContext(
            item: item,
            chapters: asc,
            initialIndex: idx
        )
    }

    private func loadChapters(refreshOnline: Bool) async {
        guard store.suwayomiConfig.isConfigured else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let mangaId: Int
            if let savedId = store.suwayomiMangaId(for: item.id) {
                mangaId = savedId
            } else {
                let matches = try await store.searchSuwayomiManga(query: item.title)
                guard let best = matches.first else {
                    errorMessage = "No match found in Suwayomi for \"\(item.title)\"."
                    return
                }
                matchedManga = best
                mangaId = best.id
                store.saveSuwayomiMangaId(best.id, for: item.id)
            }

            let fetched = try await store.suwayomi.fetchChapters(
                config: store.suwayomiConfig,
                mangaId: mangaId,
                refreshOnline: refreshOnline
            )
            chapters = fetched
            if fetched.isEmpty {
                errorMessage = "Matched manga has 0 chapters in Suwayomi."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SuwayomiMatchPickerSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var results: [SuwayomiManga] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    let onSelect: (SuwayomiManga) -> Void

    init(initialQuery: String, onSelect: @escaping (SuwayomiManga) -> Void) {
        _query = State(initialValue: initialQuery)
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Search Suwayomi...", text: $query)
                            .submitLabel(.search)
                            .onSubmit { Task { await runSearch() } }
                        Button("Search") {
                            Task { await runSearch() }
                        }
                        .fontWeight(.semibold)
                    }
                }

                if isSearching {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Searching Suwayomi...")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else {
                    Section("Matches (\(results.count))") {
                        ForEach(results) { manga in
                            Button {
                                onSelect(manga)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    PosterImage(urlString: manga.thumbnailUrl, cornerRadius: 8)
                                        .frame(width: 40, height: 56)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(manga.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        HStack(spacing: 6) {
                                            if let src = manga.sourceName {
                                                Text(src)
                                            }
                                            if let count = manga.chaptersCount {
                                                Text("· \(count) ch")
                                            }
                                            if manga.inLibrary {
                                                Text("· In Library")
                                                    .foregroundStyle(.green)
                                            }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Match Suwayomi Manga")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await runSearch()
            }
        }
    }

    private func runSearch() async {
        isSearching = true
        errorMessage = nil
        do {
            results = try await store.searchSuwayomiManga(query: query)
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}
