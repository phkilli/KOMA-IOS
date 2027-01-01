import SwiftUI
import UniformTypeIdentifiers

// MARK: - Multi-Layer Searchable Settings Root (All 10 Dedicated Sub-Pages + Health Inspector + .komabackup)

struct MultiLayerSettingsView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var showLegacyFullSettings = false
    @State private var showWhatsNew = false

    private struct SettingsCategoryRow: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let keywords: String
    }

    private var categories: [SettingsCategoryRow] {
        [
            SettingsCategoryRow(
                id: "accounts",
                title: "Account & Trackers",
                subtitle: "AniList, Trakt & TMDB",
                icon: "person.crop.circle.fill",
                tint: .blue,
                keywords: "anilist trakt tmdb oauth token account tracker login cloud vault"
            ),
            SettingsCategoryRow(
                id: "sources",
                title: "Sources & Servers",
                subtitle: "Add-ons, servers & Windows PC",
                icon: "server.rack",
                tint: .green,
                keywords: "komajs repo seanime suwayomi flaresolverr tailscale server health ping override remap pc bridge"
            ),
            SettingsCategoryRow(
                id: "player",
                title: "Anime Player",
                subtitle: "Picture, auto-skip & sound",
                icon: "play.tv.fill",
                tint: .cyan,
                keywords: "anime4k metal upscaler ambient glow aniskip skip haptics eq night mode sleep timer subtitle filler"
            ),
            SettingsCategoryRow(
                id: "reader",
                title: "Manga Reader",
                subtitle: "Pages, scrolling & tools",
                icon: "book.pages.fill",
                tint: .purple,
                keywords: "manga manhwa webtoon oled eink moire guided view translate gaze scroll airpods tap zones scrapbook"
            ),
            SettingsCategoryRow(
                id: "lan",
                title: "Watch Party & Sync",
                subtitle: "Nearby devices & watch together",
                icon: "antenna.radiowaves.left.and.right",
                tint: .indigo,
                keywords: "watch party lan sync bonjour handoff profile mirror local network"
            ),
            SettingsCategoryRow(
                id: "ai",
                title: "Koma AI",
                subtitle: "Models, fallback & personas",
                icon: "sparkles",
                tint: .pink,
                keywords: "ai llm gemini openai kobold ollama apple intelligence fallback persona spoiler lore concierge"
            ),
            SettingsCategoryRow(
                id: "privacy",
                title: "Privacy & Security",
                subtitle: "Face ID lock, private vault & incognito",
                icon: "lock.shield.fill",
                tint: .orange,
                keywords: "face id biometric lock vault incognito blur nsfw hidden"
            ),
            SettingsCategoryRow(
                id: "downloads",
                title: "Downloads & Storage",
                subtitle: "Offline packs & space",
                icon: "externaldrive.fill",
                tint: .teal,
                keywords: "downloads background cache commute pack delete wifi radar storage cleaner"
            ),
            SettingsCategoryRow(
                id: "backup",
                title: "Backup & Restore",
                subtitle: "Cloud sync & backup files",
                icon: "arrow.up.arrow.down.circle.fill",
                tint: .mint,
                keywords: "backup restore komabackup cloud vault export import gist json"
            ),
            SettingsCategoryRow(
                id: "about",
                title: "Appearance & About",
                subtitle: KomaAppVersionInfo.cleanVersionLabel,
                icon: "paintbrush.fill",
                tint: store.selectedTheme.accentColor,
                keywords: "theme dark light glass accent icon version build commit changelog what's new"
            )
        ]
    }

    private var filteredCategories: [SettingsCategoryRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return categories }
        return categories.filter {
            $0.title.lowercased().contains(q)
                || $0.subtitle.lowercased().contains(q)
                || $0.keywords.contains(q)
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Koma")
                            .font(.title3.weight(.black))
                        Text(KomaAppVersionInfo.cleanVersionLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showWhatsNew = true
                    } label: {
                        Text("What's New")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(store.selectedTheme.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(store.selectedTheme.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }

            Section("Preferences") {
                ForEach(filteredCategories) { cat in
                    NavigationLink {
                        destinationView(for: cat.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: cat.icon)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(cat.tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(cat.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(cat.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search settings...")
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewV2Sheet(accentColor: store.selectedTheme.accentColor)
        }
    }

    @ViewBuilder
    private func destinationView(for id: String) -> some View {
        switch id {
        case "accounts":
            LegacySettingsBridgeView(title: "Account & Trackers")
        case "sources":
            SourcesAndHealthInspectorPage()
        case "player":
            PlayerAndAudioSettingsPage()
        case "reader":
            MangaReaderSettingsPage()
        case "lan":
            WatchPartyAndLANSettingsPage()
        case "ai":
            KomaAIHubSettingsPage()
        case "privacy":
            PrivacyAndVaultSettingsPage()
        case "downloads":
            DownloadsAndCacheSettingsPage()
        case "backup":
            BackupVaultSettingsPage()
        default:
            AppearanceAndAboutSettingsPage(showWhatsNew: $showWhatsNew)
        }
    }
}

// MARK: - Sub-Page (a): Account & Cloud Sync

private struct LegacySettingsBridgeView: View {
    @EnvironmentObject var store: KomaStore
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            KomaSignInAndSyncCard()
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)
            LegacySettingsFormContent()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page (b): Sources, Servers & Live Health Inspector

private struct SourcesAndHealthInspectorPage: View {
    @EnvironmentObject var store: KomaStore
    @AppStorage("koma_flaresolverr_url") private var flareSolverrURL = ""
    @State private var results: [EndpointHealthResult] = []
    @State private var isChecking = false
    @State private var showRawLog = false
    @State private var testLogText = ""
    @State private var showServerConfig = false
    @State private var showPCBridgeBrowser = false
    @State private var pcBridge = KomaPCBridgeService.shared

    struct EndpointHealthResult: Identifiable {
        let id = UUID()
        let name: String
        let url: String
        let status: HealthStatus
        let latencyMs: Int
        let httpCode: Int?
        let detail: String
    }

    enum HealthStatus {
        case healthy, warning, down

        var color: Color {
            switch self {
            case .healthy: return .green
            case .warning: return .orange
            case .down: return .red
            }
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Where to Load Shows From", selection: $store.sourceMode) {
                    ForEach(KomaSourceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                HStack(spacing: 8) {
                    TextField("Anti-Block Helper (optional)", text: $flareSolverrURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    KomaInfoBubble(KomaHelpTopics.antiBlockHelper)
                }
                Button("Manage Servers & Add-On Sources") {
                    showServerConfig = true
                }
                NavigationLink {
                    DirectRepoSettingsView()
                        .environmentObject(store)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .foregroundStyle(store.selectedTheme.accentColor)
                        Text("Add-On Sources & Repos")
                            .fontWeight(.semibold)
                        Spacer()
                        Text("\(store.directRepos.repos.count) repos")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                KomaInfoSectionHeader(title: "Where to Load Shows From", info: KomaHelpTopics.whereToLoadShows)
            }

            Section {
                Toggle("Auto-Use PC on Home Wi-Fi", isOn: $pcBridge.autoUsePCOnHomeWiFi)

                ForEach(pcBridge.discoveredPeers) { peer in
                    let isActive = pcBridge.activeBaseURL == peer.baseURL
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(isActive && pcBridge.isBridgeReachable ? Color.green : store.selectedTheme.accentColor)
                            .frame(width: 34, height: 34)
                            .background((isActive && pcBridge.isBridgeReachable ? Color.green : store.selectedTheme.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Found on Wi-Fi: \(peer.name)")
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text("\(peer.host):\(String(peer.port))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if isActive && pcBridge.isBridgeReachable {
                                    if let ms = pcBridge.lastHealthLatencyMs {
                                        Text("· Online (\(ms)ms)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                    } else {
                                        Text("· Online")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            if isActive && !pcBridge.isBridgeReachable,
                               let err = pcBridge.lastHealthError, !err.isEmpty {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .lineLimit(2)
                            }
                        }

                        Spacer()

                        Button(isActive && pcBridge.isBridgeReachable ? "Connected" : "Connect") {
                            Task {
                                let ok = await pcBridge.connectToDiscoveredPeer(peer)
                                store.showToast(ok ? "Connected to \(peer.name)" : (pcBridge.lastHealthError ?? "Could not reach \(peer.name)"))
                                await runHealthDiagnostics()
                            }
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            (isActive && pcBridge.isBridgeReachable ? Color.green : store.selectedTheme.accentColor).opacity(0.18),
                            in: Capsule()
                        )
                        .foregroundStyle(isActive && pcBridge.isBridgeReachable ? .green : store.selectedTheme.accentColor)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }

                TextField("PC Address on Wi-Fi (e.g. 192.168.1.100)", text: $pcBridge.manualBridgeURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("PIN")
                        .foregroundStyle(.secondary)
                    Spacer()
                    SecureField("Optional", text: $pcBridge.bridgePIN)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                Button {
                    showPCBridgeBrowser = true
                } label: {
                    Label("Browse PC Library & Sources", systemImage: "desktopcomputer")
                        .fontWeight(.semibold)
                }
            } header: {
                KomaInfoSectionHeader(title: "Connect to Koma on Your PC", info: KomaHelpTopics.connectPC)
            }

            Section {
                Button {
                    Task { await runHealthDiagnostics() }
                } label: {
                    HStack {
                        Label(isChecking ? "Checking..." : "Run Health Check", systemImage: "stethoscope")
                            .fontWeight(.semibold)
                        Spacer()
                        if isChecking { ProgressView() }
                    }
                }
                .disabled(isChecking)

                ForEach(results) { res in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(res.status.color)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(res.name)
                                .font(.subheadline.weight(.semibold))
                            Text(res.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(res.latencyMs) ms")
                                .font(.caption.weight(.bold).monospacedDigit())
                            if let code = res.httpCode {
                                Text("HTTP \(code)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !testLogText.isEmpty {
                    DisclosureGroup("Diagnostic Log", isExpanded: $showRawLog) {
                        Text(testLogText)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            } header: {
                KomaInfoSectionHeader(title: "Server Health Check", info: KomaHelpTopics.serverHealthCheck)
            }

            Section("Title Remappings (\(KomaUserVaultStore.shared.titleOverrides.count))") {
                if KomaUserVaultStore.shared.titleOverrides.isEmpty {
                    Text("No custom title remappings yet. Tap Remap on any detail page to set one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(KomaUserVaultStore.shared.titleOverrides.values)) { ov in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ov.anilistTitle).font(.subheadline.weight(.semibold))
                                Text("Mapped → \"\(ov.customSearchTitle)\"").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                KomaUserVaultStore.shared.removeTitleOverride(anilistId: ov.anilistId)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .navigationTitle("Sources & Servers")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showServerConfig) {
            NavigationStack {
                LegacySettingsFormContent()
                    .navigationTitle("Servers & Add-Ons")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showServerConfig = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showPCBridgeBrowser) {
            PCBridgeBrowserSheet().environmentObject(store)
        }
        .task {
            if results.isEmpty {
                await runHealthDiagnostics()
            }
        }
    }

    private func runHealthDiagnostics() async {
        isChecking = true
        defer { isChecking = false }

        var targets: [(String, String)] = []
        if store.seanimeConfig.isConfigured {
            targets.append(("Seanime Server", store.seanimeServerURL))
        }
        if store.suwayomiConfig.isConfigured {
            targets.append(("Suwayomi Server", store.suwayomiServerURL))
        }
        let hasConfiguredPCBridge = !pcBridge.manualBridgeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pcBridge.resolvedBridgeBaseURL != nil
        if !flareSolverrURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targets.append(("FlareSolverr", flareSolverrURL))
        }
        if let lan = KomaAIEngine.shared.profiles.first(where: { $0.provider == .lanOpenAICompatible }), !lan.baseURL.isEmpty {
            targets.append(("LAN LLM (\(lan.name))", "\(lan.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/models"))
        }
        for repo in store.directRepos.repos {
            targets.append(("Repo: \(repo.name)", repo.url))
        }

        let totalChecks = targets.count + (hasConfiguredPCBridge ? 1 : 0)
        var collected: [EndpointHealthResult] = []
        var logLines: [String] = ["[Health Inspector] Running \(totalChecks) checks..."]

        for (name, rawURL) in targets {
            let start = Date()
            guard let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                collected.append(EndpointHealthResult(name: name, url: rawURL, status: .down, latencyMs: 0, httpCode: nil, detail: "Invalid URL"))
                logLines.append("✗ \(name): Invalid URL (\(rawURL))")
                continue
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 4.5
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let status: HealthStatus = (200...399).contains(code) ? (ms < 1200 ? .healthy : .warning) : .warning
                collected.append(EndpointHealthResult(name: name, url: rawURL, status: status, latencyMs: ms, httpCode: code, detail: url.host ?? rawURL))
                logLines.append("✓ \(name): HTTP \(code) in \(ms)ms")
            } catch {
                let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
                collected.append(EndpointHealthResult(name: name, url: rawURL, status: .down, latencyMs: ms, httpCode: nil, detail: error.localizedDescription))
                logLines.append("✗ \(name): \(error.localizedDescription) (\(ms)ms)")
            }
        }

        if hasConfiguredPCBridge {
            let bridgeHealth = await pcBridge.checkHealth()
            let normalizedHealthURL = pcBridge.endpointURL(path: "/api/v1/health")?.absoluteString
                ?? pcBridge.activeBaseURL
                ?? pcBridge.manualBridgeURL
            let status: HealthStatus
            if bridgeHealth.ok {
                status = bridgeHealth.latencyMs < 1200 ? .healthy : .warning
            } else if let code = bridgeHealth.httpCode, (400...499).contains(code) {
                status = .warning
            } else {
                status = .down
            }
            collected.append(
                EndpointHealthResult(
                    name: "Koma PC Aniyomi Bridge",
                    url: normalizedHealthURL,
                    status: status,
                    latencyMs: bridgeHealth.latencyMs,
                    httpCode: bridgeHealth.httpCode,
                    detail: bridgeHealth.detail
                )
            )
            if bridgeHealth.ok {
                logLines.append("✓ Koma PC Aniyomi Bridge: HTTP \(bridgeHealth.httpCode ?? 200) in \(bridgeHealth.latencyMs)ms (\(normalizedHealthURL))")
            } else {
                logLines.append("✗ Koma PC Aniyomi Bridge: \(bridgeHealth.detail) (\(bridgeHealth.latencyMs)ms)")
            }
        }

        results = collected
        testLogText = logLines.joined(separator: "\n")
    }
}

// MARK: - Sub-Page (c): Anime Player & Audio

private struct PlayerAndAudioSettingsPage: View {
    @AppStorage("koma_auto_skip_oped") private var autoSkipOPED = false
    @AppStorage(KomaMetalVideoEngine.sharedDefaultsModeKey) private var upscalerModeRaw = KomaUpscalerMode.off.rawValue
    @AppStorage(KomaMetalVideoEngine.sharedDefaultsAmbientKey) private var ambientGlowEnabled = false
    @State private var haptics = ImpactHapticsEngine.shared
    @State private var prefs = PlayerPreferencesEngine.shared

    var body: some View {
        Form {
            Section {
                Picker("Picture Sharpness", selection: $upscalerModeRaw) {
                    ForEach(KomaUpscalerMode.allCases) { m in
                        Text(m.rawValue).tag(m.rawValue)
                    }
                }
                Toggle("Ambient Cinema Glow", isOn: $ambientGlowEnabled)
            } header: {
                KomaInfoSectionHeader(title: "Picture Enhancement", info: KomaHelpTopics.playerAdvanced)
            }

            Section("Playback & AniSkip") {
                Toggle("Skip OP, ED & Recap Automatically", isOn: $autoSkipOPED)
                Toggle("Warn on Filler Episodes", isOn: $prefs.warnOnFiller)
                Stepper("Up Next Countdown: \(prefs.upNextCountdownSeconds)s", value: $prefs.upNextCountdownSeconds, in: 3...20)
            }

            Section("Audio & Haptics") {
                Picker("Audio EQ Preset", selection: $prefs.audioEQPreset) {
                    ForEach(KomaAudioEQPreset.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                Picker("4D Haptics", selection: $haptics.intensity) {
                    ForEach(ImpactHapticsIntensity.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .navigationTitle("Anime Player")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page (d): Manga Reader

private struct MangaReaderSettingsPage: View {
    @AppStorage("koma_webtoon_seamless") private var seamlessWebtoon = true
    @AppStorage("koma_reader_autoscroll_speed") private var autoScrollSpeed = 1.0
    @AppStorage("koma_airpods_reader_mode") private var airPodsModeRaw = AirPodsControlMode.off.rawValue
    @AppStorage("koma_manga_shader_mode") private var mangaShaderRaw = KomaMangaShaderMode.off.rawValue
    @AppStorage("koma_manga_auto_trim") private var autoTrimBorders = false
    @AppStorage("koma_manga_tap_zone") private var tapZoneRaw = MangaTapZonePreset.standard.rawValue
    @AppStorage("koma_manga_gaze_scroll") private var gazeScrollEnabled = false
    @State private var showScrapbook = false

    var body: some View {
        Form {
            Section {
                Picker("Page Filter", selection: $mangaShaderRaw) {
                    ForEach(KomaMangaShaderMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode.rawValue)
                    }
                }
                Toggle("Trim White Borders", isOn: $autoTrimBorders)
            } header: {
                KomaInfoSectionHeader(title: "Page Appearance", info: KomaHelpTopics.readerAdvanced)
            }

            Section("Webtoon & Scroll Controls") {
                Toggle("Seamless Next Chapter", isOn: $seamlessWebtoon)
                VStack(alignment: .leading) {
                    Text(String(format: "Auto Scroll Speed: %.2gx", autoScrollSpeed))
                        .font(.subheadline)
                    Slider(value: $autoScrollSpeed, in: 0.25...4.0, step: 0.25)
                }
                Picker("AirPods Controls", selection: $airPodsModeRaw) {
                    ForEach(AirPodsControlMode.allCases) { m in
                        Text(m.rawValue).tag(m.rawValue)
                    }
                }
                if GazeScrollController.isSupportedOnDevice {
                    Toggle("Hands-Free Head Scrolling", isOn: $gazeScrollEnabled)
                }
            }

            Section("Navigation & Scrapbook") {
                Picker("Tap Zones", selection: $tapZoneRaw) {
                    ForEach(MangaTapZonePreset.allCases) { zone in
                        Text(zone.rawValue).tag(zone.rawValue)
                    }
                }
                Button {
                    showScrapbook = true
                } label: {
                    HStack {
                        Label("Panel Scrapbook", systemImage: "photo.on.rectangle.angled")
                        Spacer()
                        Text("\(KomaUserVaultStore.shared.scrapbookClips.count) clips")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Manga Reader")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showScrapbook) {
            PanelScrapbookView()
        }
    }
}

// MARK: - Sub-Page (e): Watch Party & Sync

private struct WatchPartyAndLANSettingsPage: View {
    @EnvironmentObject var store: KomaStore
    @State private var sync = LocalSyncService.shared
    @State private var syncFeedback: String? = nil

    var body: some View {
        Form {
            Section {
                Toggle("Discover Nearby Devices", isOn: $sync.foregroundDiscoveryEnabled)
                TextField("Device Name (optional)", text: $sync.customDeviceName)
                Toggle("Accept Handoff Automatically", isOn: $sync.autoAcceptHandoff)
                LabeledContent("Wi-Fi Address", value: sync.localIPv4Address ?? "Unavailable")
            } header: {
                KomaInfoSectionHeader(title: "Nearby Devices", info: KomaHelpTopics.watchPartyAndHandoff)
            }

            Section {
                if sync.discoveredPeers.isEmpty {
                    Text("No nearby devices found yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sync.discoveredPeers) { peer in
                        Button {
                            if let data = try? KomaUserVaultStore.shared.exportBackupData(store: store, includeAPIKeys: false) {
                                sync.sendProfileSync(backupData: data, to: peer)
                                syncFeedback = "Sent setup to \(peer.name)"
                                store.showToast("Synced setup to \(peer.name)")
                            }
                        } label: {
                            HStack {
                                Label("Copy Setup → \(peer.name)", systemImage: "ipad.and.iphone")
                                Spacer()
                                Text("Send")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(store.selectedTheme.accentColor)
                            }
                        }
                    }
                }

                if let syncFeedback {
                    Text(syncFeedback)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            } header: {
                Text("Same Wi-Fi Sync")
            }
        }
        .navigationTitle("Watch Party & Sync")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sync.startBrowsing() }
    }
}

// MARK: - Sub-Page (f): Koma AI

private struct KomaAIHubSettingsPage: View {
    @State private var ai = KomaAIEngine.shared
    @State private var editingProfile: KomaAIProfile? = nil

    var body: some View {
        Form {
            Section("Automatic Fallback") {
                Picker("Primary Profile", selection: $ai.primaryProfileId) {
                    ForEach(ai.profiles) { p in
                        Text("\(p.name) (\(p.provider.displayName))").tag(Optional(p.id))
                    }
                }
                Picker("Fallback Profile", selection: $ai.fallbackProfileId) {
                    Text("None").tag(Optional<UUID>.none)
                    ForEach(ai.profiles) { p in
                        Text("\(p.name) (\(p.provider.displayName))").tag(Optional(p.id))
                    }
                }
                if ai.lastLatencyMs > 0 {
                    LabeledContent("Last Run", value: "\(ai.lastLatencyMs) ms · \(String(format: "%.1f", ai.lastTokensPerSecond)) tok/s")
                }
            }

            Section("Saved Profiles") {
                ForEach(ai.profiles) { profile in
                    Button {
                        editingProfile = profile
                    } label: {
                        HStack {
                            Image(systemName: profile.provider.icon)
                                .foregroundStyle(.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(profile.provider.displayName) · \(profile.modelName)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        ai.deleteProfile(id: ai.profiles[idx].id)
                    }
                }

                Button {
                    editingProfile = KomaAIProfile(
                        id: UUID(),
                        name: "Custom Profile",
                        provider: .googleGemini,
                        baseURL: KomaAIProviderType.googleGemini.defaultBaseURL,
                        modelName: KomaAIProviderType.googleGemini.defaultModel,
                        keychainKeyId: "koma_ai_key_\(UUID().uuidString.prefix(8))"
                    )
                } label: {
                    Label("Add AI Profile", systemImage: "plus.circle.fill")
                }
            }

            Section("Persona & Features") {
                Picker("Persona", selection: $ai.persona) {
                    ForEach(KomaAIPersona.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Temperature: %.2f", ai.temperature))
                    Slider(value: $ai.temperature, in: 0.0...1.2, step: 0.05)
                }
                Toggle("Strict Spoiler Shield", isOn: $ai.strictSpoilerShield)
                Toggle("Welcome Back Recap Cards", isOn: $ai.enableWelcomeBackCards)
                Toggle("Subtitle Slang Explainer", isOn: $ai.enableSubtitleSlangExplainer)
            }
        }
        .navigationTitle("Koma AI")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingProfile) { prof in
            AIProfileEditorSheet(profile: prof)
        }
    }
}

private struct AIProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: KomaAIProfile
    @State private var apiKeyInput = ""
    @State private var isDiscovering = false
    @State private var discoveredModels: [String] = []
    @State private var isTestingConnection = false
    @State private var connectionTestResult: KomaAIConnectionTestResult? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Profile Name", text: $profile.name)
                    Picker("Provider", selection: $profile.provider) {
                        ForEach(KomaAIProviderType.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .onChange(of: profile.provider) { oldProvider, newProvider in
                        if profile.baseURL.isEmpty || profile.baseURL == oldProvider.defaultBaseURL {
                            profile.baseURL = newProvider.defaultBaseURL
                        }
                        profile.modelName = newProvider.defaultModel
                        connectionTestResult = nil
                    }
                }

                if profile.provider != .appleOnDevice {
                    Section("Endpoint & Credentials") {
                        TextField(
                            profile.provider == .googleGemini
                                ? "https://generativelanguage.googleapis.com/v1beta"
                                : "Base URL",
                            text: $profile.baseURL
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                        SecureField("API Key (stored in Keychain)", text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("Model ID", text: $profile.modelName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if profile.provider == .googleGemini {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(KomaAIProviderType.activeGeminiModelPresets, id: \.self) { preset in
                                        let active = profile.modelName.caseInsensitiveCompare(preset) == .orderedSame
                                        Button(preset) {
                                            profile.modelName = preset
                                            connectionTestResult = nil
                                        }
                                        .font(.caption2.monospaced().weight(active ? .bold : .regular))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            active ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.14),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? Color.accentColor : .primary)
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        if profile.provider == .lanOpenAICompatible || profile.provider == .cloudOpenAICompatible {
                            Button {
                                isDiscovering = true
                                Task {
                                    discoveredModels = await KomaAIEngine.shared.discoverModels(baseURL: profile.baseURL, apiKey: apiKeyInput)
                                    isDiscovering = false
                                }
                            } label: {
                                HStack {
                                    Label("Discover /models", systemImage: "magnifyingglass")
                                    Spacer()
                                    if isDiscovering { ProgressView() }
                                }
                            }
                            ForEach(discoveredModels, id: \.self) { m in
                                Button(m) { profile.modelName = m }
                                    .font(.caption.monospaced())
                            }
                        }
                    }
                } else {
                    Section {
                        Text(KomaAIEngine.shared.isAppleFoundationModelAvailable
                             ? "Apple Intelligence is available on this device."
                             : "Apple Intelligence requires iOS 26 or later on a supported device.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Diagnostics") {
                    Button {
                        isTestingConnection = true
                        connectionTestResult = nil
                        let draftProfile = profile
                        let draftKey = apiKeyInput
                        Task {
                            let result = await KomaAIEngine.shared.testProfileConnection(
                                draftProfile,
                                apiKeyOverride: draftKey
                            )
                            connectionTestResult = result
                            isTestingConnection = false
                        }
                    } label: {
                        HStack {
                            Label("Test Connection", systemImage: "bolt.horizontal.circle.fill")
                                .fontWeight(.semibold)
                            Spacer()
                            if isTestingConnection {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isTestingConnection)

                    if let result = connectionTestResult {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(result.ok ? .green : .red)
                                Text(result.summary)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(result.ok ? .green : .red)
                            }
                            if let detail = result.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Edit AI Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        KomaAIEngine.shared.upsertProfile(profile)
                        KomaAIEngine.shared.setAPIKey(apiKeyInput, for: profile)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                apiKeyInput = KomaAIEngine.shared.apiKey(for: profile)
            }
        }
    }
}

// MARK: - Sub-Page (g): Privacy & Vault

private struct PrivacyAndVaultSettingsPage: View {
    @EnvironmentObject var store: KomaStore
    @State private var vault = PrivacyVaultManager.shared

    var body: some View {
        Form {
            Section {
                Toggle("Require Face ID to Open Koma", isOn: $vault.requireBiometricForApp)
                Toggle("App Switcher Privacy Blur", isOn: $vault.blurInAppSwitcher)
                Toggle("Hide NSFW Titles in Private Vault", isOn: $vault.hideNSFWInPrivateVault)
            } header: {
                KomaInfoSectionHeader(title: "Biometric Security", info: KomaHelpTopics.privacyAndVault)
            }

            Section("Incognito & Vault") {
                Toggle("Incognito Mode", isOn: $vault.incognitoMode)
                Toggle("Show NSFW Content", isOn: $store.showNSFWContent)

                Button {
                    if vault.isVaultUnlocked {
                        vault.lockVault()
                    } else {
                        Task { _ = await vault.unlockVault() }
                    }
                } label: {
                    Label(
                        vault.isVaultUnlocked ? "Lock Private Vault Now" : "Unlock Private Vault with Face ID",
                        systemImage: vault.isVaultUnlocked ? "lock.fill" : "faceid"
                    )
                }
            }
        }
        .navigationTitle("Privacy & Security")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page (h): Downloads, Cache, Radar & Storage

private struct DownloadsAndCacheSettingsPage: View {
    @EnvironmentObject var store: KomaStore
    @State private var bg = BackgroundDownloadManager.shared
    @State private var cache = KomaCacheEngine.shared

    var body: some View {
        Form {
            Section {
                Toggle("Wi-Fi Only Downloads", isOn: $bg.wifiOnly)
                Stepper("Max Concurrent Transfers: \(bg.maxConcurrency)", value: $bg.maxConcurrency, in: 1...3)
                Toggle("Notify When Batch Completes", isOn: $bg.notifyOnBatchCompletion)
            } header: {
                KomaInfoSectionHeader(title: "Downloads", info: KomaHelpTopics.offlineDownloadsAndCommute)
            }

            Section("Cache & Commute Pack") {
                Picker("Disk Cache Limit", selection: $cache.diskCacheCapMB) {
                    ForEach(KomaDiskCacheCapOption.allCases) { opt in
                        Text(opt.label).tag(opt.rawValue)
                    }
                }
                Stepper("Manga Prefetch Ahead: \(cache.mangaPrefetchChapterDepth) ch", value: $cache.mangaPrefetchChapterDepth, in: 0...2)
                Stepper("Commute Pack Anime: \(cache.commuteAnimeCount) eps", value: $cache.commuteAnimeCount, in: 1...10)
                Stepper("Commute Pack Manga: \(cache.commuteMangaCount) ch", value: $cache.commuteMangaCount, in: 1...30)
                Toggle("Delete Watched Episodes at 90%", isOn: $cache.autoPurgeAt90Percent)
            }

            Section("Storage Manager") {
                NavigationLink("Open Downloads & Storage") {
                    DownloadsAndCommuteView()
                }
            }
        }
        .navigationTitle("Downloads & Storage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page (i): Backup & Restore

private struct BackupVaultSettingsPage: View {
    @EnvironmentObject var store: KomaStore
    @State private var includeAPIKeys = false
    @State private var exportDocument: KomaBackupDocument? = nil
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var statusMessage: String? = nil

    var body: some View {
        Form {
            Section {
                KomaSignInAndSyncCard()
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                KomaInfoSectionHeader(title: "Cloud Sync", info: KomaHelpTopics.cloudSyncAndTrackers)
            }

            Section("Local Backup File") {
                Toggle("Include API Keys in Export", isOn: $includeAPIKeys)

                Button {
                    do {
                        let data = try KomaUserVaultStore.shared.exportBackupData(store: store, includeAPIKeys: includeAPIKeys)
                        exportDocument = KomaBackupDocument(data: data)
                        showExporter = true
                    } catch {
                        statusMessage = "Export failed: \(error.localizedDescription)"
                    }
                } label: {
                    Label("Export Backup File", systemImage: "square.and.arrow.up")
                        .fontWeight(.semibold)
                }

                Button {
                    showImporter = true
                } label: {
                    Label("Import Backup File", systemImage: "square.and.arrow.down")
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Cloud History Sync") {
                Button {
                    Task { await store.syncWithGitHubGist(manual: true) }
                } label: {
                    Label("Sync Cloud Backup Now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isSyncingCloud)
            }
        }
        .navigationTitle("Backup & Restore")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "KomaBackup-\(KomaAppVersionInfo.marketingVersion).komabackup"
        ) { result in
            switch result {
            case .success:
                statusMessage = "Backup exported successfully."
                store.showToast("Backup exported")
            case .failure(let err):
                statusMessage = "Export error: \(err.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .komaBackup],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    Task {
                        try await KomaUserVaultStore.shared.importBackupData(data, into: store)
                        statusMessage = "Backup restored successfully."
                        store.showToast("Backup restored")
                    }
                } catch {
                    statusMessage = "Import failed: \(error.localizedDescription)"
                }
            case .failure(let err):
                statusMessage = "Import error: \(err.localizedDescription)"
            }
        }
    }
}

// MARK: - Sub-Page (j): Appearance & About

private struct AppearanceAndAboutSettingsPage: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showWhatsNew: Bool

    var body: some View {
        Form {
            Section("Theme & Glass Mode") {
                Picker("Color Scheme", selection: $store.themeMode) {
                    ForEach(AppThemeMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Liquid Glass Theme", selection: $store.selectedTheme) {
                    ForEach(KomaTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
            }

            Section("About Koma") {
                LabeledContent("Version", value: KomaAppVersionInfo.marketingVersion)
                LabeledContent("Build", value: KomaAppVersionInfo.buildNumber)
                LabeledContent("Commit", value: KomaAppVersionInfo.gitSHA)

                Button {
                    showWhatsNew = true
                } label: {
                    Label("View What's New (\(KomaAppVersionInfo.shortTag))", systemImage: "sparkles")
                }
            }

            Section("Diagnostics") {
                Button {
                    let report = KomaDiagnosticsLog.shared.exportReport(
                        activeHLSSockets: LocalHLSServer.shared.activeConnectionCount
                    )
                    UIPasteboard.general.string = report
                    store.showToast("Copied diagnostics log")
                } label: {
                    Label("Copy Diagnostics Log", systemImage: "doc.on.doc")
                }

                Button("Clear Diagnostics Log", role: .destructive) {
                    KomaDiagnosticsLog.shared.clear()
                    store.showToast("Cleared diagnostics log")
                }
            }
        }
        .navigationTitle("Appearance & About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
