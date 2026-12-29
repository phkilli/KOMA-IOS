import AVFoundation
import Foundation
import Network
import Observation
import UserNotifications

// MARK: - Background Transfer Models

enum BackgroundTransferKind: String, Codable, Sendable {
    case directVideo
    case hlsStream
    case mangaChapter
    case subtitle
}

enum BackgroundTransferStatus: String, Codable, Sendable {
    case queued
    case downloading
    case paused
    case completed
    case failed
}

struct BackgroundTransferRecord: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let kind: BackgroundTransferKind
    let sourceURLString: String
    let headers: [String: String]
    let destinationRelativePath: String
    var status: BackgroundTransferStatus
    var progress: Double
    var bytesDownloaded: Int64
    var totalBytes: Int64
    var speedBytesPerSecond: Double
    var isPinned: Bool
    var errorMessage: String?
    var createdAt: Date
}

// MARK: - True iOS Background Download Engine (Zero Paid Entitlements / Zero sharedContainerIdentifier)

@MainActor
@Observable
final class BackgroundDownloadManager: NSObject {
    static let shared = BackgroundDownloadManager()
    static let directSessionIdentifier = "com.koma.bgdownloads"
    static let hlsSessionIdentifier = "com.koma.bghls"

    var wifiOnly: Bool {
        didSet {
            UserDefaults.standard.set(wifiOnly, forKey: "koma_bgdl_wifi_only")
            if !wifiOnly { pumpQueue() }
        }
    }

    var maxConcurrency: Int {
        didSet {
            let clamped = min(max(maxConcurrency, 1), 3)
            if maxConcurrency != clamped { maxConcurrency = clamped }
            UserDefaults.standard.set(clamped, forKey: "koma_bgdl_max_concurrency")
            pumpQueue()
        }
    }

    var notifyOnBatchCompletion: Bool {
        didSet { UserDefaults.standard.set(notifyOnBatchCompletion, forKey: "koma_bgdl_notify_done") }
    }

    private(set) var transfers: [BackgroundTransferRecord] = []
    private(set) var isOnWiFi: Bool = true
    private(set) var isOnline: Bool = true

    @ObservationIgnored private var bgSession: URLSession!
    @ObservationIgnored private var hlsSession: AVAssetDownloadURLSession!
    @ObservationIgnored private var activeTasks: [String: URLSessionTask] = [:]
    @ObservationIgnored private var backgroundCompletionHandlers: [String: () -> Void] = [:]
    @ObservationIgnored private var lastSpeedSamples: [String: (time: TimeInterval, bytes: Int64)] = [:]
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.koma.bgdl.netmonitor")

    @ObservationIgnored private let offlineRootURL: URL
    @ObservationIgnored private let queueManifestURL: URL
    @ObservationIgnored private let resumeDataDirURL: URL

    var activeCount: Int {
        transfers.filter { $0.status == .downloading }.count
    }

    var activeAggregateSpeedMBps: Double {
        let total = transfers.filter { $0.status == .downloading }.reduce(0.0) { $0 + $1.speedBytesPerSecond }
        return total / 1_048_576.0
    }

    var hasActiveOrQueuedTransfers: Bool {
        transfers.contains { $0.status == .downloading || $0.status == .queued }
    }

    private override init() {
        let d = UserDefaults.standard
        if d.object(forKey: "koma_bgdl_wifi_only") == nil {
            self.wifiOnly = true
        } else {
            self.wifiOnly = d.bool(forKey: "koma_bgdl_wifi_only")
        }
        let savedConc = d.integer(forKey: "koma_bgdl_max_concurrency")
        self.maxConcurrency = savedConc > 0 ? min(max(savedConc, 1), 3) : 2
        if d.object(forKey: "koma_bgdl_notify_done") == nil {
            self.notifyOnBatchCompletion = true
        } else {
            self.notifyOnBatchCompletion = d.bool(forKey: "koma_bgdl_notify_done")
        }

        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        var root = appSupport.appendingPathComponent("KomaOfflineCache", isDirectory: true)
        var resumeDir = root.appendingPathComponent("ResumeData", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fm.createDirectory(at: resumeDir, withIntermediateDirectories: true)

        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? root.setResourceValues(rv)
        try? resumeDir.setResourceValues(rv)

        self.offlineRootURL = root
        self.queueManifestURL = root.appendingPathComponent("bg_queue_manifest.json")
        self.resumeDataDirURL = resumeDir

        super.init()

        // Configure native background URLSession (explicitly NO sharedContainerIdentifier for free sideload builds)
        let directConfig = URLSessionConfiguration.background(withIdentifier: Self.directSessionIdentifier)
        directConfig.isDiscretionary = false
        directConfig.sessionSendsLaunchEvents = true
        directConfig.waitsForConnectivity = true
        self.bgSession = URLSession(configuration: directConfig, delegate: self, delegateQueue: nil)

        // Configure native HLS AVAssetDownloadURLSession (explicitly NO sharedContainerIdentifier)
        let hlsConfig = URLSessionConfiguration.background(withIdentifier: Self.hlsSessionIdentifier)
        hlsConfig.isDiscretionary = false
        hlsConfig.sessionSendsLaunchEvents = true
        self.hlsSession = AVAssetDownloadURLSession(
            configuration: hlsConfig,
            assetDownloadDelegate: self,
            delegateQueue: OperationQueue.main
        )

        loadQueueManifest()
        startNetworkMonitoring()
    }

    // MARK: - AppDelegate Background Session Wake Hook

    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        backgroundCompletionHandlers[identifier] = completionHandler
        // Touching bgSession / hlsSession guarantees reconnection on wake
        _ = bgSession
        _ = hlsSession
    }

    // MARK: - Enqueue / Pause / Resume / Cancel

    func enqueueDirectDownload(
        id: String,
        title: String,
        subtitle: String,
        kind: BackgroundTransferKind,
        url: URL,
        headers: [String: String] = [:],
        destinationRelativePath: String,
        isPinned: Bool = true
    ) {
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            if transfers[idx].status == .completed { return }
            transfers[idx].status = .queued
            transfers[idx].errorMessage = nil
        } else {
            transfers.insert(
                BackgroundTransferRecord(
                    id: id,
                    title: title,
                    subtitle: subtitle,
                    kind: kind,
                    sourceURLString: url.absoluteString,
                    headers: headers,
                    destinationRelativePath: destinationRelativePath,
                    status: .queued,
                    progress: 0,
                    bytesDownloaded: 0,
                    totalBytes: 0,
                    speedBytesPerSecond: 0,
                    isPinned: isPinned,
                    errorMessage: nil,
                    createdAt: Date()
                ),
                at: 0
            )
        }
        saveQueueManifest()
        pumpQueue()
    }

    func enqueueHLSDownload(
        id: String,
        title: String,
        subtitle: String,
        streamURL: URL,
        headers: [String: String] = [:],
        isPinned: Bool = true
    ) {
        enqueueDirectDownload(
            id: id,
            title: title,
            subtitle: subtitle,
            kind: .hlsStream,
            url: streamURL,
            headers: headers,
            destinationRelativePath: "HLS/\(id).movpkg",
            isPinned: isPinned
        )
    }

    func pauseTransfer(id: String) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        if let dlTask = activeTasks[id] as? URLSessionDownloadTask {
            let resumeFile = resumeDataURL(for: id)
            dlTask.cancel { data in
                if let data {
                    try? data.write(to: resumeFile, options: [.atomic])
                }
            }
        } else {
            activeTasks[id]?.cancel()
        }
        activeTasks.removeValue(forKey: id)
        transfers[idx].status = .paused
        transfers[idx].speedBytesPerSecond = 0
        saveQueueManifest()
        pumpQueue()
    }

    func resumeTransfer(id: String) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].status = .queued
        transfers[idx].errorMessage = nil
        saveQueueManifest()
        pumpQueue()
    }

    func cancelTransfer(id: String) {
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: resumeDataURL(for: id))
        transfers.removeAll { $0.id == id }
        saveQueueManifest()
        pumpQueue()
    }

    func togglePin(id: String) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].isPinned.toggle()
        saveQueueManifest()
    }

    func clearCompletedTransfers() {
        transfers.removeAll { $0.status == .completed }
        saveQueueManifest()
    }

    func localFileURL(for transfer: BackgroundTransferRecord) -> URL? {
        let target = offlineRootURL.appendingPathComponent(transfer.destinationRelativePath)
        return FileManager.default.fileExists(atPath: target.path) ? target : nil
    }

    // MARK: - Scheduler

    private func pumpQueue() {
        guard isOnline, (!wifiOnly || isOnWiFi) else { return }
        let running = activeTasks.count
        let slots = max(0, maxConcurrency - running)
        guard slots > 0 else { return }

        var started = 0
        for idx in transfers.indices {
            guard started < slots else { break }
            guard transfers[idx].status == .queued else { continue }
            let record = transfers[idx]
            guard let url = URL(string: record.sourceURLString) else {
                transfers[idx].status = .failed
                transfers[idx].errorMessage = "Invalid URL"
                continue
            }

            if record.kind == .hlsStream {
                let options: [String: Any]? = record.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": record.headers]
                let asset = AVURLAsset(url: url, options: options)
                if let hlsTask = hlsSession.makeAssetDownloadTask(
                    asset: asset,
                    assetTitle: record.title,
                    assetArtworkData: nil,
                    options: nil
                ) {
                    hlsTask.taskDescription = record.id
                    activeTasks[record.id] = hlsTask
                    transfers[idx].status = .downloading
                    hlsTask.resume()
                    started += 1
                } else {
                    transfers[idx].status = .failed
                    transfers[idx].errorMessage = "Could not initialize HLS background task"
                }
            } else {
                let resumeFile = resumeDataURL(for: record.id)
                let task: URLSessionDownloadTask
                if let savedResume = try? Data(contentsOf: resumeFile), !savedResume.isEmpty {
                    try? FileManager.default.removeItem(at: resumeFile)
                    task = bgSession.downloadTask(withResumeData: savedResume)
                } else {
                    var req = URLRequest(url: url)
                    for (k, v) in record.headers {
                        req.setValue(v, forHTTPHeaderField: k)
                    }
                    task = bgSession.downloadTask(with: req)
                }
                task.taskDescription = record.id
                activeTasks[record.id] = task
                transfers[idx].status = .downloading
                task.resume()
                started += 1
            }
        }
        saveQueueManifest()
    }

    // MARK: - Helpers & Notifications

    private func resumeDataURL(for id: String) -> URL {
        let safe = id.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return resumeDataDirURL.appendingPathComponent("\(safe).resume")
    }

    private func fireBatchCompletionNotificationIfNeeded(lastTitle: String) {
        guard notifyOnBatchCompletion, !hasActiveOrQueuedTransfers else { return }
        let content = UNMutableNotificationContent()
        content.title = "Koma Downloads Ready"
        content.body = "\(lastTitle) and queued offline items finished downloading."
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: "koma.bgdl.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    private func startNetworkMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isOnline = online
                self.isOnWiFi = wifi
                if online && (!self.wifiOnly || wifi) {
                    self.pumpQueue()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private func loadQueueManifest() {
        guard let data = try? Data(contentsOf: queueManifestURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if var loaded = try? dec.decode([BackgroundTransferRecord].self, from: data) {
            for idx in loaded.indices where loaded[idx].status == .downloading {
                loaded[idx].status = .queued
                loaded[idx].speedBytesPerSecond = 0
            }
            transfers = loaded
        }
    }

    private func saveQueueManifest() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(transfers) {
            try? data.write(to: queueManifestURL, options: [.atomic])
        }
    }
}

// MARK: - URLSessionDownloadDelegate & AVAssetDownloadDelegate

extension BackgroundDownloadManager: URLSessionDownloadDelegate, AVAssetDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription else { return }
        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self] in
            guard let self, let idx = self.transfers.firstIndex(where: { $0.id == id }) else { return }
            let frac = totalBytesExpectedToWrite > 0
                ? min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
                : 0.25
            self.transfers[idx].progress = frac
            self.transfers[idx].bytesDownloaded = totalBytesWritten
            self.transfers[idx].totalBytes = max(totalBytesExpectedToWrite, totalBytesWritten)

            if let prev = self.lastSpeedSamples[id] {
                let dt = now - prev.time
                if dt >= 0.4 {
                    let deltaBytes = max(0, totalBytesWritten - prev.bytes)
                    self.transfers[idx].speedBytesPerSecond = Double(deltaBytes) / dt
                    self.lastSpeedSamples[id] = (now, totalBytesWritten)
                }
            } else {
                self.lastSpeedSamples[id] = (now, totalBytesWritten)
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.taskDescription else { return }
        let fm = FileManager.default
        let tempCopy = fm.temporaryDirectory.appendingPathComponent("koma-bg-\(UUID().uuidString)")
        try? fm.copyItem(at: location, to: tempCopy)

        Task { @MainActor [weak self] in
            guard let self, let idx = self.transfers.firstIndex(where: { $0.id == id }) else {
                try? fm.removeItem(at: tempCopy)
                return
            }
            let dest = self.offlineRootURL.appendingPathComponent(self.transfers[idx].destinationRelativePath)
            try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: dest)
            do {
                try fm.moveItem(at: tempCopy, to: dest)
                var mutableDest = dest
                var rv = URLResourceValues()
                rv.isExcludedFromBackup = true
                try? mutableDest.setResourceValues(rv)

                self.transfers[idx].status = .completed
                self.transfers[idx].progress = 1.0
                self.transfers[idx].speedBytesPerSecond = 0
                let finishedTitle = self.transfers[idx].title
                self.activeTasks.removeValue(forKey: id)
                self.saveQueueManifest()
                self.pumpQueue()
                self.fireBatchCompletionNotificationIfNeeded(lastTitle: finishedTitle)
            } catch {
                self.transfers[idx].status = .failed
                self.transfers[idx].errorMessage = error.localizedDescription
                self.activeTasks.removeValue(forKey: id)
                self.saveQueueManifest()
                self.pumpQueue()
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didLoad timeRange: CMTimeRange,
        totalTimeRangesLoaded loadedTimeRanges: [NSValue],
        timeRangeExpectedToLoad: CMTimeRange
    ) {
        guard let id = assetDownloadTask.taskDescription else { return }
        let expected = timeRangeExpectedToLoad.duration.seconds
        guard expected.isFinite, expected > 0 else { return }
        var loadedSeconds = 0.0
        for value in loadedTimeRanges {
            loadedSeconds += value.timeRangeValue.duration.seconds
        }
        let frac = min(max(loadedSeconds / expected, 0), 1)
        Task { @MainActor [weak self] in
            guard let self, let idx = self.transfers.firstIndex(where: { $0.id == id }) else { return }
            self.transfers[idx].progress = frac
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = assetDownloadTask.taskDescription else { return }
        Task { @MainActor [weak self] in
            guard let self, let idx = self.transfers.firstIndex(where: { $0.id == id }) else { return }
            self.transfers[idx].status = .completed
            self.transfers[idx].progress = 1.0
            self.transfers[idx].speedBytesPerSecond = 0
            let title = self.transfers[idx].title
            self.activeTasks.removeValue(forKey: id)
            self.saveQueueManifest()
            self.pumpQueue()
            self.fireBatchCompletionNotificationIfNeeded(lastTitle: title)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription, let error else { return }
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled { return }
        if let resumeData = nsErr.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            Task { @MainActor [weak self] in
                guard let self else { return }
                try? resumeData.write(to: self.resumeDataURL(for: id), options: [.atomic])
            }
        }
        Task { @MainActor [weak self] in
            guard let self, let idx = self.transfers.firstIndex(where: { $0.id == id }) else { return }
            self.transfers[idx].status = .failed
            self.transfers[idx].errorMessage = error.localizedDescription
            self.transfers[idx].speedBytesPerSecond = 0
            self.activeTasks.removeValue(forKey: id)
            self.saveQueueManifest()
            self.pumpQueue()
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let handler = self.backgroundCompletionHandlers.removeValue(forKey: identifier)
            handler?()
        }
    }
}
