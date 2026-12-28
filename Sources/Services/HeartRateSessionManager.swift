import AVFoundation
import Foundation
import HealthKit
import Observation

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

    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var activeQuery: HKAnchoredObjectQuery?
    @ObservationIgnored private var activeWorkoutSession: NSObject?
    @ObservationIgnored private var activeMeta: (anilistId: Int, episodeNumber: Int, animeTitle: String)?
    @ObservationIgnored private var activeSamples: [HeartRateSample] = []
    @ObservationIgnored private var timeProvider: (@MainActor () -> Double)?
    @ObservationIgnored private let storageURL: URL

    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: "koma_hr_graph_enabled")
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.storageURL = appSupport.appendingPathComponent("KomaHeartRateGraphs.json")
        loadSummaries()
    }

    func summary(anilistId: Int?, episodeNumber: Int) -> EpisodeHeartRateSummary? {
        guard let anilistId else { return nil }
        return summaries["\(anilistId)-ep\(episodeNumber)"]
    }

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
            statusNote = "HealthKit is not available on this device. Heart rate tracking requires a supported iPhone/iPad with HealthKit."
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
            statusNote = "HealthKit requires a signed HealthKit entitlement (unavailable on free sideloaded builds)."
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

        // On iOS 26+, attempt to start a temporary local HKWorkoutSession dynamically
        // so AirPods Pro 3 continue high-frequency heart rate sampling. Always discarded on stop.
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
                    self?.statusNote = "HealthKit requires a signed HealthKit entitlement (unavailable on free sideloaded builds)."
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

        let bpms = samplesCopy.map(\.bpm)
        let avg = bpms.reduce(0, +) / Double(bpms.count)
        let peak = bpms.max() ?? avg
        let sortedBPMs = bpms.sorted()
        let baseline = sortedBPMs[sortedBPMs.count / 2]

        // Find top 1–3 spikes spaced at least 20 seconds apart
        let rankedCandidates = samplesCopy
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
            ?? samplesCopy.max(by: { $0.bpm < $1.bpm }).map {
                HeartRateSpike(timestampSeconds: $0.timestampSeconds, bpm: $0.bpm, deltaAboveBaseline: max(0, $0.bpm - baseline))
            }

        let effectiveDuration = max(durationSeconds, samplesCopy.last?.timestampSeconds ?? 0)
        let summary = EpisodeHeartRateSummary(
            anilistId: meta.anilistId,
            episodeNumber: meta.episodeNumber,
            animeTitle: meta.animeTitle,
            durationSeconds: effectiveDuration,
            samples: samplesCopy,
            averageBPM: avg,
            peakBPM: peak,
            baselineBPM: baseline,
            biggestSpike: biggest,
            topSpikes: chosenSpikes.isEmpty ? (biggest.map { [$0] } ?? []) : chosenSpikes,
            recordedAt: Date()
        )

        summaries[summary.id] = summary
        saveSummaries()
        return summary
    }

    func discardCurrentSession() {
        stopQueryAndDiscardWorkout()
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
