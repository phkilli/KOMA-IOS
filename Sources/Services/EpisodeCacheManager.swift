import Darwin
import Foundation
import Network
import Observation
import UIKit

// MARK: - Models & Policies

enum PostWatchCleanupPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    case autoDelete = "Auto-Delete"
    case askMe = "Ask Me"
    case keepUntilFull = "Keep Until Full"

    var id: String { rawValue }
}

struct CachedSubtitleTrack: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var language: String
    var filename: String
    var isDefault: Bool
}

struct CachedEpisodeRecord: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var anilistId: Int
    var animeTitle: String
    var coverURL: String?
    var bannerURL: String?
    var isNSFW: Bool
    var episodeNumber: Int
    var episodeTitle: String?
    var isDub: Bool
    var providerId: String
    var providerName: String
    var isPinnedDownload: Bool
    var isHLS: Bool
    var mainFilename: String
    var subtitles: [CachedSubtitleTrack]
    var byteSize: Int64
    var createdAt: Date
    var lastAccessedAt: Date

    var formattedSize: String {
        EpisodeCacheManager.formatBytes(byteSize)
    }
}

struct EpisodeDownloadProgress: Hashable, Identifiable, Sendable {
    var id: String
    var anilistId: Int
    var animeTitle: String
    var episodeNumber: Int
    var isDub: Bool
    var fraction: Double
    var bytesWritten: Int64
    var isPinned: Bool
    var isPaused: Bool
    var statusLabel: String
}

struct PendingCacheCleanupPrompt: Identifiable, Equatable, Sendable {
    var id: String { record.id }
    var record: CachedEpisodeRecord
}

struct ResolvedDownloadableStream: Sendable {
    let streamURL: String
    let headers: [String: String]
    let subtitles: [SeanimeSubtitle]
    let providerId: String
    let providerName: String
    let episodeTitle: String?
}

struct OfflinePlaybackDescriptor: Sendable {
    let record: CachedEpisodeRecord
    let playbackURL: URL
    let subtitleTracks: [SeanimeSubtitle]
}

enum EpisodeCacheError: LocalizedError {
    case wifiRequired
    case invalidStreamURL
    case badHTTPStatus(Int)
    case emptyPlaylist
    case cancelled
    case paused

    var errorDescription: String? {
        switch self {
        case .wifiRequired:
            return "Wi-Fi Only is enabled for episode downloads in Settings."
        case .invalidStreamURL:
            return "Invalid video stream URL."
        case .badHTTPStatus(let code):
            return "Stream server returned HTTP \(code)."
        case .emptyPlaylist:
            return "HLS playlist contained no playable video segments."
        case .cancelled:
            return "Download cancelled."
        case .paused:
            return "Download paused."
        }
    }
}

// MARK: - Retained Singleton POSIX IPv4 Loopback HTTP Server for Offline HLS & Media

enum LocalHLSServerError: LocalizedError {
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case invalidPort
    case healthProbeFailed

    var errorDescription: String? {
        switch self {
        case .socketCreationFailed(let code):
            return "Failed to create loopback socket (errno \(code))."
        case .bindFailed(let code):
            return "Failed to bind 127.0.0.1 loopback socket (errno \(code))."
        case .listenFailed(let code):
            return "Failed to listen on 127.0.0.1 loopback socket (errno \(code))."
        case .invalidPort:
            return "Loopback socket returned invalid port 0."
        case .healthProbeFailed:
            return "Local HLS server failed live loopback health check."
        }
    }
}

final class LocalHLSServer: @unchecked Sendable {
    static let shared = LocalHLSServer()

    private let controlQueue = DispatchQueue(label: "com.koma.hls.control", qos: .userInitiated)
    private let acceptQueue = DispatchQueue(label: "com.koma.hls.accept", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(label: "com.koma.hls.connection", qos: .userInitiated, attributes: .concurrent)

    private let stateLock = NSLock()
    private var autoCacheRoot: URL
    private var downloadsRoot: URL
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var boundPort: UInt16 = 0
    private var preferredPortHint: UInt16 = 0
    private var generationCounter: UInt64 = 0
    private var openClientCount: Int = 0

    var activeConnectionCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return openClientCount
    }

    private init() {
        let fm = FileManager.default
        let cachesBase = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let appSupportBase = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory

        self.autoCacheRoot = cachesBase.appendingPathComponent("KomaVideoCache", isDirectory: true)
        self.downloadsRoot = appSupportBase.appendingPathComponent("KomaDownloads", isDirectory: true)
    }

    func configureRoots(autoCacheRoot: URL, downloadsRoot: URL) {
        stateLock.lock()
        self.autoCacheRoot = autoCacheRoot
        self.downloadsRoot = downloadsRoot
        stateLock.unlock()
    }

    var currentPort: UInt16 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return boundPort
    }

    var restartGeneration: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return generationCounter
    }

    /// Guarantees a live POSIX IPv4 127.0.0.1 listener is bound, listening, and passing a real TCP HTTP health probe.
    @discardableResult
    func ensureRunning(forceRestart: Bool = false) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            controlQueue.async {
                do {
                    let verifiedPort = try self.ensureRunningOnControlQueue(forceRestart: forceRestart)
                    continuation.resume(returning: verifiedPort)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func urlForCachedFile(
        isPinned: Bool,
        episodeId: String,
        filename: String,
        forceRestart: Bool = false
    ) async -> URL? {
        let activePort: UInt16
        do {
            activePort = try await ensureRunning(forceRestart: forceRestart)
        } catch {
            // One immediate forced rebind attempt before failing
            guard let recoveredPort = try? await ensureRunning(forceRestart: true) else {
                print("[LocalHLSServer] Failed to start loopback listener for \(episodeId)/\(filename): \(error.localizedDescription)")
                return nil
            }
            activePort = recoveredPort
        }
        guard activePort > 0 else { return nil }
        let bucket = isPinned ? "pinned" : "auto"
        let encodedId = episodeId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? episodeId
        let encodedFile = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename
        return URL(string: "http://127.0.0.1:\(activePort)/cached/\(bucket)/\(encodedId)/\(encodedFile)")
    }

    // MARK: - Control Queue Lifecycle & Live Health Probe

    private func ensureRunningOnControlQueue(forceRestart: Bool) throws -> UInt16 {
        if !forceRestart {
            let existing = snapshotSocketState()
            if existing.fd >= 0 && existing.port > 0 && Self.probeLoopbackHealth(port: existing.port) {
                return existing.port
            }
        }

        // Socket is not started, forceRestart was requested, or iOS suspended/reclaimed the socket during lock screen.
        tearDownSocket()

        // Attempt 1: Try re-binding previous port hint (keeps existing segment URLs valid if port is still free), else ephemeral 0.
        let hint = getPreferredPortHint()
        if let port = try? startNewListeningSocket(preferredPort: hint),
           Self.probeLoopbackHealth(port: port) {
            return port
        }

        // Attempt 2: Clean ephemeral port bind (port 0) + live probe verification.
        tearDownSocket()
        let freshPort = try startNewListeningSocket(preferredPort: 0)
        guard Self.probeLoopbackHealth(port: freshPort) else {
            tearDownSocket()
            throw LocalHLSServerError.healthProbeFailed
        }
        return freshPort
    }

    private func snapshotSocketState() -> (fd: Int32, port: UInt16) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (listenFD, boundPort)
    }

    private func getPreferredPortHint() -> UInt16 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return preferredPortHint
    }

    private func tearDownSocket() {
        stateLock.lock()
        let oldSource = acceptSource
        let oldFD = listenFD
        acceptSource = nil
        listenFD = -1
        boundPort = 0
        stateLock.unlock()

        if let oldSource {
            // Cancel handler owns closing oldFD safely after acceptQueue drains
            oldSource.cancel()
        } else if oldFD >= 0 {
            _ = Darwin.close(oldFD)
        }
    }

    private func startNewListeningSocket(preferredPort: UInt16) throws -> UInt16 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw LocalHLSServerError.socketCreationFailed(errno)
        }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var didBind = false
        if preferredPort > 0 {
            didBind = Self.bindIPv4Loopback(fd: fd, port: preferredPort)
        }
        if !didBind {
            didBind = Self.bindIPv4Loopback(fd: fd, port: 0)
        }
        guard didBind else {
            let err = errno
            _ = Darwin.close(fd)
            throw LocalHLSServerError.bindFailed(err)
        }

        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            let err = errno
            _ = Darwin.close(fd)
            throw LocalHLSServerError.listenFailed(err)
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard nameRes == 0 else {
            let err = errno
            _ = Darwin.close(fd)
            throw LocalHLSServerError.bindFailed(err)
        }

        let assignedPort = UInt16(bigEndian: boundAddr.sin_port)
        guard assignedPort > 0 else {
            _ = Darwin.close(fd)
            throw LocalHLSServerError.invalidPort
        }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(listenFD: fd)
        }
        source.setCancelHandler {
            _ = Darwin.close(fd)
        }

        stateLock.lock()
        self.listenFD = fd
        self.acceptSource = source
        self.boundPort = assignedPort
        self.preferredPortHint = assignedPort
        self.generationCounter &+= 1
        stateLock.unlock()

        source.resume()
        return assignedPort
    }

    private static func bindIPv4Loopback(fd: Int32, port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private static func probeLoopbackHealth(port: UInt16) -> Bool {
        guard port > 0 else { return false }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { _ = Darwin.close(fd) }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var timeout = timeval(tv_sec: 0, tv_usec: 450_000)
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return false }

        let probeReq = "GET /__health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
        guard let reqData = probeReq.data(using: .utf8),
              sendAll(fd: fd, data: reqData) else {
            return false
        }

        var buffer = [UInt8](repeating: 0, count: 128)
        let n = Darwin.recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else { return false }
        let responseHead = String(decoding: buffer.prefix(n), as: UTF8.self)
        return responseHead.hasPrefix("HTTP/1.1 200")
    }

    // MARK: - Accept & HTTP Connection Handling

    private func acceptPendingConnections(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }

            if clientFD < 0 {
                let err = errno
                if err == EINTR {
                    continue
                }
                // EAGAIN / EWOULDBLOCK or closed listenFD
                break
            }

            // Accepted BSD sockets inherit O_NONBLOCK from listenFD — restore clean blocking I/O with timeouts.
            let cFlags = Darwin.fcntl(clientFD, F_GETFL, 0)
            if cFlags >= 0 {
                _ = Darwin.fcntl(clientFD, F_SETFL, cFlags & ~O_NONBLOCK)
            }
            var yes: Int32 = 1
            _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

            var rcvTimeout = timeval(tv_sec: 5, tv_usec: 0)
            var sndTimeout = timeval(tv_sec: 15, tv_usec: 0)
            _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &rcvTimeout, socklen_t(MemoryLayout<timeval>.size))
            _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &sndTimeout, socklen_t(MemoryLayout<timeval>.size))

            connectionQueue.async { [weak self] in
                self?.handleClientConnection(clientFD: clientFD)
            }
        }
    }

    private func handleClientConnection(clientFD: Int32) {
        stateLock.lock()
        openClientCount += 1
        stateLock.unlock()
        defer {
            stateLock.lock()
            openClientCount = max(0, openClientCount - 1)
            stateLock.unlock()
            _ = Darwin.close(clientFD)
        }

        guard let requestText = Self.readHTTPRequestHeaders(fd: clientFD) else {
            return
        }

        let lines = requestText.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else { return }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let pathOnly = rawTarget.components(separatedBy: "?").first ?? rawTarget

        if pathOnly == "/__health" {
            let body = Data("OK".utf8)
            let header = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Length: \(body.count)",
                "Cache-Control: no-store",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            if let headerData = header.data(using: .utf8), Self.sendAll(fd: clientFD, data: headerData), method != "HEAD" {
                _ = Self.sendAll(fd: clientFD, data: body)
            }
            return
        }

        guard method == "GET" || method == "HEAD" else {
            Self.sendSimpleStatus(fd: clientFD, status: "405 Method Not Allowed")
            return
        }

        let rawSegments = pathOnly.split(separator: "/").map { seg in
            String(seg).removingPercentEncoding ?? String(seg)
        }
        // Expected: /cached/<pinned|auto>/<episodeId>/<filename>
        guard rawSegments.count >= 4, rawSegments[0] == "cached" else {
            Self.sendSimpleStatus(fd: clientFD, status: "404 Not Found")
            return
        }

        let bucket = rawSegments[1]
        let episodeId = rawSegments[2]
        let filename = rawSegments[3...].joined(separator: "/")
        guard !episodeId.contains(".."), !filename.contains("..") else {
            Self.sendSimpleStatus(fd: clientFD, status: "403 Forbidden")
            return
        }

        stateLock.lock()
        let root = (bucket == "pinned") ? downloadsRoot : autoCacheRoot
        stateLock.unlock()

        let fileURL = root
            .appendingPathComponent(episodeId, isDirectory: true)
            .appendingPathComponent(filename, isDirectory: false)

        guard FileManager.default.fileExists(atPath: fileURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let totalSizeNum = attrs[.size] as? NSNumber else {
            Self.sendSimpleStatus(fd: clientFD, status: "404 Not Found")
            return
        }

        let totalSize = totalSizeNum.int64Value
        let mime = Self.mimeType(for: filename)

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        if let rangeHeader, rangeHeader.lowercased().hasPrefix("bytes="), totalSize > 0 {
            let spec = String(rangeHeader.dropFirst(6)).components(separatedBy: ",").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            if bounds.count == 2 {
                let startToken = bounds[0]
                let endToken = bounds[1]
                let resolvedStart: Int64
                let resolvedEnd: Int64

                if startToken.isEmpty, let suffixLen = Int64(endToken), suffixLen > 0 {
                    resolvedStart = max(0, totalSize - suffixLen)
                    resolvedEnd = totalSize - 1
                } else {
                    let parsedStart = Int64(startToken) ?? 0
                    if parsedStart >= totalSize {
                        let invalidHeader = [
                            "HTTP/1.1 416 Range Not Satisfiable",
                            "Content-Range: bytes */\(totalSize)",
                            "Content-Length: 0",
                            "Connection: close",
                            "",
                            ""
                        ].joined(separator: "\r\n")
                        if let d = invalidHeader.data(using: .utf8) {
                            _ = Self.sendAll(fd: clientFD, data: d)
                        }
                        return
                    }
                    resolvedStart = max(0, parsedStart)
                    let parsedEnd = endToken.isEmpty ? (totalSize - 1) : (Int64(endToken) ?? (totalSize - 1))
                    resolvedEnd = min(max(resolvedStart, parsedEnd), totalSize - 1)
                }

                let sliceLength = resolvedEnd - resolvedStart + 1
                let header = [
                    "HTTP/1.1 206 Partial Content",
                    "Content-Type: \(mime)",
                    "Content-Length: \(sliceLength)",
                    "Content-Range: bytes \(resolvedStart)-\(resolvedEnd)/\(totalSize)",
                    "Accept-Ranges: bytes",
                    "Cache-Control: no-cache",
                    "Access-Control-Allow-Origin: *",
                    "Connection: close",
                    "",
                    ""
                ].joined(separator: "\r\n")

                guard let headerData = header.data(using: .utf8),
                      Self.sendAll(fd: clientFD, data: headerData) else {
                    return
                }
                if method == "GET" {
                    Self.streamFileSlice(fd: clientFD, fileURL: fileURL, offset: resolvedStart, length: sliceLength)
                }
                return
            }
        }

        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: \(mime)",
            "Content-Length: \(totalSize)",
            "Accept-Ranges: bytes",
            "Cache-Control: no-cache",
            "Access-Control-Allow-Origin: *",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        guard let headerData = header.data(using: .utf8),
              Self.sendAll(fd: clientFD, data: headerData) else {
            return
        }
        if method == "GET" && totalSize > 0 {
            Self.streamFileSlice(fd: clientFD, fileURL: fileURL, offset: 0, length: totalSize)
        }
    }

    private static func readHTTPRequestHeaders(fd: Int32) -> String? {
        var accumulated = [UInt8]()
        accumulated.reserveCapacity(1024)
        var chunk = [UInt8](repeating: 0, count: 4096)
        let maxHeaderBytes = 32_768

        while accumulated.count < maxHeaderBytes {
            let n = Darwin.recv(fd, &chunk, chunk.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 {
                break
            }
            accumulated.append(contentsOf: chunk.prefix(n))
            if hasHeaderTerminator(accumulated) {
                break
            }
        }

        guard !accumulated.isEmpty else { return nil }
        return String(decoding: accumulated, as: UTF8.self)
    }

    private static func hasHeaderTerminator(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 4 else { return false }
        for i in 0...(bytes.count - 4) {
            if bytes[i] == 13 && bytes[i + 1] == 10 && bytes[i + 2] == 13 && bytes[i + 3] == 10 {
                return true
            }
        }
        return false
    }

    private static func streamFileSlice(fd: Int32, fileURL: URL, offset: Int64, length: Int64) {
        guard length > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(max(0, offset)))
        } catch {
            return
        }

        var remaining = length
        while remaining > 0 {
            let toRead = Int(min(262_144, remaining))
            guard let chunk = try? handle.read(upToCount: toRead), !chunk.isEmpty else {
                break
            }
            if !sendAll(fd: fd, data: chunk) {
                break
            }
            remaining -= Int64(chunk.count)
        }
    }

    @discardableResult
    private static func sendAll(fd: Int32, data: Data) -> Bool {
        let total = data.count
        if total == 0 { return true }
        return data.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return false }
            var sent = 0
            while sent < total {
                let ptr = base.advanced(by: sent)
                let written = Darwin.send(fd, ptr, total - sent, 0)
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    return false
                }
                if written == 0 {
                    return false
                }
                sent += written
            }
            return true
        }
    }

    private static func sendSimpleStatus(fd: Int32, status: String) {
        let resp = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        if let data = resp.data(using: .utf8) {
            _ = sendAll(fd: fd, data: data)
        }
    }

    private static func mimeType(for filename: String) -> String {
        let lower = filename.lowercased()
        if lower.hasSuffix(".m3u8") { return "application/vnd.apple.mpegurl" }
        if lower.hasSuffix(".ts") { return "video/MP2T" }
        if lower.hasSuffix(".mp4") || lower.hasSuffix(".m4s") { return "video/mp4" }
        if lower.hasSuffix(".vtt") { return "text/vtt; charset=utf-8" }
        if lower.hasSuffix(".srt") || lower.hasSuffix(".ass") { return "text/plain; charset=utf-8" }
        if lower.hasSuffix(".key") { return "application/octet-stream" }
        return "application/octet-stream"
    }
}

// MARK: - Native CFNetwork MP4 File Downloader with Progress & Resume Data

private final class DirectFileDownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @Sendable (Double, Int64) -> Void
    private var continuation: CheckedContinuation<Int64, Error>?
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDownloadTask?

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double, Int64) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        super.init()
    }

    func download(request: URLRequest, resumeData: Data? = nil) async throws -> Int64 {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 7200
        let urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = urlSession

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int64, Error>) in
                self.lock.lock()
                self.continuation = cont
                self.lock.unlock()

                let dlTask: URLSessionDownloadTask
                if let resumeData, !resumeData.isEmpty {
                    dlTask = urlSession.downloadTask(withResumeData: resumeData)
                } else {
                    dlTask = urlSession.downloadTask(with: request)
                }
                self.task = dlTask
                dlTask.resume()
            }
        } onCancel: {
            self.cancelImmediately()
        }
    }

    func cancelWithResumeData() async -> Data? {
        guard let task else { return nil }
        return await withCheckedContinuation { cont in
            task.cancel(byProducingResumeData: { data in
                cont.resume(returning: data)
            })
        }
    }

    func cancelImmediately() {
        task?.cancel()
        session?.invalidateAndCancel()
        resumeOnce(with: .failure(CancellationError()))
    }

    private func resumeOnce(with result: Result<Int64, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
        session?.finishTasksAndInvalidate()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0.01), 0.99)
        } else {
            fraction = 0.25
        }
        onProgress(fraction, totalBytesWritten)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            resumeOnce(with: .failure(EpisodeCacheError.badHTTPStatus(http.statusCode)))
            return
        }

        let fm = FileManager.default
        do {
            let parent = destinationURL.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            let attrs = try? fm.attributesOfItem(atPath: destinationURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            resumeOnce(with: .success(size))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeOnce(with: .failure(error))
        }
    }
}

// MARK: - EpisodeCacheManager (@Observable)

@Observable
@MainActor
final class EpisodeCacheManager {
    static let shared = EpisodeCacheManager()

    private struct QueuedEpisodeJob {
        let id: String
        let item: MediaItem
        let episodeNumber: Int
        let episodeTitleHint: String?
        let isDub: Bool
        let isPinned: Bool
        let streamResolver: @Sendable (Int) async throws -> ResolvedDownloadableStream
    }

    // User-Configurable Settings
    var smartPreCacheEnabled: Bool {
        didSet { UserDefaults.standard.set(smartPreCacheEnabled, forKey: "koma_ep_smart_precache") }
    }
    var episodesToCacheAhead: Int {
        didSet { UserDefaults.standard.set(episodesToCacheAhead, forKey: "koma_ep_cache_ahead") }
    }
    var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "koma_ep_cache_wifi_only") }
    }
    var postWatchPolicy: PostWatchCleanupPolicy {
        didSet { UserDefaults.standard.set(postWatchPolicy.rawValue, forKey: "koma_ep_post_watch_policy") }
    }
    var maxAutoCacheGB: Int {
        didSet {
            UserDefaults.standard.set(maxAutoCacheGB, forKey: "koma_ep_max_autocache_gb")
            enforceAutoCacheLRULimit(protectedEpisodeId: activePlaybackEpisodeId)
        }
    }

    // Reactive State
    private(set) var records: [String: CachedEpisodeRecord] = [:]
    private(set) var activeDownloads: [String: EpisodeDownloadProgress] = [:]
    private(set) var isOnWiFi: Bool = true

    // Internal Runtime
    @ObservationIgnored private let autoCacheDir: URL
    @ObservationIgnored private let pinnedDownloadsDir: URL
    @ObservationIgnored private let loopbackServer: LocalHLSServer = LocalHLSServer.shared
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.koma.epcache.netmonitor")

    @ObservationIgnored private var manualQueue: [QueuedEpisodeJob] = []
    @ObservationIgnored private var activeManualTask: Task<Void, Never>?
    @ObservationIgnored private var activeManualJobId: String?
    @ObservationIgnored private var activeManualMP4Coordinator: DirectFileDownloadCoordinator?
    @ObservationIgnored private var pausedJobs: [String: (job: QueuedEpisodeJob, resumeData: Data?)] = [:]

    @ObservationIgnored private var autoPreCacheQueue: [QueuedEpisodeJob] = []
    @ObservationIgnored private var activeAutoTask: Task<Void, Never>?
    @ObservationIgnored private var activeAutoJobId: String?
    @ObservationIgnored private var deferredAutoDeleteIds: Set<String> = []
    @ObservationIgnored var activePlaybackEpisodeId: String?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "koma_ep_smart_precache") == nil {
            self.smartPreCacheEnabled = true
        } else {
            self.smartPreCacheEnabled = defaults.bool(forKey: "koma_ep_smart_precache")
        }

        if defaults.object(forKey: "koma_ep_cache_ahead") == nil {
            self.episodesToCacheAhead = 2
        } else {
            self.episodesToCacheAhead = min(max(defaults.integer(forKey: "koma_ep_cache_ahead"), 0), 3)
        }

        if defaults.object(forKey: "koma_ep_cache_wifi_only") == nil {
            self.wifiOnly = true
        } else {
            self.wifiOnly = defaults.bool(forKey: "koma_ep_cache_wifi_only")
        }

        let rawPolicy = defaults.string(forKey: "koma_ep_post_watch_policy") ?? PostWatchCleanupPolicy.autoDelete.rawValue
        self.postWatchPolicy = PostWatchCleanupPolicy(rawValue: rawPolicy) ?? .autoDelete

        if defaults.object(forKey: "koma_ep_max_autocache_gb") == nil {
            self.maxAutoCacheGB = 5
        } else {
            self.maxAutoCacheGB = max(0, defaults.integer(forKey: "koma_ep_max_autocache_gb"))
        }

        let fm = FileManager.default
        let cachesBase = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let appSupportBase = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory

        var autoDir = cachesBase.appendingPathComponent("KomaVideoCache", isDirectory: true)
        var pinDir = appSupportBase.appendingPathComponent("KomaDownloads", isDirectory: true)

        try? fm.createDirectory(at: autoDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: pinDir, withIntermediateDirectories: true)

        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? pinDir.setResourceValues(rv)
        try? autoDir.setResourceValues(rv)

        self.autoCacheDir = autoDir
        self.pinnedDownloadsDir = pinDir
        LocalHLSServer.shared.configureRoots(autoCacheRoot: autoDir, downloadsRoot: pinDir)

        loadManifestsFromDisk()
        startNetworkMonitor()

        Task.detached(priority: .utility) {
            _ = try? await LocalHLSServer.shared.ensureRunning(forceRestart: false)
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task.detached(priority: .userInitiated) {
                _ = try? await LocalHLSServer.shared.ensureRunning(forceRestart: false)
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task.detached(priority: .userInitiated) {
                _ = try? await LocalHLSServer.shared.ensureRunning(forceRestart: false)
            }
        }
    }

    // MARK: - Key & Lookup Helpers

    nonisolated static func episodeKey(anilistId: Int, episodeNumber: Int, isDub: Bool) -> String {
        "\(anilistId)-ep\(episodeNumber)-\(isDub ? "dub" : "sub")"
    }

    func record(anilistId: Int?, episodeNumber: Int, isDub: Bool) -> CachedEpisodeRecord? {
        guard let anilistId else { return nil }
        let key = Self.episodeKey(anilistId: anilistId, episodeNumber: episodeNumber, isDub: isDub)
        if let exact = records[key] {
            if verifyFilesExist(for: exact) {
                return exact
            }
            purgeCorruptRecord(exact)
        }
        return nil
    }

    func anyAudioRecord(anilistId: Int?, episodeNumber: Int, preferredDub: Bool) -> CachedEpisodeRecord? {
        if let preferred = record(anilistId: anilistId, episodeNumber: episodeNumber, isDub: preferredDub) {
            return preferred
        }
        if let alternate = record(anilistId: anilistId, episodeNumber: episodeNumber, isDub: !preferredDub) {
            return alternate
        }
        guard let anilistId else { return nil }
        let candidates = records.values
            .filter { $0.anilistId == anilistId && $0.episodeNumber == episodeNumber }
            .sorted { a, b in
                if a.isPinnedDownload != b.isPinnedDownload {
                    return a.isPinnedDownload && !b.isPinnedDownload
                }
                return a.lastAccessedAt > b.lastAccessedAt
            }
        for candidate in candidates {
            if verifyFilesExist(for: candidate) {
                return candidate
            }
            purgeCorruptRecord(candidate)
        }
        return nil
    }

    func downloadProgress(anilistId: Int?, episodeNumber: Int, isDub: Bool) -> EpisodeDownloadProgress? {
        guard let anilistId else { return nil }
        let key = Self.episodeKey(anilistId: anilistId, episodeNumber: episodeNumber, isDub: isDub)
        return activeDownloads[key]
    }

    func cachedAheadCount(anilistId: Int?, afterEpisode: Int, isDub: Bool, maxLookahead: Int = 3) -> Int {
        guard let anilistId, maxLookahead > 0 else { return 0 }
        var count = 0
        for offset in 1...maxLookahead {
            if record(anilistId: anilistId, episodeNumber: afterEpisode + offset, isDub: isDub) != nil {
                count += 1
            }
        }
        return count
    }

    // MARK: - Grouped Records & Sizes

    var pinnedDownloads: [CachedEpisodeRecord] {
        records.values
            .filter { $0.isPinnedDownload }
            .sorted {
                if $0.animeTitle != $1.animeTitle {
                    return $0.createdAt > $1.createdAt
                }
                return $0.episodeNumber < $1.episodeNumber
            }
    }

    func visiblePinnedDownloads(showNSFW: Bool) -> [CachedEpisodeRecord] {
        pinnedDownloads.filter { showNSFW || !$0.isNSFW }
    }

    func groupedPinnedDownloads(showNSFW: Bool) -> [(anilistId: Int, animeTitle: String, coverURL: String?, episodes: [CachedEpisodeRecord])] {
        let filtered = visiblePinnedDownloads(showNSFW: showNSFW)
        let grouped = Dictionary(grouping: filtered, by: \.anilistId)
        return grouped.map { (alId, list) in
            let sortedEps = list.sorted { $0.episodeNumber < $1.episodeNumber }
            let head = sortedEps.first
            return (
                anilistId: alId,
                animeTitle: head?.animeTitle ?? "Anime",
                coverURL: head?.coverURL,
                episodes: sortedEps
            )
        }
        .sorted { a, b in
            let aDate = a.episodes.map(\.createdAt).max() ?? .distantPast
            let bDate = b.episodes.map(\.createdAt).max() ?? .distantPast
            return aDate > bDate
        }
    }

    func cachedEpisodes(for anilistId: Int?) -> [CachedEpisodeRecord] {
        guard let anilistId else { return [] }
        return records.values
            .filter { $0.anilistId == anilistId && verifyFilesExist(for: $0) }
            .sorted {
                if $0.episodeNumber != $1.episodeNumber {
                    return $0.episodeNumber < $1.episodeNumber
                }
                return $0.isPinnedDownload && !$1.isPinnedDownload
            }
    }

    func groupedAllCachedEpisodes(showNSFW: Bool) -> [(anilistId: Int, animeTitle: String, coverURL: String?, bannerURL: String?, episodes: [CachedEpisodeRecord])] {
        let valid = records.values.filter { (showNSFW || !$0.isNSFW) && verifyFilesExist(for: $0) }
        let grouped = Dictionary(grouping: valid, by: \.anilistId)
        return grouped.map { (alId, list) in
            let sortedEps = list.sorted { $0.episodeNumber < $1.episodeNumber }
            let head = sortedEps.first
            return (
                anilistId: alId,
                animeTitle: head?.animeTitle ?? "Anime",
                coverURL: head?.coverURL,
                bannerURL: head?.bannerURL ?? head?.coverURL,
                episodes: sortedEps
            )
        }
        .sorted { a, b in
            let aDate = a.episodes.map(\.lastAccessedAt).max() ?? .distantPast
            let bDate = b.episodes.map(\.lastAccessedAt).max() ?? .distantPast
            return aDate > bDate
        }
    }

    var autoCachedRecords: [CachedEpisodeRecord] {
        records.values
            .filter { !$0.isPinnedDownload }
            .sorted { $0.lastAccessedAt > $1.lastAccessedAt }
    }

    var autoCacheBytes: Int64 {
        records.values.filter { !$0.isPinnedDownload }.reduce(0) { $0 + $1.byteSize }
    }

    var manualDownloadsBytes: Int64 {
        records.values.filter { $0.isPinnedDownload }.reduce(0) { $0 + $1.byteSize }
    }

    var formattedAutoCacheSize: String {
        Self.formatBytes(autoCacheBytes)
    }

    var formattedManualDownloadsSize: String {
        Self.formatBytes(manualDownloadsBytes)
    }

    nonisolated static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 MB" }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        if mb >= 10 {
            return String(format: "%.0f MB", mb)
        }
        return String(format: "%.1f MB", mb)
    }

    // MARK: - Offline Playback Descriptor

    func prepareOfflinePlayback(
        anilistId: Int?,
        episodeNumber: Int,
        preferredDub: Bool,
        allowFallbackAudio: Bool = true,
        forceServerRestart: Bool = false
    ) async -> OfflinePlaybackDescriptor? {
        let matched = allowFallbackAudio
            ? anyAudioRecord(anilistId: anilistId, episodeNumber: episodeNumber, preferredDub: preferredDub)
            : record(anilistId: anilistId, episodeNumber: episodeNumber, isDub: preferredDub)

        guard var rec = matched else { return nil }
        let dir = directoryURL(for: rec)
        let mainFileURL = dir.appendingPathComponent(rec.mainFilename, isDirectory: false)
        guard verifyFilesExist(for: rec) else {
            purgeCorruptRecord(rec)
            return nil
        }

        let playbackURL: URL
        if rec.isHLS {
            guard let hlsURL = await LocalHLSServer.shared.urlForCachedFile(
                isPinned: rec.isPinnedDownload,
                episodeId: rec.id,
                filename: rec.mainFilename,
                forceRestart: forceServerRestart
            ) else {
                print("[EpisodeCacheManager] Failed to obtain active loopback URL for cached HLS episode \(rec.id).")
                return nil
            }
            playbackURL = hlsURL
        } else {
            // Direct .mp4 files always play straight from local file:// URL
            playbackURL = mainFileURL
        }

        let subTracks: [SeanimeSubtitle] = rec.subtitles.compactMap { sub in
            let subFile = dir.appendingPathComponent(sub.filename, isDirectory: false)
            guard FileManager.default.fileExists(atPath: subFile.path) else { return nil }
            return SeanimeSubtitle(
                url: subFile.absoluteString,
                language: sub.language,
                isDefault: sub.isDefault
            )
        }

        rec.lastAccessedAt = Date()
        records[rec.id] = rec
        saveManifest(rec)
        activePlaybackEpisodeId = rec.id

        return OfflinePlaybackDescriptor(
            record: rec,
            playbackURL: playbackURL,
            subtitleTracks: subTracks
        )
    }

    // MARK: - Manual Downloads (Pinned in Application Support/KomaDownloads)

    @discardableResult
    func downloadEpisodeManually(
        item: MediaItem,
        episodeNumber: Int,
        episodeTitle: String?,
        isDub: Bool,
        streamResolver: @escaping @Sendable (Int) async throws -> ResolvedDownloadableStream
    ) -> Bool {
        guard let alId = item.anilistId else { return false }
        let key = Self.episodeKey(anilistId: alId, episodeNumber: episodeNumber, isDub: isDub)

        // Already pinned?
        if let existing = records[key], existing.isPinnedDownload, verifyFilesExist(for: existing) {
            return true
        }

        // Already auto-cached? Promote instantaneously to pinned Downloads without re-downloading!
        if let existing = records[key], !existing.isPinnedDownload, verifyFilesExist(for: existing) {
            promoteAutoCacheToPinned(existing)
            return true
        }

        if wifiOnly && !isOnWiFi {
            return false
        }

        if activeDownloads[key] != nil && pausedJobs[key] == nil {
            // Upgrade in-flight auto download to pinned if needed
            if var prog = activeDownloads[key], !prog.isPinned {
                prog.isPinned = true
                activeDownloads[key] = prog
            }
            return true
        }

        pausedJobs.removeValue(forKey: key)

        let job = QueuedEpisodeJob(
            id: key,
            item: item,
            episodeNumber: episodeNumber,
            episodeTitleHint: episodeTitle,
            isDub: isDub,
            isPinned: true,
            streamResolver: streamResolver
        )

        activeDownloads[key] = EpisodeDownloadProgress(
            id: key,
            anilistId: alId,
            animeTitle: item.title,
            episodeNumber: episodeNumber,
            isDub: isDub,
            fraction: 0.01,
            bytesWritten: 0,
            isPinned: true,
            isPaused: false,
            statusLabel: "Queued"
        )

        manualQueue.removeAll { $0.id == key }
        manualQueue.append(job)
        pumpManualQueueIfNeeded()
        return true
    }

    func downloadEpisodeBatch(
        item: MediaItem,
        episodes: [(number: Int, title: String?)],
        isDub: Bool,
        streamResolver: @escaping @Sendable (Int) async throws -> ResolvedDownloadableStream
    ) -> Int {
        if wifiOnly && !isOnWiFi { return 0 }
        var queued = 0
        for ep in episodes {
            if downloadEpisodeManually(
                item: item,
                episodeNumber: ep.number,
                episodeTitle: ep.title,
                isDub: isDub,
                streamResolver: streamResolver
            ) {
                queued += 1
            }
        }
        return queued
    }

    func togglePauseDownload(id: String) {
        if let paused = pausedJobs.removeValue(forKey: id) {
            var prog = activeDownloads[id] ?? EpisodeDownloadProgress(
                id: id,
                anilistId: paused.job.item.anilistId ?? 0,
                animeTitle: paused.job.item.title,
                episodeNumber: paused.job.episodeNumber,
                isDub: paused.job.isDub,
                fraction: 0.05,
                bytesWritten: 0,
                isPinned: paused.job.isPinned,
                isPaused: false,
                statusLabel: "Resuming..."
            )
            prog.isPaused = false
            prog.statusLabel = "Resuming..."
            activeDownloads[id] = prog
            manualQueue.insert(paused.job, at: 0)
            pausedResumeDataByKey[id] = paused.resumeData
            pumpManualQueueIfNeeded()
            return
        }

        if activeManualJobId == id {
            guard let prog = activeDownloads[id] else { return }
            let runningJob = currentManualJobSnapshot
            Task { @MainActor in
                let resumeData = await activeManualMP4Coordinator?.cancelWithResumeData()
                activeManualTask?.cancel()
                activeManualTask = nil
                activeManualJobId = nil
                activeManualMP4Coordinator = nil
                if let runningJob {
                    pausedJobs[id] = (runningJob, resumeData)
                    var pausedProg = prog
                    pausedProg.isPaused = true
                    pausedProg.statusLabel = "Paused"
                    activeDownloads[id] = pausedProg
                }
                pumpManualQueueIfNeeded()
            }
        } else if let idx = manualQueue.firstIndex(where: { $0.id == id }) {
            let job = manualQueue.remove(at: idx)
            pausedJobs[id] = (job, nil)
            if var prog = activeDownloads[id] {
                prog.isPaused = true
                prog.statusLabel = "Paused"
                activeDownloads[id] = prog
            }
        }
    }

    func cancelDownload(id: String) {
        pausedJobs.removeValue(forKey: id)
        pausedResumeDataByKey.removeValue(forKey: id)
        manualQueue.removeAll { $0.id == id }
        autoPreCacheQueue.removeAll { $0.id == id }

        if activeManualJobId == id {
            activeManualMP4Coordinator?.cancelImmediately()
            activeManualTask?.cancel()
            activeManualTask = nil
            activeManualJobId = nil
            activeManualMP4Coordinator = nil
            pumpManualQueueIfNeeded()
        }
        if activeAutoJobId == id {
            activeAutoTask?.cancel()
            activeAutoTask = nil
            activeAutoJobId = nil
            pumpAutoQueueIfNeeded()
        }

        activeDownloads.removeValue(forKey: id)
        removeDirectoriesForKey(id)
    }

    @ObservationIgnored private var currentManualJobSnapshot: QueuedEpisodeJob?
    @ObservationIgnored private var pausedResumeDataByKey: [String: Data] = [:]

    // MARK: - Automatic Rolling Pre-Cache (Triggered ONLY after >= 30% Watched)

    func triggerRollingPreCacheIfEligible(
        item: MediaItem,
        currentEpisodeNumber: Int,
        availableEpisodeNumbers: [Int],
        isDub: Bool,
        streamResolver: @escaping @Sendable (Int) async throws -> ResolvedDownloadableStream
    ) {
        guard smartPreCacheEnabled,
              episodesToCacheAhead > 0,
              (!wifiOnly || isOnWiFi),
              let alId = item.anilistId else {
            return
        }

        let sortedNums = availableEpisodeNumbers.sorted()
        let candidates: [Int]
        if let curIdx = sortedNums.firstIndex(of: currentEpisodeNumber) {
            let upper = min(sortedNums.count, curIdx + 1 + episodesToCacheAhead)
            candidates = Array(sortedNums[(curIdx + 1)..<upper])
        } else {
            let maxEp = item.totalCount ?? (currentEpisodeNumber + episodesToCacheAhead)
            candidates = (1...episodesToCacheAhead)
                .map { currentEpisodeNumber + $0 }
                .filter { $0 <= maxEp }
        }

        guard !candidates.isEmpty else { return }

        for epNum in candidates {
            let key = Self.episodeKey(anilistId: alId, episodeNumber: epNum, isDub: isDub)
            if let existing = records[key], verifyFilesExist(for: existing) {
                continue
            }
            if activeDownloads[key] != nil {
                continue
            }
            if autoPreCacheQueue.contains(where: { $0.id == key }) || manualQueue.contains(where: { $0.id == key }) {
                continue
            }

            let job = QueuedEpisodeJob(
                id: key,
                item: item,
                episodeNumber: epNum,
                episodeTitleHint: nil,
                isDub: isDub,
                isPinned: false,
                streamResolver: streamResolver
            )
            autoPreCacheQueue.append(job)
        }

        pumpAutoQueueIfNeeded()
    }

    func cancelAutoPreCache() {
        for job in autoPreCacheQueue {
            if activeDownloads[job.id]?.isPinned == false {
                activeDownloads.removeValue(forKey: job.id)
            }
        }
        autoPreCacheQueue.removeAll()

        if let autoId = activeAutoJobId {
            activeAutoTask?.cancel()
            activeAutoTask = nil
            activeAutoJobId = nil
            if activeDownloads[autoId]?.isPinned == false {
                activeDownloads.removeValue(forKey: autoId)
                if records[autoId] == nil {
                    try? FileManager.default.removeItem(
                        at: autoCacheDir.appendingPathComponent(autoId, isDirectory: true)
                    )
                }
            }
        }
    }

    // MARK: - Post-Watch Cleanup & Eviction

    func handleEpisodeWatchedThreshold(
        anilistId: Int?,
        episodeNumber: Int,
        isDub: Bool
    ) -> PendingCacheCleanupPrompt? {
        guard let rec = record(anilistId: anilistId, episodeNumber: episodeNumber, isDub: isDub) else {
            return nil
        }

        switch postWatchPolicy {
        case .autoDelete:
            // Auto-delete only applies to auto-cached episodes; never silently wipe user's pinned manual downloads!
            if !rec.isPinnedDownload {
                deferredAutoDeleteIds.insert(rec.id)
            }
            return nil
        case .askMe:
            return PendingCacheCleanupPrompt(record: rec)
        case .keepUntilFull:
            return nil
        }
    }

    func flushDeferredAutoDeletes(excludingEpisodeId: String? = nil) {
        let toDelete = deferredAutoDeleteIds.filter { $0 != excludingEpisodeId }
        for id in toDelete {
            deferredAutoDeleteIds.remove(id)
            if let rec = records[id], !rec.isPinnedDownload {
                deleteCachedEpisode(id: id)
            }
        }
    }

    func deleteCachedEpisode(id: String) {
        deferredAutoDeleteIds.remove(id)
        cancelDownload(id: id)
        if let rec = records.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: directoryURL(for: rec))
        } else {
            removeDirectoriesForKey(id)
        }
    }

    func deleteAllForAnime(anilistId: Int, pinnedOnly: Bool = false) {
        let matching = records.values.filter {
            $0.anilistId == anilistId && (!pinnedOnly || $0.isPinnedDownload)
        }
        for rec in matching {
            deleteCachedEpisode(id: rec.id)
        }
    }

    func clearAutoCache() {
        cancelAutoPreCache()
        let nonPinned = records.values.filter { !$0.isPinnedDownload }
        for rec in nonPinned {
            records.removeValue(forKey: rec.id)
            try? FileManager.default.removeItem(at: directoryURL(for: rec))
        }
        deferredAutoDeleteIds.removeAll()
    }

    func clearAllManualDownloads() {
        let pinned = records.values.filter { $0.isPinnedDownload }
        for rec in pinned {
            deleteCachedEpisode(id: rec.id)
        }
    }

    func deleteAllCachedEpisodes(for anilistId: Int) {
        deleteAllForAnime(anilistId: anilistId, pinnedOnly: false)
    }

    @discardableResult
    func clearWatchedEpisodes(watchHistory: LocalWatchHistoryStore) -> Int {
        let watchedIds = records.values.filter { rec in
            guard let epProg = watchHistory.record(for: rec.anilistId)?.episodes[rec.episodeNumber] else {
                return false
            }
            if epProg.isCompleted { return true }
            return epProg.durationSeconds > 10 && (epProg.positionSeconds / epProg.durationSeconds) >= 0.85
        }.map(\.id)

        for id in watchedIds {
            deleteCachedEpisode(id: id)
        }
        return watchedIds.count
    }

    private func enforceAutoCacheLRULimit(protectedEpisodeId: String?) {
        guard maxAutoCacheGB > 0 else { return }
        let maxBytes = Int64(maxAutoCacheGB) * 1_073_741_824
        var currentBytes = autoCacheBytes
        guard currentBytes > maxBytes else { return }

        let evictable = records.values
            .filter { !$0.isPinnedDownload && $0.id != protectedEpisodeId }
            .sorted { $0.lastAccessedAt < $1.lastAccessedAt }

        for rec in evictable {
            guard currentBytes > maxBytes else { break }
            currentBytes -= rec.byteSize
            records.removeValue(forKey: rec.id)
            try? FileManager.default.removeItem(at: directoryURL(for: rec))
        }
    }

    // MARK: - Sequential Queue Workers (1 Active Manual + 1 Active Auto Pre-Cache)

    private func pumpManualQueueIfNeeded() {
        guard activeManualTask == nil, !manualQueue.isEmpty else { return }
        if wifiOnly && !isOnWiFi { return }

        let nextJob = manualQueue.removeFirst()
        activeManualJobId = nextJob.id
        currentManualJobSnapshot = nextJob
        let resumeData = pausedResumeDataByKey.removeValue(forKey: nextJob.id)

        activeManualTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeDownloadJob(nextJob, resumeData: resumeData)
            if self.activeManualJobId == nextJob.id {
                self.activeManualTask = nil
                self.activeManualJobId = nil
                self.currentManualJobSnapshot = nil
                self.activeManualMP4Coordinator = nil
                self.pumpManualQueueIfNeeded()
            }
        }
    }

    private func pumpAutoQueueIfNeeded() {
        guard activeAutoTask == nil, !autoPreCacheQueue.isEmpty else { return }
        guard smartPreCacheEnabled, episodesToCacheAhead > 0, (!wifiOnly || isOnWiFi) else {
            autoPreCacheQueue.removeAll()
            return
        }

        let nextJob = autoPreCacheQueue.removeFirst()
        if let existing = records[nextJob.id], verifyFilesExist(for: existing) {
            pumpAutoQueueIfNeeded()
            return
        }

        activeAutoJobId = nextJob.id
        if let alId = nextJob.item.anilistId {
            activeDownloads[nextJob.id] = EpisodeDownloadProgress(
                id: nextJob.id,
                anilistId: alId,
                animeTitle: nextJob.item.title,
                episodeNumber: nextJob.episodeNumber,
                isDub: nextJob.isDub,
                fraction: 0.01,
                bytesWritten: 0,
                isPinned: false,
                isPaused: false,
                statusLabel: "Pre-caching..."
            )
        }

        activeAutoTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeDownloadJob(nextJob, resumeData: nil)
            if self.activeAutoJobId == nextJob.id {
                self.activeAutoTask = nil
                self.activeAutoJobId = nil
                self.pumpAutoQueueIfNeeded()
            }
        }
    }

    private func executeDownloadJob(_ job: QueuedEpisodeJob, resumeData: Data?) async {
        guard let alId = job.item.anilistId else {
            activeDownloads.removeValue(forKey: job.id)
            return
        }

        // Check if user upgraded to pinned while queued
        let finalIsPinned = job.isPinned || (activeDownloads[job.id]?.isPinned == true)
        let targetRoot = finalIsPinned ? pinnedDownloadsDir : autoCacheDir
        let episodeDir = targetRoot.appendingPathComponent(job.id, isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: episodeDir, withIntermediateDirectories: true)
        if finalIsPinned {
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            var mutableDir = episodeDir
            try? mutableDir.setResourceValues(rv)
        }

        updateJobProgress(id: job.id, fraction: 0.03, bytes: 0, label: "Resolving stream...")

        do {
            try Task.checkCancellation()
            let resolved = try await job.streamResolver(job.episodeNumber)
            try Task.checkCancellation()

            guard let streamURL = URL(string: resolved.streamURL) else {
                throw EpisodeCacheError.invalidStreamURL
            }

            // Probe whether stream is HLS (.m3u8) or direct MP4
            let isLikelyHLS = streamURL.path.lowercased().hasSuffix(".m3u8")
                || resolved.streamURL.lowercased().contains(".m3u8")
                || resolved.streamURL.lowercased().contains("m3u8")

            var isHLS = isLikelyHLS
            var prefetchedPlaylistText: String? = nil
            var prefetchedBaseURL: URL = streamURL

            if !isLikelyHLS && resumeData == nil {
                var probeReq = Self.makeRequest(url: streamURL, headers: resolved.headers, timeout: 20)
                probeReq.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
                if let (probeData, probeResp) = try? await URLSession.shared.data(for: probeReq) {
                    let mime = (probeResp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                    let sample = String(data: probeData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if sample.hasPrefix("#EXTM3U") || mime.contains("mpegurl") {
                        isHLS = true
                        // Fetch full playlist if range truncated it
                        let fullReq = Self.makeRequest(url: streamURL, headers: resolved.headers, timeout: 25)
                        let (fullData, fullResp) = try await URLSession.shared.data(for: fullReq)
                        prefetchedPlaylistText = String(data: fullData, encoding: .utf8)
                        prefetchedBaseURL = fullResp.url ?? streamURL
                    }
                }
            }

            let mainFilename: String
            var totalBytes: Int64 = 0

            if isHLS {
                mainFilename = "index.m3u8"
                totalBytes = try await downloadHLSStream(
                    jobId: job.id,
                    initialURL: prefetchedBaseURL,
                    prefetchedText: prefetchedPlaylistText,
                    headers: resolved.headers,
                    into: episodeDir
                )
            } else {
                mainFilename = "video.mp4"
                let destFile = episodeDir.appendingPathComponent(mainFilename, isDirectory: false)
                let req = Self.makeRequest(url: streamURL, headers: resolved.headers, timeout: 60)
                let jobId = job.id
                let lastUIUpdate = LockTimestamp()

                let coordinator = DirectFileDownloadCoordinator(destinationURL: destFile) { [weak self] frac, written in
                    guard lastUIUpdate.shouldEmit(minInterval: 0.16) else { return }
                    Task { @MainActor [weak self] in
                        self?.updateJobProgress(
                            id: jobId,
                            fraction: frac,
                            bytes: written,
                            label: "\(EpisodeCacheManager.formatBytes(written))"
                        )
                    }
                }
                if job.isPinned {
                    self.activeManualMP4Coordinator = coordinator
                }
                totalBytes = try await coordinator.download(request: req, resumeData: resumeData)
            }

            try Task.checkCancellation()

            // Download external subtitles (.vtt / .srt / .ass)
            var savedSubs: [CachedSubtitleTrack] = []
            for (idx, sub) in resolved.subtitles.enumerated() {
                guard let subURL = URL(string: sub.url) else { continue }
                let subReq = Self.makeRequest(url: subURL, headers: resolved.headers, timeout: 15)
                if let (subData, _) = try? await URLSession.shared.data(for: subReq), !subData.isEmpty {
                    let ext: String = {
                        let lower = sub.url.lowercased()
                        if lower.contains(".ass") { return "ass" }
                        if lower.contains(".srt") { return "srt" }
                        return "vtt"
                    }()
                    let subFilename = "sub_\(idx).\(ext)"
                    let subPath = episodeDir.appendingPathComponent(subFilename, isDirectory: false)
                    try? subData.write(to: subPath, options: [.atomic])
                    totalBytes += Int64(subData.count)
                    savedSubs.append(
                        CachedSubtitleTrack(
                            id: sub.id,
                            language: sub.language,
                            filename: subFilename,
                            isDefault: sub.isDefault ?? (idx == 0)
                        )
                    )
                }
            }

            let now = Date()
            let record = CachedEpisodeRecord(
                id: job.id,
                anilistId: alId,
                animeTitle: job.item.title,
                coverURL: job.item.coverURL,
                bannerURL: job.item.bannerURL,
                isNSFW: job.item.isNSFW,
                episodeNumber: job.episodeNumber,
                episodeTitle: resolved.episodeTitle ?? job.episodeTitleHint,
                isDub: job.isDub,
                providerId: resolved.providerId,
                providerName: resolved.providerName,
                isPinnedDownload: finalIsPinned,
                isHLS: isHLS,
                mainFilename: mainFilename,
                subtitles: savedSubs,
                byteSize: max(totalBytes, directoryByteSize(episodeDir)),
                createdAt: now,
                lastAccessedAt: now
            )

            saveManifest(record)
            records[job.id] = record
            activeDownloads.removeValue(forKey: job.id)

            if !finalIsPinned {
                enforceAutoCacheLRULimit(protectedEpisodeId: activePlaybackEpisodeId)
            }
        } catch is CancellationError {
            if pausedJobs[job.id] == nil {
                activeDownloads.removeValue(forKey: job.id)
                if records[job.id] == nil {
                    try? fm.removeItem(at: episodeDir)
                }
            }
        } catch {
            if pausedJobs[job.id] == nil {
                activeDownloads.removeValue(forKey: job.id)
                if records[job.id] == nil {
                    try? fm.removeItem(at: episodeDir)
                }
            }
        }
    }

    // MARK: - HLS (.m3u8) Playlist & Segment Downloader

    private func downloadHLSStream(
        jobId: String,
        initialURL: URL,
        prefetchedText: String?,
        headers: [String: String],
        into episodeDir: URL
    ) async throws -> Int64 {
        let firstText: String
        let firstBaseURL: URL
        if let prefetchedText, !prefetchedText.isEmpty {
            firstText = prefetchedText
            firstBaseURL = initialURL
        } else {
            let req = Self.makeRequest(url: initialURL, headers: headers, timeout: 25)
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw EpisodeCacheError.badHTTPStatus(http.statusCode)
            }
            guard let str = String(data: data, encoding: .utf8) else {
                throw EpisodeCacheError.emptyPlaylist
            }
            firstText = str
            firstBaseURL = resp.url ?? initialURL
        }

        let mediaPlaylistText: String
        let mediaBaseURL: URL

        if firstText.contains("#EXT-X-STREAM-INF") {
            guard let chosenVariantURL = Self.selectBestHLSVariant(playlist: firstText, baseURL: firstBaseURL) else {
                throw EpisodeCacheError.emptyPlaylist
            }
            let varReq = Self.makeRequest(url: chosenVariantURL, headers: headers, timeout: 25)
            let (varData, varResp) = try await URLSession.shared.data(for: varReq)
            if let http = varResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw EpisodeCacheError.badHTTPStatus(http.statusCode)
            }
            guard let varStr = String(data: varData, encoding: .utf8) else {
                throw EpisodeCacheError.emptyPlaylist
            }
            mediaPlaylistText = varStr
            mediaBaseURL = varResp.url ?? chosenVariantURL
        } else {
            mediaPlaylistText = firstText
            mediaBaseURL = firstBaseURL
        }

        struct SegmentItem: Sendable {
            let lineIndex: Int
            let remoteURL: URL
            let localFilename: String
        }

        let rawLines = mediaPlaylistText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var outputLines = rawLines
        var segments: [SegmentItem] = []
        var keyCounter = 0
        var mapCounter = 0
        var segCounter = 0
        var totalBytesWritten: Int64 = 0

        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#EXT-X-KEY:"), let uri = Self.extractQuotedURI(from: trimmed),
               let keyURL = URL(string: uri, relativeTo: mediaBaseURL)?.absoluteURL {
                let localKeyName = "enc_\(keyCounter).key"
                keyCounter += 1
                let keyReq = Self.makeRequest(url: keyURL, headers: headers, timeout: 20)
                let (keyData, _) = try await URLSession.shared.data(for: keyReq)
                try keyData.write(to: episodeDir.appendingPathComponent(localKeyName), options: [.atomic])
                totalBytesWritten += Int64(keyData.count)
                outputLines[idx] = Self.replaceQuotedURI(in: trimmed, with: localKeyName)
            } else if trimmed.hasPrefix("#EXT-X-MAP:"), let uri = Self.extractQuotedURI(from: trimmed),
                      let mapURL = URL(string: uri, relativeTo: mediaBaseURL)?.absoluteURL {
                let localMapName = "init_\(mapCounter).mp4"
                mapCounter += 1
                let mapReq = Self.makeRequest(url: mapURL, headers: headers, timeout: 25)
                let (mapData, _) = try await URLSession.shared.data(for: mapReq)
                try mapData.write(to: episodeDir.appendingPathComponent(localMapName), options: [.atomic])
                totalBytesWritten += Int64(mapData.count)
                outputLines[idx] = Self.replaceQuotedURI(in: trimmed, with: localMapName)
            } else if !trimmed.hasPrefix("#"),
                      let segURL = URL(string: trimmed, relativeTo: mediaBaseURL)?.absoluteURL {
                let ext = segURL.pathExtension.lowercased() == "m4s" ? "m4s" : "ts"
                let localSegName = String(format: "seg_%05d.%@", segCounter, ext)
                segCounter += 1
                segments.append(SegmentItem(lineIndex: idx, remoteURL: segURL, localFilename: localSegName))
                outputLines[idx] = localSegName
            }
        }

        guard !segments.isEmpty else {
            throw EpisodeCacheError.emptyPlaylist
        }

        if !outputLines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "#EXT-X-ENDLIST" }) {
            outputLines.append("#EXT-X-ENDLIST")
        }

        let totalCount = segments.count
        var completedCount = 0
        let batchSize = 3
        let lastUI = LockTimestamp()

        var cursor = 0
        while cursor < totalCount {
            try Task.checkCancellation()
            let end = min(cursor + batchSize, totalCount)
            let slice = Array(segments[cursor..<end])

            let batchBytes = try await withThrowingTaskGroup(of: Int64.self) { group in
                for seg in slice {
                    let targetFile = episodeDir.appendingPathComponent(seg.localFilename, isDirectory: false)
                    let segHeaders = headers
                    let remote = seg.remoteURL
                    group.addTask {
                        try Task.checkCancellation()
                        if FileManager.default.fileExists(atPath: targetFile.path),
                           let attrs = try? FileManager.default.attributesOfItem(atPath: targetFile.path),
                           let existingSize = (attrs[.size] as? NSNumber)?.int64Value,
                           existingSize > 0 {
                            return existingSize
                        }
                        let req = EpisodeCacheManager.makeRequest(url: remote, headers: segHeaders, timeout: 30)
                        let (segData, resp) = try await URLSession.shared.data(for: req)
                        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                            throw EpisodeCacheError.badHTTPStatus(http.statusCode)
                        }
                        try segData.write(to: targetFile, options: [.atomic])
                        return Int64(segData.count)
                    }
                }

                var sum: Int64 = 0
                for try await b in group {
                    sum += b
                }
                return sum
            }

            totalBytesWritten += batchBytes
            completedCount += slice.count
            cursor = end

            if lastUI.shouldEmit(minInterval: 0.14) || completedCount == totalCount {
                let frac = min(max(Double(completedCount) / Double(totalCount), 0.02), 0.99)
                updateJobProgress(
                    id: jobId,
                    fraction: frac,
                    bytes: totalBytesWritten,
                    label: "\(completedCount)/\(totalCount) · \(Self.formatBytes(totalBytesWritten))"
                )
            }
        }

        let rewrittenPlaylist = outputLines.joined(separator: "\n")
        let playlistURL = episodeDir.appendingPathComponent("index.m3u8", isDirectory: false)
        if let playlistData = rewrittenPlaylist.data(using: .utf8) {
            try playlistData.write(to: playlistURL, options: [.atomic])
            totalBytesWritten += Int64(playlistData.count)
        }

        return totalBytesWritten
    }

    private nonisolated static func selectBestHLSVariant(playlist: String, baseURL: URL) -> URL? {
        let lines = playlist
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        // Check which AUDIO group IDs use separate external URI tracks so we prefer muxed video+audio streams
        var externalAudioGroups = Set<String>()
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#EXT-X-MEDIA:") && trimmed.contains("TYPE=AUDIO") && trimmed.contains("URI=\"") {
                if let gid = extractAttribute("GROUP-ID", from: trimmed) {
                    externalAudioGroups.insert(gid)
                }
            }
        }

        struct VariantCandidate {
            let url: URL
            let height: Int
            let bandwidth: Int
            let hasExternalAudio: Bool
        }

        var candidates: [VariantCandidate] = []
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                let bw = Int(extractAttribute("BANDWIDTH", from: trimmed) ?? "0") ?? 0
                let resStr = extractAttribute("RESOLUTION", from: trimmed) ?? ""
                let height = Int(resStr.split(separator: "x").last ?? "0") ?? 0
                let audioGroup = extractAttribute("AUDIO", from: trimmed)
                let usesExtAudio = audioGroup.map { externalAudioGroups.contains($0) } ?? false

                var nextIdx = i + 1
                while nextIdx < lines.count {
                    let uriLine = lines[nextIdx].trimmingCharacters(in: .whitespaces)
                    if !uriLine.isEmpty && !uriLine.hasPrefix("#") {
                        if let resolved = URL(string: uriLine, relativeTo: baseURL)?.absoluteURL {
                            candidates.append(
                                VariantCandidate(
                                    url: resolved,
                                    height: height,
                                    bandwidth: bw,
                                    hasExternalAudio: usesExtAudio
                                )
                            )
                        }
                        break
                    }
                    nextIdx += 1
                }
                i = nextIdx
            }
            i += 1
        }

        guard !candidates.isEmpty else { return nil }
        let muxed = candidates.filter { !$0.hasExternalAudio }
        let pool = muxed.isEmpty ? candidates : muxed

        // Prefer 1080p -> 720p -> highest bandwidth <= 1080p -> first
        if let p1080 = pool.filter({ $0.height == 1080 }).max(by: { $0.bandwidth < $1.bandwidth }) {
            return p1080.url
        }
        if let p720 = pool.filter({ $0.height == 720 }).max(by: { $0.bandwidth < $1.bandwidth }) {
            return p720.url
        }
        return pool.max(by: { $0.bandwidth < $1.bandwidth })?.url ?? pool.first?.url
    }

    private nonisolated static func extractAttribute(_ key: String, from tagLine: String) -> String? {
        let quotedPattern = "\(key)=\"([^\"]+)\""
        if let regex = try? NSRegularExpression(pattern: quotedPattern),
           let match = regex.firstMatch(in: tagLine, range: NSRange(tagLine.startIndex..., in: tagLine)),
           let r = Range(match.range(at: 1), in: tagLine) {
            return String(tagLine[r])
        }
        let plainPattern = "\(key)=([^,\\s]+)"
        if let regex = try? NSRegularExpression(pattern: plainPattern),
           let match = regex.firstMatch(in: tagLine, range: NSRange(tagLine.startIndex..., in: tagLine)),
           let r = Range(match.range(at: 1), in: tagLine) {
            return String(tagLine[r])
        }
        return nil
    }

    private nonisolated static func extractQuotedURI(from line: String) -> String? {
        extractAttribute("URI", from: line)
    }

    private nonisolated static func replaceQuotedURI(in line: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "URI=\"[^\"]+\"") else { return line }
        let range = NSRange(line.startIndex..., in: line)
        return regex.stringByReplacingMatches(in: line, range: range, withTemplate: "URI=\"\(replacement)\"")
    }

    nonisolated static func makeRequest(url: URL, headers: [String: String], timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
        }
        return req
    }

    // MARK: - Persistence & File Utilities

    private func updateJobProgress(id: String, fraction: Double, bytes: Int64, label: String) {
        guard var prog = activeDownloads[id], !prog.isPaused else { return }
        prog.fraction = fraction
        prog.bytesWritten = bytes
        prog.statusLabel = label
        activeDownloads[id] = prog
    }

    private func directoryURL(for record: CachedEpisodeRecord) -> URL {
        let base = record.isPinnedDownload ? pinnedDownloadsDir : autoCacheDir
        return base.appendingPathComponent(record.id, isDirectory: true)
    }

    private func verifyFilesExist(for record: CachedEpisodeRecord) -> Bool {
        let dir = directoryURL(for: record)
        let mainFile = dir.appendingPathComponent(record.mainFilename, isDirectory: false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: mainFile.path),
              let attrs = try? fm.attributesOfItem(atPath: mainFile.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            return false
        }

        if record.isHLS {
            guard let playlist = try? String(contentsOf: mainFile, encoding: .utf8),
                  playlist.contains("#EXTM3U") else {
                return false
            }
            let firstSegment = playlist
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && !$0.hasPrefix("#") }
            guard let segName = firstSegment else {
                return false
            }
            let segURL = dir.appendingPathComponent(segName, isDirectory: false)
            guard fm.fileExists(atPath: segURL.path),
                  let segAttrs = try? fm.attributesOfItem(atPath: segURL.path),
                  let segSize = (segAttrs[.size] as? NSNumber)?.int64Value,
                  segSize > 0 else {
                return false
            }
        }
        return true
    }

    private func purgeCorruptRecord(_ record: CachedEpisodeRecord) {
        print("[EpisodeCacheManager] Removing stale/corrupt cached episode \(record.id) from disk.")
        records.removeValue(forKey: record.id)
        removeDirectoriesForKey(record.id)
    }

    private func promoteAutoCacheToPinned(_ existing: CachedEpisodeRecord) {
        let fm = FileManager.default
        let srcDir = autoCacheDir.appendingPathComponent(existing.id, isDirectory: true)
        let dstDir = pinnedDownloadsDir.appendingPathComponent(existing.id, isDirectory: true)
        try? fm.removeItem(at: dstDir)
        do {
            try fm.moveItem(at: srcDir, to: dstDir)
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            var mutableDst = dstDir
            try? mutableDst.setResourceValues(rv)

            var updated = existing
            updated.isPinnedDownload = true
            updated.lastAccessedAt = Date()
            records[updated.id] = updated
            saveManifest(updated)
            deferredAutoDeleteIds.remove(updated.id)
        } catch {
            // Keep existing record if move failed
        }
    }

    private func removeDirectoriesForKey(_ key: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: autoCacheDir.appendingPathComponent(key, isDirectory: true))
        try? fm.removeItem(at: pinnedDownloadsDir.appendingPathComponent(key, isDirectory: true))
    }

    private func saveManifest(_ record: CachedEpisodeRecord) {
        let dir = directoryURL(for: record)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifestURL = dir.appendingPathComponent("manifest.json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(record) {
            try? data.write(to: manifestURL, options: [.atomic])
        }
    }

    private func loadManifestsFromDisk() {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [String: CachedEpisodeRecord] = [:]

        func scan(root: URL, pinned: Bool) {
            guard let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
                return
            }
            for folder in folders {
                let manifestURL = folder.appendingPathComponent("manifest.json", isDirectory: false)
                guard let data = try? Data(contentsOf: manifestURL),
                      var rec = try? decoder.decode(CachedEpisodeRecord.self, from: data) else {
                    // Clean up partial incomplete folder left behind by app kill
                    try? fm.removeItem(at: folder)
                    continue
                }
                rec.isPinnedDownload = pinned
                let mainPath = folder.appendingPathComponent(rec.mainFilename, isDirectory: false)
                if fm.fileExists(atPath: mainPath.path) {
                    loaded[rec.id] = rec
                } else {
                    try? fm.removeItem(at: folder)
                }
            }
        }

        scan(root: autoCacheDir, pinned: false)
        scan(root: pinnedDownloadsDir, pinned: true)
        self.records = loaded
    }

    private func directoryByteSize(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                sum += Int64(size)
            }
        }
        return sum
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) || path.usesInterfaceType(.loopback)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasWiFi = self.isOnWiFi
                self.isOnWiFi = wifi
                if wifi && !wasWiFi {
                    self.pumpManualQueueIfNeeded()
                    self.pumpAutoQueueIfNeeded()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }
}

private final class LockTimestamp: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTime: TimeInterval = 0

    func shouldEmit(minInterval: TimeInterval) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        if now - lastTime >= minInterval {
            lastTime = now
            return true
        }
        return false
    }
}
