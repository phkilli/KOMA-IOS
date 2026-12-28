import AVFoundation
import Foundation
import HealthKit
import Observation
import UIKit

// MARK: - Models

struct HeartRateSample: Codable, Hashable, Sendable, Identifiable {
    var id: Double { timestampSeconds }
    let timestampSeconds: Double
    let bpm: Double
}

struct HeartRateSpike: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(Int(timestampSeconds.rounded()))-\(Int(bpm.rounded()))" }
    let timestampSeconds: Double
    let bpm: Double
    let deltaAboveBaseline: Double
}

struct EpisodePlaybackWindow: Codable, Hashable, Sendable {
    let anilistId: Int
    let episodeNumber: Int
    let animeTitle: String
    let startDate: Date
    let endDate: Date
    let durationSeconds: Double
}

struct EpisodeHeartRateSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(anilistId)-ep\(episodeNumber)" }
    let anilistId: Int
    let episodeNumber: Int
    let animeTitle: String
    let durationSeconds: Double
    let samples: [HeartRateSample]
    let averageBPM: Double
    let peakBPM: Double
    let baselineBPM: Double
    let biggestSpike: HeartRateSpike?
    let topSpikes: [HeartRateSpike]
    let recordedAt: Date
}

// MARK: - Manager

@MainActor
@Observable
final class HeartRateSessionManager {
    static let shared = HeartRateSessionManager()

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "koma_hr_graph_enabled")
            if !isEnabled {
                discardCurrentSession()
            }
        }
    }

    private(set) var statusNote: String? = nil
    private(set) var isRecording: Bool = false
    private(set) var latestBPM: Double? = nil
    private(set) var summaries: [String: EpisodeHeartRateSummary] = [:]
    private(set) var lastPlaybackWindow: EpisodePlaybackWindow? = nil
    var presentedSummary: EpisodeHeartRateSummary? = nil

    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var activeQuery: HKAnchoredObjectQuery?
    @ObservationIgnored private var activeWorkoutSession: NSObject?
    @ObservationIgnored private var activeMeta: (anilistId: Int, episodeNumber: Int, animeTitle: String)?
    @ObservationIgnored private var activeSamples: [HeartRateSample] = []
    @ObservationIgnored private var timeProvider: (@MainActor () -> Double)?
    @ObservationIgnored private let storageURL: URL
    @ObservationIgnored private let windowStorageKey = "koma_hr_pending_window"
    @ObservationIgnored private let lastWindowStorageKey = "koma_hr_last_window"

    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: "koma_hr_graph_enabled")
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.storageURL = appSupport.appendingPathComponent("KomaHeartRateGraphs.json")
        loadSummaries()
        loadLastWindow()
    }

    func summary(anilistId: Int?, episodeNumber: Int) -> EpisodeHeartRateSummary? {
        guard let anilistId else { return nil }
        return summaries["\(anilistId)-ep\(episodeNumber)"]
    }

    // MARK: - Playback Window & Apple Shortcuts Free Bridge

    func recordEpisodePlaybackWindow(
        anilistId: Int,
        episodeNumber: Int,
        animeTitle: String,
        startDate: Date,
        endDate: Date,
        durationSeconds: Double
    ) {
        let safeEnd = max(endDate, startDate.addingTimeInterval(1))
        let window = EpisodePlaybackWindow(
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            animeTitle: animeTitle,
            startDate: startDate,
            endDate: safeEnd,
            durationSeconds: max(durationSeconds, safeEnd.timeIntervalSince(startDate))
        )
        lastPlaybackWindow = window
        if let data = try? JSONEncoder().encode(window) {
            UserDefaults.standard.set(data, forKey: lastWindowStorageKey)
        }
    }

    func makeShortcutImportURL(startDate: Date, endDate: Date) -> URL? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let inputText = "\(iso.string(from: startDate))|\(iso.string(from: endDate))"

        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: "KomaHeartRate"),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: inputText)
        ]
        return components.url
    }

    func launchShortcutImport(for overrideWindow: EpisodePlaybackWindow? = nil) {
        let targetWindow: EpisodePlaybackWindow
        if let overrideWindow {
            targetWindow = overrideWindow
        } else if let lastPlaybackWindow {
            targetWindow = lastPlaybackWindow
        } else {
            let end = Date()
            let start = end.addingTimeInterval(-25 * 60)
            targetWindow = EpisodePlaybackWindow(
                anilistId: 0,
                episodeNumber: 1,
                animeTitle: "Recent Playback",
                startDate: start,
                endDate: end,
                durationSeconds: 25 * 60
            )
        }

        if let data = try? JSONEncoder().encode(targetWindow) {
            UserDefaults.standard.set(data, forKey: windowStorageKey)
        }

        guard let url = makeShortcutImportURL(startDate: targetWindow.startDate, endDate: targetWindow.endDate) else {
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "koma",
              url.host?.lowercased() == "heartrate" else {
            return false
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let rawData = components?.queryItems?.first(where: { $0.name == "data" })?.value else {
            statusNote = "Shortcut returned no heart rate data."
            return true
        }

        let window = loadPendingWindow() ?? lastPlaybackWindow ?? EpisodePlaybackWindow(
            anilistId: 0,
            episodeNumber: 1,
            animeTitle: "Imported Episode",
            startDate: Date().addingTimeInterval(-25 * 60),
            endDate: Date(),
            durationSeconds: 25 * 60
        )

        let parsed = Self.parseShortcutSamples(rawData: rawData, relativeTo: window.startDate)
        guard !parsed.isEmpty else {
            statusNote = "No valid heart rate samples found in Shortcut output."
            return true
        }

        let summary = buildSummary(
            anilistId: window.anilistId,
            episodeNumber: window.episodeNumber,
            animeTitle: window.animeTitle,
            durationSeconds: max(window.durationSeconds, parsed.last?.timestampSeconds ?? 0),
            samples: parsed
        )

        summaries[summary.id] = summary
        saveSummaries()
        statusNote = nil
        UserDefaults.standard.removeObject(forKey: windowStorageKey)
        presentedSummary = summary
        return true
    }

    nonisolated static func parseShortcutSamples(rawData: String, relativeTo startDate: Date) -> [HeartRateSample] {
        let decoded = rawData.removingPercentEncoding ?? rawData
        let entries = decoded.split(whereSeparator: { $0 == ";" || $0 == "\n" })

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        let fallbackFormatters: [DateFormatter] = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss Z"
        ].map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            return df
        }

        var results: [HeartRateSample] = []
        for entry in entries {
            let parts = entry.split(separator: ",", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2,
                  let bpm = Double(parts[1]),
                  bpm.isFinite, bpm >= 30, bpm <= 240 else {
                continue
            }

            let tsToken = parts[0]
            let relativeSeconds: Double
            if let numeric = Double(tsToken) {
                if numeric > 1_000_000_000 {
                    // Unix epoch seconds
                    relativeSeconds = max(0, numeric - startDate.timeIntervalSince1970)
                } else {
                    // Already relative seconds
                    relativeSeconds = max(0, numeric)
                }
            } else if let date = isoWithFrac.date(from: tsToken)
                        ?? isoPlain.date(from: tsToken)
                        ?? fallbackFormatters.lazy.compactMap({ $0.date(from: tsToken) }).first {
                relativeSeconds = max(0, date.timeIntervalSince(startDate))
            } else {
                continue
            }

            results.append(HeartRateSample(timestampSeconds: relativeSeconds, bpm: bpm))
        }

        return results.sorted { $0.timestampSeconds < $1.timestampSeconds }
    }

    // MARK: - Direct HealthKit Session (Optional when Signed Entitlement Exists)

    func isBluetoothAudioConnected() -> Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { port in
            port.portType == .bluetoothA2DP
                || port.portType == .bluetoothHFP
                || port.portType == .bluetoothLE
        }
    }

    func requestAuthorizationIfNeeded() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else {
            statusNote = "HealthKit is unavailable on this device. Use \"Import via Apple Shortcuts (Free)\" below instead."
            return false
        }
        guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else {
            statusNote = "Heart rate type is unavailable on this OS version."
            return false
        }

        do {
            try await healthStore.requestAuthorization(toShare: [], read: [hrType])
            statusNote = nil
            return true
        } catch {
            statusNote = "HealthKit requires a signed entitlement. Use \"Import via Apple Shortcuts (Free)\" below instead."
            return false
        }
    }

    func startEpisodeSession(
        anilistId: Int,
        episodeNumber: Int,
        animeTitle: String,
        currentTimeProvider: @escaping @MainActor () -> Double
    ) {
        discardCurrentSession()

        guard isEnabled,
              HKHealthStore.isHealthDataAvailable(),
              isBluetoothAudioConnected(),
              let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else {
            return
        }

        let startDate = Date()
        activeMeta = (anilistId, episodeNumber, animeTitle)
        activeSamples = []
        timeProvider = currentTimeProvider
        latestBPM = nil

        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            startTemporaryWorkoutSessionIfAvailable()
        }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: nil, options: .strictStartDate)
        let query = HKAnchoredObjectQuery(
            type: hrType,
            predicate: predicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, _, _, error in
            if error != nil {
                Task { @MainActor [weak self] in
                    self?.statusNote = "HealthKit requires a signed entitlement. Use \"Import via Apple Shortcuts (Free)\" below instead."
                    self?.discardCurrentSession()
                }
                return
            }
            self?.ingestHealthSamples(samples)
        }

        query.updateHandler = { [weak self] _, samples, _, _, error in
            guard error == nil else { return }
            self?.ingestHealthSamples(samples)
        }

        activeQuery = query
        isRecording = true
        healthStore.execute(query)
    }

    private nonisolated func ingestHealthSamples(_ samples: [HKSample]?) {
        guard let quantitySamples = samples as? [HKQuantitySample], !quantitySamples.isEmpty else { return }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let bpms = quantitySamples.map { $0.quantity.doubleValue(for: unit) }.filter { $0.isFinite && $0 >= 30 && $0 <= 240 }
        guard !bpms.isEmpty else { return }

        Task { @MainActor [weak self] in
            guard let self, self.isRecording else { return }
            let ts = max(0, self.timeProvider?() ?? 0)
            for bpm in bpms {
                self.activeSamples.append(HeartRateSample(timestampSeconds: ts, bpm: bpm))
                self.latestBPM = bpm
            }
        }
    }

    func finishEpisodeSession(durationSeconds: Double) -> EpisodeHeartRateSummary? {
        guard let meta = activeMeta else {
            discardCurrentSession()
            return nil
        }

        let samplesCopy = activeSamples.sorted { $0.timestampSeconds < $1.timestampSeconds }
        stopQueryAndDiscardWorkout()

        guard samplesCopy.count >= 2 else {
            return nil
        }

        let summary = buildSummary(
            anilistId: meta.anilistId,
            episodeNumber: meta.episodeNumber,
            animeTitle: meta.animeTitle,
            durationSeconds: durationSeconds,
            samples: samplesCopy
        )

        summaries[summary.id] = summary
        saveSummaries()
        return summary
    }

    func discardCurrentSession() {
        stopQueryAndDiscardWorkout()
    }

    private func buildSummary(
        anilistId: Int,
        episodeNumber: Int,
        animeTitle: String,
        durationSeconds: Double,
        samples: [HeartRateSample]
    ) -> EpisodeHeartRateSummary {
        let sortedSamples = samples.sorted { $0.timestampSeconds < $1.timestampSeconds }
        let bpms = sortedSamples.map(\.bpm)
        let avg = bpms.reduce(0, +) / Double(max(1, bpms.count))
        let peak = bpms.max() ?? avg
        let sortedBPMs = bpms.sorted()
        let baseline = sortedBPMs[sortedBPMs.count / 2]

        let rankedCandidates = sortedSamples
            .map { HeartRateSpike(timestampSeconds: $0.timestampSeconds, bpm: $0.bpm, deltaAboveBaseline: $0.bpm - baseline) }
            .filter { $0.deltaAboveBaseline >= 2.0 }
            .sorted { $0.deltaAboveBaseline > $1.deltaAboveBaseline }

        var chosenSpikes: [HeartRateSpike] = []
        for candidate in rankedCandidates {
            if chosenSpikes.count >= 3 { break }
            if chosenSpikes.allSatisfy({ abs($0.timestampSeconds - candidate.timestampSeconds) >= 20 }) {
                chosenSpikes.append(candidate)
            }
        }
        chosenSpikes.sort { $0.timestampSeconds < $1.timestampSeconds }

        let biggest = chosenSpikes.max(by: { $0.deltaAboveBaseline < $1.deltaAboveBaseline })
            ?? sortedSamples.max(by: { $0.bpm < $1.bpm }).map {
                HeartRateSpike(timestampSeconds: $0.timestampSeconds, bpm: $0.bpm, deltaAboveBaseline: max(0, $0.bpm - baseline))
            }

        let effectiveDuration = max(durationSeconds, sortedSamples.last?.timestampSeconds ?? 0)
        return EpisodeHeartRateSummary(
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            animeTitle: animeTitle,
            durationSeconds: effectiveDuration,
            samples: sortedSamples,
            averageBPM: avg,
            peakBPM: peak,
            baselineBPM: baseline,
            biggestSpike: biggest,
            topSpikes: chosenSpikes.isEmpty ? (biggest.map { [$0] } ?? []) : chosenSpikes,
            recordedAt: Date()
        )
    }

    private func stopQueryAndDiscardWorkout() {
        if let q = activeQuery {
            healthStore.stop(q)
            activeQuery = nil
        }
        if let session = activeWorkoutSession {
            let discardSel = NSSelectorFromString("discardWorkout")
            let endSel = NSSelectorFromString("end")
            if session.responds(to: discardSel) {
                _ = session.perform(discardSel)
            } else if session.responds(to: endSel) {
                _ = session.perform(endSel)
            }
            activeWorkoutSession = nil
        }
        activeMeta = nil
        activeSamples = []
        timeProvider = nil
        isRecording = false
        latestBPM = nil
    }

    private func startTemporaryWorkoutSessionIfAvailable() {
        guard let sessionClass = NSClassFromString("HKWorkoutSession") as? NSObject.Type else {
            return
        }
        let config = HKWorkoutConfiguration()
        config.activityType = .other
        config.locationType = .indoor

        let initSel = NSSelectorFromString("initWithHealthStore:configuration:error:")
        guard sessionClass.instancesRespond(to: initSel) else { return }

        typealias InitIMP = @convention(c) (AnyObject, Selector, HKHealthStore, HKWorkoutConfiguration, NSErrorPointer) -> AnyObject?
        guard let alloc = sessionClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return }
        let method = class_getInstanceMethod(sessionClass, initSel)
        guard let method else { return }
        let imp = unsafeBitCast(method_getImplementation(method), to: InitIMP.self)
        var nsError: NSError? = nil
        if let created = imp(alloc, initSel, healthStore, config, &nsError) as? NSObject, nsError == nil {
            let startSel = NSSelectorFromString("startActivityWithDate:")
            if created.responds(to: startSel) {
                _ = created.perform(startSel, with: Date())
            }
            activeWorkoutSession = created
        }
    }

    // MARK: - Persistence

    private func loadPendingWindow() -> EpisodePlaybackWindow? {
        guard let data = UserDefaults.standard.data(forKey: windowStorageKey) else { return nil }
        return try? JSONDecoder().decode(EpisodePlaybackWindow.self, from: data)
    }

    private func loadLastWindow() {
        guard let data = UserDefaults.standard.data(forKey: lastWindowStorageKey) else { return }
        lastPlaybackWindow = try? JSONDecoder().decode(EpisodePlaybackWindow.self, from: data)
    }

    private func loadSummaries() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: EpisodeHeartRateSummary].self, from: data) {
            summaries = decoded
        }
    }

    private func saveSummaries() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(summaries) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}
