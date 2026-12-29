import SwiftUI

// MARK: - Layer 4 Global Minimized Session Models

struct MinimizedMediaSession: Identifiable, Equatable {
    let id = UUID()
    let isAnime: Bool
    let title: String
    let subtitle: String
    let coverURL: String?
    let animeContext: AnimePlayerLaunchContext?
    let mangaContext: ReaderLaunchContext?

    static func == (lhs: MinimizedMediaSession, rhs: MinimizedMediaSession) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
@Observable
final class GlobalOverlayCoordinator {
    static let shared = GlobalOverlayCoordinator()

    var minimizedSession: MinimizedMediaSession? = nil
    var showCommandPalette: Bool = false
    var showWatchPartyHub: Bool = false
    var showScrapbook: Bool = false
    var showWrapped: Bool = false
    var showRoulette: Bool = false
    var showSceneFinder: Bool = false
    var showAIConcierge: Bool = false

    private init() {}

    func minimizeAnime(item: MediaItem, episodeNumber: Int, subtitle: String, context: AnimePlayerLaunchContext) {
        minimizedSession = MinimizedMediaSession(
            isAnime: true,
            title: item.title,
            subtitle: "Ep. \(episodeNumber) · \(subtitle)",
            coverURL: item.coverURL,
            animeContext: context,
            mangaContext: nil
        )
    }

    func minimizeManga(item: MediaItem, chapterLabel: String, pageNumber: Int, context: ReaderLaunchContext) {
        minimizedSession = MinimizedMediaSession(
            isAnime: false,
            title: item.title,
            subtitle: "Ch. \(chapterLabel) · Page \(pageNumber)",
            coverURL: item.coverURL,
            animeContext: nil,
            mangaContext: context
        )
    }

    func clearMinimized() {
        minimizedSession = nil
    }
}

// MARK: - Collapsible Mini-Player / Now-Reading Floating Bar (Layer 4)

struct MinimizedMediaFloatingBar: View {
    let session: MinimizedMediaSession
    let accentColor: Color
    let onResume: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            PosterImage(urlString: session.coverURL, cornerRadius: 8)
                .frame(width: 34, height: 46)
                .clipped()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: session.isAnime ? "play.tv.fill" : "book.pages.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(accentColor)
                    Text(session.isAnime ? "MINI PLAYER" : "NOW READING")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(accentColor)
                }
                Text(session.title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Text(session.subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: onResume) {
                Image(systemName: session.isAnime ? "play.fill" : "book.fill")
                    .font(.caption.weight(.bold))
                    .frame(width: 32, height: 32)
                    .background(accentColor, in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .komaLiquidGlass(.elevatedCard, tint: accentColor, cornerRadius: 18)
        .contentShape(Rectangle())
        .onTapGesture(perform: onResume)
    }
}

// MARK: - Compact Background Download Activity Pill (Layer 4)

struct BackgroundDownloadActivityPill: View {
    let activeCount: Int
    let speedMBps: Double
    let accentColor: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(accentColor)
                    .scaleEffect(0.72)
                Text("Downloading \(activeCount) item\(activeCount == 1 ? "" : "s")")
                    .font(.caption2.weight(.bold))
                if speedMBps > 0.05 {
                    Text(String(format: "· %.1f MB/s", speedMBps))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .komaLiquidGlass(.floatingPill, tint: accentColor)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Universal Quick-Jump Command Palette (⌘K)

struct UniversalCommandPaletteSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let onSelectMedia: (MediaItem) -> Void
    let onOpenDownloads: () -> Void
    let onOpenSettings: () -> Void
    let onOpenScrapbook: () -> Void
    let onOpenWatchPartyHub: () -> Void
    let onOpenAIConcierge: () -> Void
    let onOpenWrapped: () -> Void
    let onOpenRoulette: () -> Void
    let onOpenSceneFinder: () -> Void

    @State private var query = ""
    @FocusState private var isFocused: Bool

    private struct QuickCommand: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let action: () -> Void
    }

    private var commands: [QuickCommand] {
        let accent = store.selectedTheme.accentColor
        let all: [QuickCommand] = [
            QuickCommand(title: "Build Commute Pack", subtitle: "Queue next 3 unwatched eps & 15 unread chapters", icon: "tram.fill", tint: .green) {
                dismiss()
                Task {
                    let msg = await KomaCacheEngine.shared.buildCommutePack(store: store)
                    store.showToast(msg)
                }
            },
            QuickCommand(title: "LAN Watch Party Hub", subtitle: "Host, join nearby peer, or enter IP + PIN", icon: "person.2.wave.2.fill", tint: accent) {
                dismiss(); onOpenWatchPartyHub()
            },
            QuickCommand(title: "AI Taste Concierge", subtitle: "Natural-language recommendations grounded in your lists", icon: "sparkles", tint: .purple) {
                dismiss(); onOpenAIConcierge()
            },
            QuickCommand(title: "Scene Finder (trace.moe)", subtitle: "Identify an anime episode & timestamp from a screenshot", icon: "viewfinder.circle.fill", tint: .cyan) {
                dismiss(); onOpenSceneFinder()
            },
            QuickCommand(title: "Panel Scrapbook & Markup", subtitle: "Browse clipped manga panels & PencilKit drawings", icon: "photo.on.rectangle.angled", tint: .orange) {
                dismiss(); onOpenScrapbook()
            },
            QuickCommand(title: "Koma Wrapped & Stats", subtitle: "Watch hours, top VAs, genres & exportable card", icon: "chart.bar.xaxis", tint: .pink) {
                dismiss(); onOpenWrapped()
            },
            QuickCommand(title: "Pick For Me Roulette", subtitle: "Haptic mood roulette from your Plan-to-Watch", icon: "dice.fill", tint: .yellow) {
                dismiss(); onOpenRoulette()
            },
            QuickCommand(title: "Downloads & Storage", subtitle: "Background queue, speed & storage breakdown", icon: "arrow.down.circle.fill", tint: .blue) {
                dismiss(); onOpenDownloads()
            },
            QuickCommand(title: "Toggle Incognito Mode", subtitle: PrivacyVaultManager.shared.incognitoMode ? "Currently ON — tap to disable" : "Pause history & tracker syncing", icon: "eyeglasses", tint: .indigo) {
                PrivacyVaultManager.shared.incognitoMode.toggle()
                store.showToast(PrivacyVaultManager.shared.incognitoMode ? "Incognito Mode ON" : "Incognito Mode OFF")
                dismiss()
            },
            QuickCommand(title: "Settings", subtitle: "Multi-layer searchable settings & Health Inspector", icon: "gearshape.fill", tint: .gray) {
                dismiss(); onOpenSettings()
            }
        ]
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
    }

    private var matchingLibrary: [MediaItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = store.library.filter { !PrivacyVaultManager.shared.isHiddenByVault($0) }
        guard !q.isEmpty else { return Array(pool.prefix(6)) }
        return Array(pool.filter {
            $0.title.lowercased().contains(q)
                || ($0.subtitle?.lowercased().contains(q) == true)
                || $0.genres.contains(where: { $0.lowercased().contains(q) })
        }.prefix(10))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "command")
                            .foregroundStyle(store.selectedTheme.accentColor)
                        TextField("Jump to anime, manga, downloads, AI, Watch Party...", text: $query)
                            .focused($isFocused)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !matchingLibrary.isEmpty {
                    Section("Library") {
                        ForEach(matchingLibrary) { item in
                            Button {
                                dismiss()
                                onSelectMedia(item)
                            } label: {
                                HStack(spacing: 12) {
                                    PosterImage(urlString: item.coverURL, cornerRadius: 6)
                                        .frame(width: 34, height: 48)
                                        .clipped()
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(item.category.rawValue) · \(item.progressText)")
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
                    }
                }

                if !commands.isEmpty {
                    Section("Commands & Tools") {
                        ForEach(commands) { cmd in
                            Button(action: cmd.action) {
                                HStack(spacing: 12) {
                                    Image(systemName: cmd.icon)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(cmd.tint)
                                        .frame(width: 32, height: 32)
                                        .background(cmd.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cmd.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(cmd.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Quick Jump (⌘K)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium, .large])
    }
}
