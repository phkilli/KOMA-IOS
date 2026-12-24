# Koma — iOS Media Tracker & Reader

## Environment & Build Workflow
- Development machine is **Windows** (no local Xcode / macOS).
- **Never** try to run `xcodebuild` or `swift build` locally. All compilation happens in **GitHub Actions** (`.github/workflows/build-ipa.yml`) producing `Koma.ipa`, which is sideloaded onto iPhone via Sideloadly / SideStore.
- Whenever adding a new `.swift` file under `Sources/`, verify `project.yml` (XcodeGen) picks it up automatically or add it explicitly.
- Before finishing any edit, carefully audit Swift syntax, imports, closing braces, `@MainActor` isolation, and SwiftUI compatibility so the remote macOS GitHub Actions build succeeds on the first try.

## Tech Stack & Architecture
- **Language / UI:** Pure Swift / SwiftUI (iOS), Flagship Editorial Media Design System + Liquid Glass chrome (`Sources/Theme/KomaDesignSystem.swift` + `Sources/GlassTheme.swift`), tuned for 120Hz ProMotion (opaque 0.5pt-bordered surfaces inside scrolling lists/grids, reserving translucency strictly for static chrome and player HUD).
- **Central State:** `Sources/KomaStore.swift` (`@MainActor final class KomaStore: ObservableObject`, including `MergedContinueWatchingItem` merging on-device watch memory with AniList `CURRENT` anime, and `ServerProfileKind` switching `Home Wi-Fi` vs `Remote / Tailscale` URLs for Seanime & Suwayomi).
- **Models:** `Sources/Models.swift` (`MediaItem`, `SavedMediaItem`, `SavedMediaType`, `SavedSortOption`, `RecommendedMediaItem`, `ScheduleItem`, `MangaDropItem`, `MediaCategory`, `MangaSubFilter`, `TrackStatus`, `SortOption`).
- **Design System, Theming & Image Caching:**
  - `Sources/Theme/KomaDesignSystem.swift` (`KomaTokens`, `KomaSurface`, `.komaEditorialCard`, `KomaPressStyle`, `TitleThemePalette` + `TitleThemePaletteCache` for contrast-clamped per-title detail theming, `KomaHeroBanner`, `KomaPosterCard`, `KomaContinueCard`, `KomaLibraryCell`, `KomaSectionHeader`, `KomaStatusDot`, `KomaShimmerBlock` / skeleton rails).
  - `Sources/GlassTheme.swift` (`ImageCacheManager` memory + disk cache in `Caches/KomaImageCache` with off-main-thread `CGImageSource` downsampling + `preparingForDisplay()` for 120Hz ProMotion, `CachedAsyncImage`, 120Hz-safe `AmbientGlassBackground`, `LiquidGlassCard`, swipe-down `QuickTrackPill`).
- **Themes & Extras:** `Sources/KomaExtras.swift` (8 themes including icon-matching `Prism Glass` and `Prism Frost`, `OfflineLibraryCache`, `StreakManager`, `UndoSnapshot` + `komaUndoBanner`, `WatchReadLauncher`, `KomaStudioSheet`, `StatsDashboardSheet`, `PickForMeSheet`, `DiscoverService`).
- **APIs & Services:**
  - `Sources/Services/AniListService.swift` & `Sources/Services/DubCatalogService.swift` — AniList GraphQL for Anime, Manga, Manhwa, Manhua, Light Novels, airing schedule, seasonal anime, trending manga, personalized recommendations, `AniListSearchFilter` + `AniListTaxonomyCache` (`GenreCollection` / `MediaTagCollection` with 3-state `isAdult`), and `DubCatalogService` (`MAL-Dubs/main/data/dubInfo.json` cached 24h in `Caches/mal_dubs.json` + English VA fallback) powering `AudioFilterMode` (`All` / `Dub` / `Sub Only`) and `DUB` badges.
  - `Sources/Services/SeanimeService.swift` — Seanime v3.10.5 REST API (`:43211`) for online streaming providers, Dub/Sub fallback episode lists by AniList ID (using Seanime's `"dubbed"` boolean key + mode-aware `(anilistId, provider, dub)` cache and cross-provider cycling), `.m3u8`/`.mp4` stream sources with `/api/v1/proxy` support, `ExternalPlayerLauncher` (VLC, Infuse, Outplayer with strict RFC 3986 encoding), `AniSkipService`, and `EpisodeMetadataService` (AniZip 16:9 stills).
  - `Sources/Services/LocalWatchHistoryStore.swift` & `Sources/Services/CloudSyncService.swift` — Persistent on-device anime watch memory (`Application Support/KomaWatchHistory.json` with background actor serialization), storing exact per-episode playback timestamps, duration, completion state, and preferred Sub/Dub + provider independent of AniList, plus Sideloadly-safe Private GitHub Gist (`koma_sync_v1.json`) last-write-wins cross-device sync for watch memory, local ratings, and server profiles.
  - `Sources/Services/SuwayomiService.swift` & `Sources/Services/OfflineChapterStore.swift` — Suwayomi GraphQL (`:4567`) with live remote `fetchSourceManga` search across language-filtered sources + session dead-source caching (`SuwayomiSourceHealthCache`), auto-online `fetchChapters`, Repo & Extension Manager (`extensionRepos`, `setSettings`, `fetchExtensions`, `updateExtension`), and persistent offline chapter downloads in `Application Support/KomaChapters/`.
  - `Sources/Services/TraktTMDBService.swift` — Trakt + TMDB for TV Shows & Movies (strictly filters out Japanese animation so there is zero overlap with AniList).
  - `Sources/Services/KomaAIService.swift` — Built-in Koma AI Assistant (`gemini-3.5-flash-lite` default with `gemini-3.8-flash` & `gemini-4-hydrogen` presets, model-safe `thinkingLevel` clamping, `:streamGenerateContent?alt=sse` live SSE streaming, dedicated `URLSession` timeouts, exponential backoff + automatic `503` fallback, watch-history + AniList + local-rating context builder + Spoiler Shield, and `[[Title Name]]` parser).
  - `Sources/Services/MangaDropsAndNotifications.swift` — Public MangaDex API for "Latest Drops" + `UNUserNotificationCenter` local notifications (daily watch anime reminder + per-title episode/chapter alerts).
- **Startup & Preloader:** `Sources/Services/AppLaunchCoordinator.swift` (`@Observable @MainActor`, concurrent `TaskGroup` startup for Gist sync, Dub catalog, Home feeds, 1.5s Suwayomi/Seanime probes, and `ImageCacheManager` backdrop pre-warming with 1.3s min / 4.0s max failsafe) + `Sources/Views/KomaLaunchOverlayView.swift` (120Hz `Canvas` particle aurora + katakana `コマ` / `KOMA` diagonal sheen + `LaunchBackground` colorset).
- **Views:** `Sources/Views/RootTabView.swift`, `Sources/Views/HomeAndLibraryViews.swift`, `Sources/Views/AnimeAndMangaHubViews.swift` (editorial hero showcase + merged local/AniList Continue Watching & Continue Reading rails), `Sources/Views/AnimePlayerView.swift` (frosted cinema-grade `AVPlayerLayer` player with exact-timestamp local resume + 5s/pause/seek/background/dismiss auto-save, `OrientationManager` landscape rotation, brightness/volume/seek/2x-long-press/pinch gestures, Screen Lock, AirPlay, PiP, AniSkip intro/outro skip, `.vtt`/`.srt`/`.ass` subtitle renderer, Up Next countdown, and External Player menu), `Sources/Views/MangaReaderView.swift`, `Sources/Views/KomaAIAssistantView.swift` (live word-by-word SSE streaming + Stop button + diagnostic error cards), `Sources/Views/ScheduleAndSearchViews.swift`, `Sources/Views/DetailAndSettingsViews.swift`.

## Strict Coding Invariants
- Keep pull-to-refresh wrapped in `await Task { @MainActor in ... }.value` to avoid `-999 cancelled` errors.
- Keep `ImageCacheManager` for transient artwork only; store offline downloaded manga chapters in `Application Support/KomaChapters/` with `isExcludedFromBackup = true` so iOS never evicts them.
- Keep all external trackers cleanly separated: AniList owns Anime/Manga/Manhwa/Novels; Trakt + TMDB own non-anime TV/Movies.
- Do not add features requiring paid Apple Developer entitlements (e.g., remote APNs push servers, iCloud CloudKit) unless explicitly asked—everything must work on a free sideloaded build.

## Current Roadmap
1. **Suwayomi Server Integration + Offline Chapter Downloads:**
   - `Sources/Services/SuwayomiService.swift` (configurable server URL for LAN/Tailscale + optional basic auth, GraphQL manga search/match, chapter list, page URLs).
   - `Sources/Services/OfflineChapterStore.swift` (persistent storage in `Application Support/KomaChapters/<mangaId>-<chapterNum>/`, `manifest.json`, queued `needsAniListSync` updates when offline).
   - `Sources/Views/MangaReaderView.swift` (vertical webtoon scroll for manhwa + paged reader for manga, reads local files first, auto-syncs chapter completion to AniList + Suwayomi).
   - Downloads management sheet and server settings UI.
2. **Polish & Upcoming Features:**
   - Wire Watch/Read launcher, Alert bell, Themes & Tools shortcut, and active theme tint into `DetailAndSettingsViews.swift` and `RootTabView.swift`.
   - Rate-on-Finish sheet when `+1` completes a title.
   - Silent Trakt OAuth token refresh.
   - Cross-tracker custom shelves.
