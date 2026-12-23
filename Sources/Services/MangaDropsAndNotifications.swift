import Foundation
import SwiftUI
import UserNotifications

// MARK: - MangaDex Latest Drops Service (No API Key Required)
final class MangaDropsService {
    private let baseURL = "https://api.mangadex.org"
    private let cacheKey = "koma_mangadex_id_cache_v1"

    func fetchLibraryDrops(
        items: [MediaItem],
        extraNotified: [NotifiedTitleRecord] = [],
        includeAdult: Bool = false
    ) async -> [MangaDropItem] {
        var candidates: [MediaItem] = items
            .filter { $0.category == .manga && ($0.status == .current || $0.status == .planning || $0.status == .paused) && (includeAdult || !$0.isNSFW) }
            .sorted { $0.updatedAt > $1.updatedAt }

        let existingIds = Set(candidates.map { $0.id })
        for rec in extraNotified where rec.category == .manga && !existingIds.contains(rec.id) {
            candidates.append(
                MediaItem(
                    id: rec.id,
                    source: .anilist,
                    category: .manga,
                    anilistId: rec.anilistId,
                    traktId: nil,
                    tmdbId: nil,
                    title: rec.title,
                    subtitle: nil,
                    synopsis: "",
                    coverURL: rec.coverURL,
                    bannerURL: nil,
                    accentHex: rec.accentHex,
                    status: nil,
                    progress: 0,
                    totalCount: nil,
                    currentSeason: nil,
                    currentEpisodeInSeason: nil,
                    score: 0,
                    averageScore: nil,
                    year: nil,
                    format: nil,
                    countryOfOrigin: nil,
                    genres: [],
                    updatedAt: Date(),
                    nextAiringEpisode: nil,
                    nextAiringAt: nil,
                    relations: []
                )
            )
        }

        let targetItems = Array(candidates.prefix(18))
        guard !targetItems.isEmpty else { return [] }

        var idCache = (UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String]) ?? [:]
        var resolvedMap: [String: MediaItem] = [:]
        var lookupsPerformed = 0

        for item in targetItems {
            let key = item.anilistId.map { String($0) } ?? item.title.lowercased()
            if let cachedId = idCache[key], !cachedId.isEmpty {
                resolvedMap[cachedId] = item
            } else if lookupsPerformed < 8 {
                lookupsPerformed += 1
                if let foundId = await resolveMangaDexId(for: item) {
                    idCache[key] = foundId
                    resolvedMap[foundId] = item
                }
                try? await Task.sleep(nanoseconds: 160_000_000)
            }
        }

        UserDefaults.standard.set(idCache, forKey: cacheKey)
        guard !resolvedMap.isEmpty else { return [] }

        return await fetchBatchChapters(for: resolvedMap, includeAdult: includeAdult)
    }

    func fetchGlobalDrops(libraryByAniListId: [Int: MediaItem], includeAdult: Bool = false) async -> [MangaDropItem] {
        var components = URLComponents(string: "\(baseURL)/chapter")
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "translatedLanguage[]", value: "en"),
            URLQueryItem(name: "order[publishAt]", value: "desc"),
            URLQueryItem(name: "limit", value: "35"),
            URLQueryItem(name: "includes[]", value: "manga"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive")
        ]
        if includeAdult {
            queryItems.append(URLQueryItem(name: "contentRating[]", value: "erotica"))
            queryItems.append(URLQueryItem(name: "contentRating[]", value: "pornographic"))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { return [] }

        do {
            let data = try await performGet(url: url)
            let decoded = try JSONDecoder().decode(MDChapterListResponse.self, from: data)
            var seen = Set<String>()
            var results: [MangaDropItem] = []

            for chapter in decoded.data {
                guard let mangaRel = chapter.relationships?.first(where: { $0.type == "manga" }) else { continue }
                let chNumStr = chapter.attributes.chapter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let chLabel = chNumStr.isEmpty ? "Oneshot" : "Ch \(chNumStr)"
                let dedupeKey = "\(mangaRel.id)-\(chLabel)"
                guard seen.insert(dedupeKey).inserted else { continue }

                let alId = mangaRel.attributes?.links?["al"].flatMap { Int($0) }
                let libMatch = alId.flatMap { libraryByAniListId[$0] }

                let rawTitle = libMatch?.title
                    ?? mangaRel.attributes?.title?["en"]
                    ?? mangaRel.attributes?.title?["ja-ro"]
                    ?? mangaRel.attributes?.title?.values.first
                    ?? "Untitled Manga"

                let origLang = mangaRel.attributes?.originalLanguage?.lowercased() ?? "ja"
                let subType: MangaSubFilter
                let badge: String
                if let libMatch = libMatch {
                    subType = libMatch.mangaSubType
                    badge = libMatch.badgeText
                } else if origLang == "ko" {
                    subType = .manhwa
                    badge = "MANHWA"
                } else if origLang == "zh" || origLang == "zh-hk" {
                    subType = .manhua
                    badge = "MANHUA"
                } else {
                    subType = .manga
                    badge = "MANGA"
                }

                let published = parseISO8601(chapter.attributes.publishAt ?? chapter.attributes.readableAt)
                let cleanTitle = chapter.attributes.title?.trimmingCharacters(in: .whitespacesAndNewlines)

                results.append(
                    MangaDropItem(
                        id: "md-global-\(chapter.id)",
                        anilistId: alId,
                        mangaDexId: mangaRel.id,
                        title: rawTitle,
                        chapterNumber: Double(chNumStr),
                        chapterLabel: chLabel,
                        chapterTitle: (cleanTitle?.isEmpty == false) ? cleanTitle : nil,
                        publishedAt: published,
                        coverURL: libMatch?.coverURL,
                        accentHex: libMatch?.accentHex,
                        mangaSubType: subType,
                        badgeText: badge,
                        userProgress: libMatch?.progress,
                        isAdult: libMatch?.isAdult
                    )
                )
            }
            return results.sorted { $0.publishedAt > $1.publishedAt }
        } catch {
            return []
        }
    }

    private func resolveMangaDexId(for item: MediaItem) async -> String? {
        var components = URLComponents(string: "\(baseURL)/manga")
        components?.queryItems = [
            URLQueryItem(name: "title", value: item.title),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive"),
            URLQueryItem(name: "contentRating[]", value: "erotica"),
            URLQueryItem(name: "contentRating[]", value: "pornographic")
        ]
        guard let url = components?.url else { return nil }

        do {
            let data = try await performGet(url: url)
            let decoded = try JSONDecoder().decode(MDMangaSearchResponse.self, from: data)
            if let alId = item.anilistId {
                let alStr = String(alId)
                if let exact = decoded.data.first(where: { $0.attributes.links?["al"] == alStr }) {
                    return exact.id
                }
            }
            let targetLower = item.title.lowercased()
            if let titleMatch = decoded.data.first(where: { manga in
                (manga.attributes.title?.values ?? [:].values).contains { $0.lowercased() == targetLower }
            }) {
                return titleMatch.id
            }
            return decoded.data.first?.id
        } catch {
            return nil
        }
    }

    private func fetchBatchChapters(for map: [String: MediaItem], includeAdult: Bool) async -> [MangaDropItem] {
        var components = URLComponents(string: "\(baseURL)/chapter")
        var queryItems: [URLQueryItem] = map.keys.map { URLQueryItem(name: "manga[]", value: $0) }
        queryItems.append(contentsOf: [
            URLQueryItem(name: "translatedLanguage[]", value: "en"),
            URLQueryItem(name: "order[publishAt]", value: "desc"),
            URLQueryItem(name: "limit", value: "60"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive")
        ])
        if includeAdult {
            queryItems.append(contentsOf: [
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic")
            ])
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { return [] }

        do {
            let data = try await performGet(url: url)
            let decoded = try JSONDecoder().decode(MDChapterListResponse.self, from: data)
            var seen = Set<String>()
            var drops: [MangaDropItem] = []

            for chapter in decoded.data {
                guard let mangaRel = chapter.relationships?.first(where: { $0.type == "manga" }),
                      let item = map[mangaRel.id] else { continue }

                let chNumStr = chapter.attributes.chapter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let chLabel = chNumStr.isEmpty ? "Oneshot" : "Ch \(chNumStr)"
                let dedupeKey = "\(mangaRel.id)-\(chLabel)"
                guard seen.insert(dedupeKey).inserted else { continue }

                let published = parseISO8601(chapter.attributes.publishAt ?? chapter.attributes.readableAt)
                let cleanTitle = chapter.attributes.title?.trimmingCharacters(in: .whitespacesAndNewlines)

                drops.append(
                    MangaDropItem(
                        id: "md-lib-\(chapter.id)",
                        anilistId: item.anilistId,
                        mangaDexId: mangaRel.id,
                        title: item.title,
                        chapterNumber: Double(chNumStr),
                        chapterLabel: chLabel,
                        chapterTitle: (cleanTitle?.isEmpty == false) ? cleanTitle : nil,
                        publishedAt: published,
                        coverURL: item.coverURL,
                        accentHex: item.accentHex,
                        mangaSubType: item.mangaSubType,
                        badgeText: item.badgeText,
                        userProgress: item.isInLibrary ? item.progress : nil,
                        isAdult: item.isAdult
                    )
                )
            }
            return drops.sorted { $0.publishedAt > $1.publishedAt }
        } catch {
            return []
        }
    }

    private func performGet(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Koma-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func parseISO8601(_ str: String?) -> Date {
        guard let str = str else { return Date() }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: str) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: str) ?? Date()
    }
}

// MARK: - MangaDex DTOs
private struct MDMangaSearchResponse: Decodable {
    let data: [MDMangaObj]
}

private struct MDMangaObj: Decodable {
    let id: String
    let attributes: MDMangaAttributes
}

private struct MDMangaAttributes: Decodable {
    let title: [String: String]?
    let originalLanguage: String?
    let links: [String: String]?
}

private struct MDChapterListResponse: Decodable {
    let data: [MDChapterObj]
}

private struct MDChapterObj: Decodable {
    let id: String
    let attributes: MDChapterAttributes
    let relationships: [MDRelationship]?
}

private struct MDChapterAttributes: Decodable {
    let chapter: String?
    let title: String?
    let publishAt: String?
    let readableAt: String?
}

private struct MDRelationship: Decodable {
    let id: String
    let type: String
    let attributes: MDMangaAttributes?
}

// MARK: - Notification Records & Manager
struct NotifiedTitleRecord: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let category: MediaCategory
    let anilistId: Int?
    let coverURL: String?
    let accentHex: String?
}

@MainActor
final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var animeReminderEnabled: Bool {
        didSet { UserDefaults.standard.set(animeReminderEnabled, forKey: "koma_anime_reminder_on") }
    }
    @Published var animeReminderTime: Date {
        didSet {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: animeReminderTime)
            UserDefaults.standard.set(comps.hour ?? 20, forKey: "koma_anime_reminder_hour")
            UserDefaults.standard.set(comps.minute ?? 0, forKey: "koma_anime_reminder_min")
        }
    }
    @Published var notifiedRecords: [NotifiedTitleRecord] = []

    private let recordsKey = "koma_notified_records_v1"
    private let lastChapterKey = "koma_last_notified_chapters_v1"

    override init() {
        self.animeReminderEnabled = UserDefaults.standard.bool(forKey: "koma_anime_reminder_on")
        let savedHour = UserDefaults.standard.object(forKey: "koma_anime_reminder_hour") as? Int ?? 20
        let savedMin = UserDefaults.standard.object(forKey: "koma_anime_reminder_min") as? Int ?? 0
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = savedHour
        comps.minute = savedMin
        self.animeReminderTime = Calendar.current.date(from: comps) ?? Date()

        super.init()

        if let data = UserDefaults.standard.data(forKey: recordsKey),
           let decoded = try? JSONDecoder().decode([NotifiedTitleRecord].self, from: data) {
            self.notifiedRecords = decoded
        }

        UNUserNotificationCenter.current().delegate = self
        Task { await refreshPermissionStatus() }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    var subscribedAnimeIds: [Int] {
        notifiedRecords.filter { $0.category == .anime }.compactMap { $0.anilistId }
    }

    var hasAnyAlertActive: Bool {
        animeReminderEnabled || !notifiedRecords.isEmpty
    }

    func isNotifying(id: String) -> Bool {
        notifiedRecords.contains { $0.id == id }
    }

    func isNotifying(anilistId: Int?) -> Bool {
        guard let alId = anilistId else { return false }
        return notifiedRecords.contains { $0.anilistId == alId || $0.id == "anilist-\(alId)" }
    }

    func refreshPermissionStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            await refreshPermissionStatus()
            return granted
        } catch {
            return false
        }
    }

    @discardableResult
    func toggle(record: NotifiedTitleRecord) -> Bool {
        if let idx = notifiedRecords.firstIndex(where: { $0.id == record.id }) {
            notifiedRecords.remove(at: idx)
            saveRecords()
            return false
        } else {
            notifiedRecords.insert(record, at: 0)
            saveRecords()
            return true
        }
    }

    func remove(id: String) {
        notifiedRecords.removeAll { $0.id == id }
        saveRecords()
    }

    private func saveRecords() {
        if let data = try? JSONEncoder().encode(notifiedRecords) {
            UserDefaults.standard.set(data, forKey: recordsKey)
        }
    }

    func syncDailyAnimeReminder(nextAnime: MediaItem?) {
        let center = UNUserNotificationCenter.current()
        let reminderId = "koma.daily.anime.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [reminderId])

        guard animeReminderEnabled else { return }

        let content = UNMutableNotificationContent()
        content.title = "Time to Watch Anime"
        if let anime = nextAnime {
            content.body = "Continue \(anime.title) (\(anime.progressText)). Your next episode is waiting!"
        } else {
            content.body = "Open Koma and catch an episode from your anime watchlist."
        }
        content.sound = .default

        let comps = Calendar.current.dateComponents([.hour, .minute], from: animeReminderTime)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        let request = UNNotificationRequest(identifier: reminderId, content: content, trigger: trigger)
        center.add(request)
    }

    func syncAnimeEpisodeNotifications(
        library: [MediaItem],
        schedule: [ScheduleItem],
        globalSchedule: [ScheduleItem]
    ) {
        let center = UNUserNotificationCenter.current()
        let subscribedIds = Set(subscribedAnimeIds)

        center.getPendingNotificationRequests { pending in
            let oldIds = pending
                .map { $0.identifier }
                .filter { $0.hasPrefix("koma.ep.") }
            center.removePendingNotificationRequests(withIdentifiers: oldIds)

            guard !subscribedIds.isEmpty else { return }

            let now = Date()
            var candidateEntries: [ScheduleItem] = []

            for entry in (schedule + globalSchedule) {
                if let alId = entry.anilistId, subscribedIds.contains(alId), entry.airingAt > now {
                    candidateEntries.append(entry)
                }
            }

            for item in library where item.category == .anime {
                if let alId = item.anilistId,
                   subscribedIds.contains(alId),
                   let airDate = item.nextAiringAt,
                   let nextEp = item.nextAiringEpisode,
                   airDate > now {
                    candidateEntries.append(
                        ScheduleItem(
                            id: "al-next-\(alId)-\(nextEp)",
                            anilistId: alId,
                            tmdbId: nil,
                            traktId: nil,
                            title: item.title,
                            episodeLabel: "Ep \(nextEp)",
                            airingAt: airDate,
                            category: .anime,
                            coverURL: item.coverURL,
                            accentHex: item.accentHex
                        )
                    )
                }
            }

            var seen = Set<String>()
            var scheduledCount = 0
            for entry in candidateEntries.sorted(by: { $0.airingAt < $1.airingAt }) {
                guard scheduledCount < 45 else { break }
                let dedupe = "\(entry.anilistId ?? 0)-\(entry.episodeLabel)"
                guard seen.insert(dedupe).inserted else { continue }

                let content = UNMutableNotificationContent()
                content.title = "New Episode Aired"
                content.body = "\(entry.title) · \(entry.episodeLabel) is out now!"
                content.sound = .default

                let comps = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second],
                    from: entry.airingAt
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let reqId = "koma.ep.\(entry.anilistId ?? 0).\(entry.episodeLabel.replacingOccurrences(of: " ", with: ""))"
                center.add(UNNotificationRequest(identifier: reqId, content: content, trigger: trigger))
                scheduledCount += 1
            }
        }
    }

    func notifyNewMangaDrops(_ drops: [MangaDropItem]) {
        guard authorizationStatus == .authorized else { return }
        let subscribedMangaIds = Set(
            notifiedRecords
                .filter { $0.category == .manga }
                .compactMap { $0.anilistId }
        )
        guard !subscribedMangaIds.isEmpty else { return }

        var lastNotified = (UserDefaults.standard.dictionary(forKey: lastChapterKey) as? [String: Double]) ?? [:]
        let center = UNUserNotificationCenter.current()
        let oneDayAgo = Date().addingTimeInterval(-86_400)

        var latestByManga: [Int: MangaDropItem] = [:]
        for drop in drops {
            guard let alId = drop.anilistId,
                  subscribedMangaIds.contains(alId),
                  let chNum = drop.chapterNumber else { continue }
            if let existing = latestByManga[alId], let existingNum = existing.chapterNumber {
                if chNum > existingNum { latestByManga[alId] = drop }
            } else {
                latestByManga[alId] = drop
            }
        }

        for (alId, drop) in latestByManga {
            guard let chNum = drop.chapterNumber else { continue }
            let key = String(alId)
            let prevNotified = lastNotified[key]
            let baseline = max(Double(drop.userProgress ?? 0), prevNotified ?? 0)

            let shouldAlert: Bool
            if prevNotified == nil {
                shouldAlert = (drop.userProgress != nil && chNum > baseline) || drop.publishedAt > oneDayAgo
            } else {
                shouldAlert = chNum > baseline
            }

            if shouldAlert {
                let content = UNMutableNotificationContent()
                content.title = "New Chapter Dropped"
                content.body = "\(drop.title) · \(drop.chapterLabel) is out now!"
                content.sound = .default

                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.5, repeats: false)
                let reqId = "koma.manga.\(alId).\(chNum)"
                center.add(UNNotificationRequest(identifier: reqId, content: content, trigger: trigger))
            }

            if chNum > (prevNotified ?? 0) {
                lastNotified[key] = chNum
            }
        }

        UserDefaults.standard.set(lastNotified, forKey: lastChapterKey)
    }

    func sendTestNotification() async {
        let granted = await requestPermission()
        guard granted else { return }

        let content = UNMutableNotificationContent()
        content.title = "Koma Alerts Ready"
        content.body = "Your anime watch reminders and new episode/chapter alerts are working!"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        let req = UNNotificationRequest(identifier: "koma.test.\(UUID().uuidString)", content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(req)
    }
}

// MARK: - Notifications & Reminders Sheet
struct NotificationsCenterSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @State private var libraryFilter = ""

    private var animeAndMangaLibrary: [MediaItem] {
        let items = store.library.filter { $0.category == .anime || $0.category == .manga }
        let sorted = items.sorted { $0.updatedAt > $1.updatedAt }
        guard !libraryFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return sorted
        }
        return sorted.filter { $0.title.localizedCaseInsensitiveContains(libraryFilter) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: store.quickTrackItem?.coverURL,
                    accentHex: store.quickTrackItem?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if store.notifications.authorizationStatus != .authorized {
                            permissionBanner
                        }
                        dailyReminderCard
                        subscribedListSection
                        libraryPickerSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Alerts & Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await store.notifications.refreshPermissionStatus()
            }
        }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Enable iPhone Notifications", systemImage: "bell.badge.fill")
                .font(.headline)
                .foregroundStyle(.pink)
            Text("Allow notifications so Koma can remind you to watch anime and alert you when new episodes or chapters drop.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    let granted = await store.notifications.requestPermission()
                    if granted {
                        store.syncNotifications()
                        store.showToast("Notifications enabled")
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        await UIApplication.shared.open(url)
                    }
                }
            } label: {
                Text(store.notifications.authorizationStatus == .denied ? "Open iOS Settings" : "Allow Notifications")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.pink.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlass(cornerRadius: 20)
    }

    private var dailyReminderCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Daily Watch Anime Reminder", systemImage: "tv.and.mediabox")
                .font(.headline)

            Toggle("Remind me to watch anime", isOn: Binding(
                get: { store.notifications.animeReminderEnabled },
                set: { newValue in
                    Task {
                        if newValue {
                            _ = await store.notifications.requestPermission()
                        }
                        store.notifications.animeReminderEnabled = newValue
                        store.syncNotifications()
                    }
                }
            ))
            .tint(.pink)

            if store.notifications.animeReminderEnabled {
                DatePicker(
                    "Reminder Time",
                    selection: Binding(
                        get: { store.notifications.animeReminderTime },
                        set: { newDate in
                            store.notifications.animeReminderTime = newDate
                            store.syncNotifications()
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            }

            Divider()

            Button {
                Task {
                    await store.notifications.sendTestNotification()
                    store.showToast("Test alert arriving in 5 seconds...")
                }
            } label: {
                HStack {
                    Image(systemName: "paperplane.fill")
                    Text("Send Test Notification (5s)")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlass(cornerRadius: 20)
    }

    private var subscribedListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Subscribed Titles (\(store.notifications.notifiedRecords.count))")
                    .font(.headline)
                Spacer()
            }

            if store.notifications.notifiedRecords.isEmpty {
                Text("Tap the bell icon on any anime or manga below—or in Search and Schedule—to get notified about new episodes and chapter drops.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(cornerRadius: 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.notifications.notifiedRecords) { rec in
                        HStack(spacing: 10) {
                            PosterImage(urlString: rec.coverURL, cornerRadius: 8)
                                .frame(width: 36, height: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(rec.category == .anime ? "Alerts on new aired episodes" : "Alerts on new chapter drops")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                store.notifications.remove(id: rec.id)
                                store.syncNotifications()
                            } label: {
                                Image(systemName: "bell.slash.fill")
                                    .foregroundStyle(.pink)
                                    .frame(width: 32, height: 32)
                                    .background(Color.pink.opacity(0.15), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .liquidGlass(cornerRadius: 16)
                    }
                }
            }
        }
    }

    private var libraryPickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose from Your Library")
                .font(.headline)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter anime & manga...", text: $libraryFilter)
                    .textFieldStyle(.plain)
            }
            .padding(11)
            .liquidGlass(cornerRadius: 14)

            LazyVStack(spacing: 8) {
                ForEach(animeAndMangaLibrary.prefix(40)) { item in
                    let isOn = store.isNotifying(item)
                    HStack(spacing: 10) {
                        PosterImage(urlString: item.coverURL, cornerRadius: 8)
                            .frame(width: 36, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("\(item.badgeText) · \(item.progressText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Task { await store.toggleNotifications(for: item) }
                        } label: {
                            Image(systemName: isOn ? "bell.fill" : "bell")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 34, height: 34)
                                .background(isOn ? Color.pink : Color.primary.opacity(0.1), in: Circle())
                                .foregroundStyle(isOn ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .liquidGlass(cornerRadius: 16)
                }
            }
        }
    }
}
