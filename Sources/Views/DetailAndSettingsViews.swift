import SwiftUI

// MARK: - Media Detail Screen (Apple Music Full-Bleed Glass Style)
struct MediaDetailView: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem

    @State private var status: TrackStatus
    @State private var progress: Int
    @State private var score: Double // 0...100
    @State private var relatedToOpen: MediaItem?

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
        .navigationDestination(item: $relatedToOpen) { nextItem in
            MediaDetailView(item: nextItem)
        }
    }
}

// MARK: - Settings Screen (Dark/Light Toggle + Accounts + API Keys)
struct SettingsView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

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
    }
}
