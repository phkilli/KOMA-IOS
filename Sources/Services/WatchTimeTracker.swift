import Foundation
import Observation

struct DailyWatchUsage: Codable, Hashable, Sendable {
    var animeSeconds: Int
    var mangaSeconds: Int

    init(animeSeconds: Int = 0, mangaSeconds: Int = 0) {
        self.animeSeconds = animeSeconds
        self.mangaSeconds = mangaSeconds
    }
}

struct DeviceWatchTimeSnapshot: Codable, Hashable, Sendable {
    var deviceId: String
    var totalAnimeSeconds: Int
    var totalMangaSeconds: Int
    var daily: [String: DailyWatchUsage]
    var updatedAt: Date
}

struct WatchTimeSyncPayload: Codable, Hashable, Sendable {
    var devices: [String: DeviceWatchTimeSnapshot]
}

private actor WatchTimeDiskWriter {
    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func write(_ payload: WatchTimeSyncPayload) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

@Observable
@MainActor
final class WatchTimeTracker {
    static let shared = WatchTimeTracker()

    private static let deviceIdDefaultsKey = "koma_watch_time_device_id_v1"

    let deviceId: String
    private(set) var devices: [String: DeviceWatchTimeSnapshot] = [:]

    @ObservationIgnored private let storageURL: URL
    @ObservationIgnored private let diskWriter: WatchTimeDiskWriter
    @ObservationIgnored private var unsavedTicks: Int = 0

    init() {
        if let existing = UserDefaults.standard.string(forKey: Self.deviceIdDefaultsKey), !existing.isEmpty {
            self.deviceId = existing
        } else {
            let generated = UUID().uuidString
            UserDefaults.standard.set(generated, forKey: Self.deviceIdDefaultsKey)
            self.deviceId = generated
        }

        let fm = FileManager.default
        let appSupport = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)

        let file = appSupport.appendingPathComponent("KomaWatchTime.json")
        self.storageURL = file
        self.diskWriter = WatchTimeDiskWriter(fileURL: file)

        if let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(WatchTimeSyncPayload.self, from: data) {
                self.devices = decoded.devices
            }
        }

        if self.devices[self.deviceId] == nil {
            self.devices[self.deviceId] = DeviceWatchTimeSnapshot(
                deviceId: self.deviceId,
                totalAnimeSeconds: 0,
                totalMangaSeconds: 0,
                daily: [:],
                updatedAt: Date.distantPast
            )
        }
    }

    // MARK: - Active Time Recording

    func recordAnimeActiveSecond(count: Int = 1) {
        guard count > 0 else { return }
        let now = Date()
        let key = Self.dayKey(for: now)
        var snap = devices[deviceId] ?? DeviceWatchTimeSnapshot(
            deviceId: deviceId,
            totalAnimeSeconds: 0,
            totalMangaSeconds: 0,
            daily: [:],
            updatedAt: now
        )
        snap.totalAnimeSeconds += count
        var day = snap.daily[key] ?? DailyWatchUsage()
        day.animeSeconds += count
        snap.daily[key] = day
        snap.updatedAt = now
        devices[deviceId] = snap

        unsavedTicks += 1
        if unsavedTicks >= 10 {
            flushNow()
        }
    }

    func recordMangaActiveSecond(count: Int = 1) {
        guard count > 0 else { return }
        let now = Date()
        let key = Self.dayKey(for: now)
        var snap = devices[deviceId] ?? DeviceWatchTimeSnapshot(
            deviceId: deviceId,
            totalAnimeSeconds: 0,
            totalMangaSeconds: 0,
            daily: [:],
            updatedAt: now
        )
        snap.totalMangaSeconds += count
        var day = snap.daily[key] ?? DailyWatchUsage()
        day.mangaSeconds += count
        snap.daily[key] = day
        snap.updatedAt = now
        devices[deviceId] = snap

        unsavedTicks += 1
        if unsavedTicks >= 10 {
            flushNow()
        }
    }

    func flushNow() {
        unsavedTicks = 0
        let snapshot = WatchTimeSyncPayload(devices: devices)
        let writer = diskWriter
        Task.detached(priority: .utility) {
            await writer.write(snapshot)
        }
    }

    // MARK: - Aggregated Totals Across All Synced Devices (iPhone + iPad)

    var totalAnimeSeconds: Int {
        devices.values.reduce(0) { $0 + max(0, $1.totalAnimeSeconds) }
    }

    var totalMangaSeconds: Int {
        devices.values.reduce(0) { $0 + max(0, $1.totalMangaSeconds) }
    }

    var todayAnimeSeconds: Int {
        let key = Self.dayKey(for: Date())
        return devices.values.reduce(0) { $0 + max(0, $1.daily[key]?.animeSeconds ?? 0) }
    }

    var todayMangaSeconds: Int {
        let key = Self.dayKey(for: Date())
        return devices.values.reduce(0) { $0 + max(0, $1.daily[key]?.mangaSeconds ?? 0) }
    }

    var thisWeekAnimeSeconds: Int {
        let keys = Self.recentDayKeys(days: 7)
        return devices.values.reduce(0) { acc, snap in
            let deviceWeek = keys.reduce(0) { $0 + max(0, snap.daily[$1]?.animeSeconds ?? 0) }
            return acc + deviceWeek
        }
    }

    var thisWeekMangaSeconds: Int {
        let keys = Self.recentDayKeys(days: 7)
        return devices.values.reduce(0) { acc, snap in
            let deviceWeek = keys.reduce(0) { $0 + max(0, snap.daily[$1]?.mangaSeconds ?? 0) }
            return acc + deviceWeek
        }
    }

    // MARK: - Formatting

    nonisolated static func formatDuration(_ totalSeconds: Int) -> String {
        guard totalSeconds > 0 else { return "0m" }
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    // MARK: - Cloud Sync (GitHub Gist)

    func exportSyncPayload() -> WatchTimeSyncPayload {
        flushNow()
        return WatchTimeSyncPayload(devices: devices)
    }

    @discardableResult
    func mergeSyncPayload(_ remote: WatchTimeSyncPayload) -> Bool {
        var changed = false
        for (devId, remoteSnap) in remote.devices {
            if var localSnap = devices[devId] {
                var mergedDaily = localSnap.daily
                for (day, remUsage) in remoteSnap.daily {
                    let cur = mergedDaily[day] ?? DailyWatchUsage()
                    let next = DailyWatchUsage(
                        animeSeconds: max(cur.animeSeconds, remUsage.animeSeconds),
                        mangaSeconds: max(cur.mangaSeconds, remUsage.mangaSeconds)
                    )
                    if next != cur {
                        mergedDaily[day] = next
                    }
                }
                let dailyAnimeSum = mergedDaily.values.reduce(0) { $0 + $1.animeSeconds }
                let dailyMangaSum = mergedDaily.values.reduce(0) { $0 + $1.mangaSeconds }
                let nextAnimeTotal = max(max(localSnap.totalAnimeSeconds, remoteSnap.totalAnimeSeconds), dailyAnimeSum)
                let nextMangaTotal = max(max(localSnap.totalMangaSeconds, remoteSnap.totalMangaSeconds), dailyMangaSum)
                let nextUpdated = max(localSnap.updatedAt, remoteSnap.updatedAt)

                if mergedDaily != localSnap.daily
                    || nextAnimeTotal != localSnap.totalAnimeSeconds
                    || nextMangaTotal != localSnap.totalMangaSeconds {
                    localSnap.daily = mergedDaily
                    localSnap.totalAnimeSeconds = nextAnimeTotal
                    localSnap.totalMangaSeconds = nextMangaTotal
                    localSnap.updatedAt = nextUpdated
                    devices[devId] = localSnap
                    changed = true
                }
            } else {
                devices[devId] = remoteSnap
                changed = true
            }
        }
        if changed {
            flushNow()
        }
        return changed
    }

    // MARK: - Date Helpers

    private static func dayKey(for date: Date) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    private static func recentDayKeys(days: Int) -> [String] {
        let cal = Calendar.current
        let now = Date()
        return (0..<max(1, days)).compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: now).map { dayKey(for: $0) }
        }
    }
}
