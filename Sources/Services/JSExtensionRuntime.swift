import Foundation
import JavaScriptCore

// MARK: - Direct JS Extension Models

enum DirectMediaType: String, Codable, Hashable, Sendable {
    case manga
    case anime
}

struct DirectSourceModule: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let mediaType: DirectMediaType
    let version: String
    let lang: String
    let isNsfw: Bool
    let audioModes: [String]
    let scriptPath: String
    let baseUrl: String?
    let repoURL: String
    let scriptURL: String

    var supportsSub: Bool {
        if mediaType == .manga { return false }
        if audioModes.isEmpty { return true }
        return audioModes.contains { $0.lowercased() == "sub" }
    }

    var supportsDub: Bool {
        if mediaType == .manga { return false }
        return audioModes.contains { $0.lowercased() == "dub" }
    }

    var sanitizedFileKey: String {
        let raw = "\(repoURL)|\(id)"
        var hash: UInt64 = 14695981039346656037
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let cleanId = id.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return "\(cleanId)-\(String(hash, radix: 16))"
    }
}

struct DirectMediaResult: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let coverUrl: String?
    let sourceId: String
    var moduleName: String? = nil
    var genres: [String] = []
    var tags: [String] = []
    var badge: String? = nil

    var uniqueKey: String {
        "\(sourceId)::\(id)"
    }
}

enum DirectRepoCategoryKind: String, Codable, Hashable, Sendable {
    case section
    case genre
    case sort
    case tag
}

struct DirectRepoCategory: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: String
    let kind: DirectRepoCategoryKind
}

enum DirectRepoFilterSelectionMode: String, Codable, Hashable, Sendable {
    case single
    case multi
}

struct DirectRepoFilterOption: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let value: String
    var url: String? = nil
}

struct DirectRepoFilterGroup: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let selectionMode: DirectRepoFilterSelectionMode
    let options: [DirectRepoFilterOption]
}

struct DirectRepoBrowsePage: Codable, Hashable, Sendable {
    let items: [DirectMediaResult]
    let hasNextPage: Bool
    var discoveredCategories: [DirectRepoCategory]? = nil
}

struct DirectRepoTaxonomy: Codable, Hashable, Sendable {
    let sections: [DirectRepoCategory]
    let filterGroups: [DirectRepoFilterGroup]
    let discoveredFromWebsite: Bool
    let fetchedAt: Date

    var isEmpty: Bool {
        sections.isEmpty && filterGroups.isEmpty
    }
}

struct DirectMediaDetail: Codable, Hashable, Sendable {
    let title: String?
    let description: String?
    let coverUrl: String?
    let genres: [String]
    let tags: [String]
    let categoryLinks: [DirectRepoCategory]
}

struct DirectChapter: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let number: Double
    let name: String
    let scanlator: String?
    let uploadDate: String?

    var formattedChapterNumber: String {
        if number.rounded() == number {
            return String(Int(number))
        }
        return String(format: "%.1f", number)
    }

    var sanitizedFolderNumber: String {
        formattedChapterNumber
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
    }

    /// Deterministic negative Int ID so offline chapter records never collide with positive Suwayomi IDs.
    var stableNegativeIntId: Int {
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let masked = Int(hash & 0x3FFF_FFFF)
        return -(masked + 1)
    }

    func asSuwayomiChapter(mangaId: Int = -1) -> SuwayomiChapter {
        SuwayomiChapter(
            id: stableNegativeIntId,
            mangaId: mangaId,
            name: name,
            chapterNumber: number,
            isRead: false,
            isDownloaded: false,
            pageCount: 0,
            scanlator: scanlator,
            uploadDate: uploadDate,
            lastPageRead: 0
        )
    }
}

struct DirectPage: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(index)-\(url)" }
    let index: Int
    let url: String
    let headers: [String: String]
}

struct DirectEpisode: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let number: Int
    let title: String?
    let hasSub: Bool
    let hasDub: Bool
}

struct DirectSubtitle: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let lang: String
    let label: String
}

struct DirectStreamSource: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(quality)|\(url)" }
    let url: String
    let headers: [String: String]
    let subtitles: [DirectSubtitle]
    let quality: String
}

// MARK: - Runtime Errors

enum JSExtensionError: LocalizedError, Sendable {
    case scriptMissing(String)
    case jsException(String, logs: [String])
    case functionNotFound(String, logs: [String])
    case invalidReturnValue(String, logs: [String])
    case timeout(String, logs: [String])
    case cancelled

    var logs: [String] {
        switch self {
        case .scriptMissing:
            return []
        case .jsException(_, let logs),
             .functionNotFound(_, let logs),
             .invalidReturnValue(_, let logs),
             .timeout(_, let logs):
            return logs
        case .cancelled:
            return []
        }
    }

    var errorDescription: String? {
        switch self {
        case .scriptMissing(let detail):
            return "Script not cached: \(detail)"
        case .jsException(let msg, _):
            return "JS error: \(msg)"
        case .functionNotFound(let fn, _):
            return "Module does not export '\(fn)'."
        case .invalidReturnValue(let detail, _):
            return "Invalid module return value: \(detail)"
        case .timeout(let fn, _):
            return "Module '\(fn)' timed out after 30s."
        case .cancelled:
            return "Operation was cancelled."
        }
    }
}

// MARK: - Thread-Safe Helpers

private final class JSLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ level: String, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        if entries.count < 200 {
            entries.append("[\(level)] \(message)")
        }
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private final class JSTimeoutController: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let timeoutSeconds: TimeInterval
    private let onTimeout: @Sendable () -> Void
    private var workItem: DispatchWorkItem?
    private var activeVerifications = 0
    private var isInvalidated = false

    init(queue: DispatchQueue, timeoutSeconds: TimeInterval = 30, onTimeout: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.timeoutSeconds = timeoutSeconds
        self.onTimeout = onTimeout
    }

    func schedule() {
        lock.lock()
        defer { lock.unlock() }
        guard !isInvalidated, activeVerifications == 0 else { return }
        workItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onTimeout()
        }
        workItem = item
        queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: item)
    }

    func pauseForVerification() {
        lock.lock()
        defer { lock.unlock() }
        activeVerifications += 1
        workItem?.cancel()
        workItem = nil
    }

    func resumeAfterVerification() {
        lock.lock()
        activeVerifications = max(0, activeVerifications - 1)
        let shouldReschedule = !isInvalidated && activeVerifications == 0
        lock.unlock()
        if shouldReschedule {
            schedule()
        }
    }

    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        isInvalidated = true
        workItem?.cancel()
        workItem = nil
    }
}

private final class OneShotContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var onSettled: (() -> Void)?

    init(_ continuation: CheckedContinuation<T, Error>, onSettled: @escaping () -> Void) {
        self.continuation = continuation
        self.onSettled = onSettled
    }

    func resume(with result: Result<T, Error>) {
        let cont: CheckedContinuation<T, Error>?
        let cleanup: (() -> Void)?
        lock.lock()
        cont = continuation
        continuation = nil
        cleanup = onSettled
        onSettled = nil
        lock.unlock()

        if let cont {
            switch result {
            case .success(let value):
                cont.resume(returning: value)
            case .failure(let error):
                cont.resume(throwing: error)
            }
        }
        cleanup?()
    }
}

private final class JSFetchTaskTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var isCancelled = false

    func register(_ task: Task<Void, Never>) -> UUID? {
        let id = UUID()
        lock.lock()
        if isCancelled {
            lock.unlock()
            task.cancel()
            return nil
        }
        tasks[id] = task
        lock.unlock()
        return id
    }

    func remove(_ id: UUID?) {
        guard let id else { return }
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        isCancelled = true
        let pending = Array(tasks.values)
        tasks.removeAll()
        lock.unlock()
        for task in pending {
            task.cancel()
        }
    }
}

// MARK: - JavaScriptCore Runtime

final class JSExtensionRuntime: @unchecked Sendable {
    private let jsQueue = DispatchQueue(label: "com.koma.js.runtime", qos: .userInitiated)

    func search(module: DirectSourceModule, query: String) async throws -> [DirectMediaResult] {
        try await search(module: module, query: query, selectedFilters: [:], page: 1)
    }

    func search(
        module: DirectSourceModule,
        query: String,
        selectedFilters: [String: [String]],
        page: Int = 1
    ) async throws -> [DirectMediaResult] {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsArray: [Any] = selectedFilters.isEmpty && page == 1
            ? [query]
            : [query, selectedFilters, page]
        let argsData = try JSONSerialization.data(withJSONObject: argsArray)
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let resultJSON = try await invokeScript(script: script, functionName: "search", argsJSON: argsJSON)
        return try decodeSearchResults(from: resultJSON, module: module)
    }

    func getCategories(module: DirectSourceModule) async throws -> [DirectRepoCategory]? {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        do {
            let resultJSON = try await invokeScript(script: script, functionName: "getCategories", argsJSON: "[]")
            return decodeCategories(from: resultJSON)
        } catch JSExtensionError.functionNotFound {
            return nil
        }
    }

    func getFilters(module: DirectSourceModule) async throws -> [DirectRepoFilterGroup]? {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        do {
            let resultJSON = try await invokeScript(script: script, functionName: "getFilters", argsJSON: "[]")
            return decodeFilterGroups(from: resultJSON)
        } catch JSExtensionError.functionNotFound {
            return nil
        }
    }

    func browse(
        module: DirectSourceModule,
        categoryIdOrUrl: String,
        selectedFilters: [String: [String]],
        page: Int = 1
    ) async throws -> DirectRepoBrowsePage? {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsData = try JSONSerialization.data(withJSONObject: [categoryIdOrUrl, selectedFilters, page])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        do {
            let resultJSON = try await invokeScript(script: script, functionName: "browse", argsJSON: argsJSON)
            return decodeBrowsePage(from: resultJSON, module: module)
        } catch JSExtensionError.functionNotFound {
            return nil
        }
    }

    func getDetails(module: DirectSourceModule, mediaId: String) async throws -> DirectMediaDetail? {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsData = try JSONSerialization.data(withJSONObject: [mediaId])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        do {
            let resultJSON = try await invokeScript(script: script, functionName: "getDetails", argsJSON: argsJSON)
            return decodeMediaDetail(from: resultJSON)
        } catch JSExtensionError.functionNotFound {
            return nil
        }
    }

    func getChapters(module: DirectSourceModule, mediaId: String) async throws -> [DirectChapter] {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsData = try JSONSerialization.data(withJSONObject: [mediaId])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let resultJSON = try await invokeScript(script: script, functionName: "getChapters", argsJSON: argsJSON)
        return try decodeChapters(from: resultJSON)
    }

    func getPages(module: DirectSourceModule, chapterId: String) async throws -> [DirectPage] {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsData = try JSONSerialization.data(withJSONObject: [chapterId])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let resultJSON = try await invokeScript(script: script, functionName: "getPages", argsJSON: argsJSON)
        return try decodePages(from: resultJSON)
    }

    func getEpisodes(module: DirectSourceModule, mediaId: String) async throws -> [DirectEpisode] {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let argsData = try JSONSerialization.data(withJSONObject: [mediaId])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let resultJSON = try await invokeScript(script: script, functionName: "getEpisodes", argsJSON: argsJSON)
        return try decodeEpisodes(from: resultJSON)
    }

    func getStreams(module: DirectSourceModule, episodeId: String, audioMode: String) async throws -> [DirectStreamSource] {
        let script = try await DirectRepoService.loadOrDownloadScript(for: module)
        let normalizedMode = audioMode.lowercased() == "dub" ? "dub" : "sub"
        let argsData = try JSONSerialization.data(withJSONObject: [episodeId, normalizedMode])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let resultJSON = try await invokeScript(script: script, functionName: "getStream", argsJSON: argsJSON)
        return try decodeStreams(from: resultJSON)
    }

    func getStream(module: DirectSourceModule, episodeId: String, audioMode: String) async throws -> DirectStreamSource {
        let streams = try await getStreams(module: module, episodeId: episodeId, audioMode: audioMode)
        guard let first = streams.first else {
            throw JSExtensionError.invalidReturnValue("getStream returned no playable URL.", logs: [])
        }
        return first
    }

    func testSearch(module: DirectSourceModule, query: String) async -> (results: [DirectMediaResult], logs: [String], error: String?) {
        let logsBuffer = JSLogBuffer()
        do {
            let script = try await DirectRepoService.loadOrDownloadScript(for: module)
            let argsData = try JSONSerialization.data(withJSONObject: [query])
            let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
            let resultJSON = try await invokeScript(
                script: script,
                functionName: "search",
                argsJSON: argsJSON,
                externalLogBuffer: logsBuffer
            )
            let results = try decodeSearchResults(from: resultJSON, module: module)
            return (results, logsBuffer.snapshot(), nil)
        } catch let jsErr as JSExtensionError {
            let combinedLogs = jsErr.logs.isEmpty ? logsBuffer.snapshot() : jsErr.logs
            return ([], combinedLogs, jsErr.localizedDescription)
        } catch {
            return ([], logsBuffer.snapshot(), error.localizedDescription)
        }
    }

    // MARK: - Isolated JSContext Execution

    private func invokeScript(
        script: String,
        functionName: String,
        argsJSON: String,
        externalLogBuffer: JSLogBuffer? = nil
    ) async throws -> String {
        let queue = self.jsQueue
        let logBuffer = externalLogBuffer ?? JSLogBuffer()
        let fetchTracker = JSFetchTaskTracker()
        KomaDiagnosticsLog.shared.incrementJSInvocation()

        var guardRef: OneShotContinuation<String>?

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                var vmHolder: JSVirtualMachine? = JSVirtualMachine()
                var contextHolder: JSContext? = JSContext(virtualMachine: vmHolder!)

                var timeoutController: JSTimeoutController?
                let oneShot = OneShotContinuation(continuation) {
                    timeoutController?.invalidate()
                    fetchTracker.cancelAll()
                    queue.async {
                        if let ctx = contextHolder {
                            ctx.exceptionHandler = nil
                            let clearedGlobals = [
                                "__komaConsoleLog",
                                "__komaAtob",
                                "__komaBtoa",
                                "__komaNativeFetch",
                                "__komaOnResolve",
                                "__komaOnReject",
                                "__komaInvoke",
                                "KomaSource",
                                "fetchv2",
                                "komaFetch"
                            ]
                            for name in clearedGlobals {
                                ctx.setObject(nil, forKeyedSubscript: name as NSString)
                            }
                            JSGarbageCollect(ctx.jsGlobalContextRef)
                        }
                        contextHolder = nil
                        vmHolder = nil
                    }
                }
                guardRef = oneShot

                let controller = JSTimeoutController(queue: queue, timeoutSeconds: 30) {
                    oneShot.resume(with: .failure(JSExtensionError.timeout(functionName, logs: logBuffer.snapshot())))
                }
                timeoutController = controller
                controller.schedule()

                queue.async {
                    guard let context = contextHolder else { return }

                    context.exceptionHandler = { _, exception in
                        let message = exception?.toString() ?? "Unknown JavaScript exception"
                        logBuffer.append("error", message)
                        oneShot.resume(with: .failure(JSExtensionError.jsException(message, logs: logBuffer.snapshot())))
                    }

                    // 1. Console bridge
                    let consoleBlock: @convention(block) (String, String) -> Void = { level, msg in
                        logBuffer.append(level, msg)
                    }
                    context.setObject(unsafeBitCast(consoleBlock, to: AnyObject.self), forKeyedSubscript: "__komaConsoleLog" as NSString)

                    // 2. Base64 polyfills (atob / btoa)
                    let atobBlock: @convention(block) (String) -> String = { encoded in
                        let trimmed = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let data = Data(base64Encoded: trimmed, options: .ignoreUnknownCharacters),
                              let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                            return ""
                        }
                        return str
                    }
                    context.setObject(unsafeBitCast(atobBlock, to: AnyObject.self), forKeyedSubscript: "__komaAtob" as NSString)

                    let btoaBlock: @convention(block) (String) -> String = { plain in
                        guard let data = plain.data(using: .utf8) else { return "" }
                        return data.base64EncodedString()
                    }
                    context.setObject(unsafeBitCast(btoaBlock, to: AnyObject.self), forKeyedSubscript: "__komaBtoa" as NSString)

                    // 3. HTTP fetch bridge (komaFetch / fetchv2)
                    let fetchBlock: @convention(block) (String, String, JSValue?, JSValue?) -> Void = { urlStr, optionsJSON, resolveFn, rejectFn in
                        guard let url = URL(string: urlStr) else {
                            queue.async {
                                _ = rejectFn?.call(withArguments: ["Invalid URL: \(urlStr)"])
                            }
                            return
                        }

                        var taskId: UUID?
                        let task = Task.detached {
                            defer { fetchTracker.remove(taskId) }
                            guard !Task.isCancelled else { return }
                            let result = await Self.performNativeFetch(
                                url: url,
                                urlStr: urlStr,
                                optionsJSON: optionsJSON,
                                allowInteractiveVerification: true,
                                onVerificationStart: { controller.pauseForVerification() },
                                onVerificationEnd: { controller.resumeAfterVerification() }
                            )
                            guard !Task.isCancelled else { return }
                            queue.async {
                                switch result {
                                case .success(let jsonStr):
                                    _ = resolveFn?.call(withArguments: [jsonStr])
                                case .failure(let error):
                                    _ = rejectFn?.call(withArguments: [error.localizedDescription])
                                }
                            }
                        }
                        taskId = fetchTracker.register(task)
                    }
                    context.setObject(unsafeBitCast(fetchBlock, to: AnyObject.self), forKeyedSubscript: "__komaNativeFetch" as NSString)

                    // 4. Completion callbacks
                    let onResolveBlock: @convention(block) (String) -> Void = { resultStr in
                        oneShot.resume(with: .success(resultStr))
                    }
                    context.setObject(unsafeBitCast(onResolveBlock, to: AnyObject.self), forKeyedSubscript: "__komaOnResolve" as NSString)

                    let onRejectBlock: @convention(block) (String) -> Void = { errorMsg in
                        if errorMsg.hasPrefix("__KOMA_MISSING_FN__:") {
                            let fn = String(errorMsg.dropFirst("__KOMA_MISSING_FN__:".count))
                            oneShot.resume(with: .failure(JSExtensionError.functionNotFound(fn, logs: logBuffer.snapshot())))
                        } else {
                            oneShot.resume(with: .failure(JSExtensionError.jsException(errorMsg, logs: logBuffer.snapshot())))
                        }
                    }
                    context.setObject(unsafeBitCast(onRejectBlock, to: AnyObject.self), forKeyedSubscript: "__komaOnReject" as NSString)

                    // 5. Evaluate runtime bootstrap + user script + invocation
                    context.evaluateScript(Self.bootstrapJS)
                    if context.exception != nil { return }

                    context.evaluateScript(script)
                    if context.exception != nil { return }

                    if let invokeFn = context.objectForKeyedSubscript("__komaInvoke") {
                        _ = invokeFn.call(withArguments: [functionName, argsJSON])
                    } else {
                        oneShot.resume(with: .failure(JSExtensionError.jsException("Bootstrap __komaInvoke missing.", logs: logBuffer.snapshot())))
                    }
                }
            }
        } onCancel: {
            guardRef?.resume(with: .failure(JSExtensionError.cancelled))
        }
    }

    private static let bootstrapJS = """
    var globalThis = this;
    var console = {
      log: function () { __komaConsoleLog("log", Array.prototype.slice.call(arguments).map(String).join(" ")); },
      info: function () { __komaConsoleLog("info", Array.prototype.slice.call(arguments).map(String).join(" ")); },
      warn: function () { __komaConsoleLog("warn", Array.prototype.slice.call(arguments).map(String).join(" ")); },
      error: function () { __komaConsoleLog("error", Array.prototype.slice.call(arguments).map(String).join(" ")); }
    };
    function atob(str) { return __komaAtob(String(str || "")); }
    function btoa(str) { return __komaBtoa(String(str || "")); }
    function komaFetch(url, options) {
      return new Promise(function (resolve, reject) {
        var optJson = "{}";
        try { optJson = JSON.stringify(options || {}); } catch (e) {}
        __komaNativeFetch(String(url), optJson, function (rawJson) {
          try {
            resolve(JSON.parse(rawJson));
          } catch (err) {
            reject(err);
          }
        }, function (errMsg) {
          reject(new Error(String(errMsg || "Network error")));
        });
      });
    }
    var fetchv2 = komaFetch;
    function __komaInvoke(fnName, argsJson) {
      try {
        var fn = null;
        if (typeof KomaSource === "object" && KomaSource !== null && typeof KomaSource[fnName] === "function") {
          fn = KomaSource[fnName];
        } else if (typeof globalThis[fnName] === "function") {
          fn = globalThis[fnName];
        } else {
          try {
            var candidate = (0, eval)(fnName);
            if (typeof candidate === "function") {
              fn = candidate;
            }
          } catch (_) {}
        }
        if (typeof fn !== "function") {
          __komaOnReject("__KOMA_MISSING_FN__:" + fnName);
          return;
        }
        var args = JSON.parse(argsJson || "[]");
        Promise.resolve().then(function () {
          return fn.apply(typeof KomaSource === "object" && KomaSource !== null ? KomaSource : null, args);
        }).then(function (result) {
          var out = JSON.stringify(typeof result === "undefined" ? null : result);
          __komaOnResolve(typeof out === "string" ? out : "null");
        }).catch(function (err) {
          var msg = err && err.message ? String(err.message) : String(err || "Promise rejected");
          __komaOnReject(msg);
        });
      } catch (err) {
        var syncMsg = err && err.message ? String(err.message) : String(err || "Invocation failed");
        __komaOnReject(syncMsg);
      }
    }
    """

    // MARK: - JSON Decoders

    private func decodeSearchResults(from json: String, module: DirectSourceModule) throws -> [DirectMediaResult] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            if json.trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                return []
            }
            throw JSExtensionError.invalidReturnValue("Expected array from search()", logs: [])
        }
        return raw.compactMap { dict in
            guard let idVal = dict["id"] else { return nil }
            let id = String(describing: idVal).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return nil }
            let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Untitled"
            let cover = (dict["coverUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceId = (dict["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let genres = (dict["genres"] as? [String]) ?? []
            let tags = (dict["tags"] as? [String]) ?? []
            let badge = (dict["badge"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return DirectMediaResult(
                id: id,
                title: title.isEmpty ? "Untitled" : title,
                coverUrl: (cover?.isEmpty == false) ? cover : nil,
                sourceId: (sourceId?.isEmpty == false) ? sourceId! : module.id,
                moduleName: module.name,
                genres: genres,
                tags: tags,
                badge: (badge?.isEmpty == false) ? badge : nil
            )
        }
    }

    private func decodeCategories(from json: String) -> [DirectRepoCategory] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return raw.compactMap { dict in
            let title = (dict["title"] as? String ?? dict["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let url = (dict["url"] as? String ?? dict["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (dict["id"] as? String ?? url).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !id.isEmpty else { return nil }
            let rawKind = (dict["kind"] as? String ?? "section").lowercased()
            let kind = DirectRepoCategoryKind(rawValue: rawKind) ?? .section
            return DirectRepoCategory(id: id, title: title, url: url.isEmpty ? id : url, kind: kind)
        }
    }

    private func decodeFilterGroups(from json: String) -> [DirectRepoFilterGroup] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return raw.compactMap { dict in
            let title = (dict["title"] as? String ?? dict["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (dict["id"] as? String ?? title.lowercased()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !id.isEmpty, let rawOpts = dict["options"] as? [[String: Any]] else { return nil }
            let modeStr = (dict["selectionMode"] as? String ?? dict["mode"] as? String ?? "multi").lowercased()
            let mode: DirectRepoFilterSelectionMode = modeStr == "single" ? .single : .multi
            let options: [DirectRepoFilterOption] = rawOpts.compactMap { opt in
                let oTitle = (opt["title"] as? String ?? opt["label"] as? String ?? opt["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let oVal = (opt["value"] as? String ?? opt["id"] as? String ?? oTitle).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !oTitle.isEmpty, !oVal.isEmpty else { return nil }
                let oUrl = (opt["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let oId = (opt["id"] as? String ?? oVal).trimmingCharacters(in: .whitespacesAndNewlines)
                return DirectRepoFilterOption(id: oId, title: oTitle, value: oVal, url: (oUrl?.isEmpty == false) ? oUrl : nil)
            }
            guard !options.isEmpty else { return nil }
            return DirectRepoFilterGroup(id: id, title: title, selectionMode: mode, options: options)
        }
    }

    private func decodeBrowsePage(from json: String, module: DirectSourceModule) -> DirectRepoBrowsePage {
        guard let data = json.data(using: .utf8) else {
            return DirectRepoBrowsePage(items: [], hasNextPage: false, discoveredCategories: nil)
        }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           let arrData = try? JSONSerialization.data(withJSONObject: arr),
           let arrStr = String(data: arrData, encoding: .utf8),
           let items = try? decodeSearchResults(from: arrStr, module: module) {
            return DirectRepoBrowsePage(items: items, hasNextPage: items.count >= 12, discoveredCategories: nil)
        }
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return DirectRepoBrowsePage(items: [], hasNextPage: false, discoveredCategories: nil)
        }
        var items: [DirectMediaResult] = []
        if let rawItems = dict["items"] as? [[String: Any]],
           let rawData = try? JSONSerialization.data(withJSONObject: rawItems),
           let rawStr = String(data: rawData, encoding: .utf8),
           let parsed = try? decodeSearchResults(from: rawStr, module: module) {
            items = parsed
        }
        let hasNext = (dict["hasNextPage"] as? Bool) ?? false
        var cats: [DirectRepoCategory]? = nil
        if let rawCats = dict["discoveredCategories"] as? [[String: Any]],
           let catData = try? JSONSerialization.data(withJSONObject: rawCats),
           let catStr = String(data: catData, encoding: .utf8) {
            let decoded = decodeCategories(from: catStr)
            if !decoded.isEmpty { cats = decoded }
        }
        return DirectRepoBrowsePage(items: items, hasNextPage: hasNext, discoveredCategories: cats)
    }

    private func decodeMediaDetail(from json: String) -> DirectMediaDetail? {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = (dict["description"] as? String ?? dict["synopsis"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cover = (dict["coverUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = (dict["genres"] as? [String]) ?? []
        let tags = (dict["tags"] as? [String]) ?? []
        var links: [DirectRepoCategory] = []
        if let rawLinks = dict["categoryLinks"] as? [[String: Any]],
           let linkData = try? JSONSerialization.data(withJSONObject: rawLinks),
           let linkStr = String(data: linkData, encoding: .utf8) {
            links = decodeCategories(from: linkStr)
        }
        return DirectMediaDetail(
            title: (title?.isEmpty == false) ? title : nil,
            description: (desc?.isEmpty == false) ? desc : nil,
            coverUrl: (cover?.isEmpty == false) ? cover : nil,
            genres: genres,
            tags: tags,
            categoryLinks: links
        )
    }

    private func decodeChapters(from json: String) throws -> [DirectChapter] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            if json.trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                return []
            }
            throw JSExtensionError.invalidReturnValue("Expected array from getChapters()", logs: [])
        }
        return raw.compactMap { dict in
            guard let idVal = dict["id"] else { return nil }
            let id = String(describing: idVal).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return nil }

            let number: Double
            if let num = dict["number"] as? Double {
                number = num
            } else if let numInt = dict["number"] as? Int {
                number = Double(numInt)
            } else if let numStr = dict["number"] as? String, let parsed = Double(numStr) {
                number = parsed
            } else {
                number = 0
            }

            let name = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Chapter \(number)"
            let scanlator = dict["scanlator"] as? String
            let uploadDate = dict["uploadDate"] as? String
            return DirectChapter(
                id: id,
                number: number,
                name: name.isEmpty ? "Chapter \(number)" : name,
                scanlator: scanlator,
                uploadDate: uploadDate
            )
        }
    }

    private func decodePages(from json: String) throws -> [DirectPage] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw JSExtensionError.invalidReturnValue("Expected array from getPages()", logs: [])
        }

        var pages: [DirectPage] = []
        for (idx, item) in raw.enumerated() {
            if let urlStr = item as? String {
                let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    pages.append(DirectPage(index: idx, url: clean, headers: [:]))
                }
            } else if let dict = item as? [String: Any],
                      let urlStr = dict["url"] as? String {
                let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    var headers: [String: String] = [:]
                    if let rawHeaders = dict["headers"] as? [String: Any] {
                        for (k, v) in rawHeaders {
                            headers[k] = String(describing: v)
                        }
                    }
                    pages.append(DirectPage(index: idx, url: clean, headers: headers))
                }
            }
        }
        return pages
    }

    /// Sanitizes raw stream or subtitle URLs returned by JS modules (HTML entities, JSON escapes, protocol-relative).
    nonisolated static func sanitizeStreamURL(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#038;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&#x2F;", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\\/", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
        if s.hasPrefix("//") {
            s = "https:" + s
        }
        let lower = s.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              let url = URL(string: s),
              url.host != nil else {
            return nil
        }
        return s
    }

    private func decodeEpisodes(from json: String) throws -> [DirectEpisode] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            if json.trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                return []
            }
            throw JSExtensionError.invalidReturnValue("Expected array from getEpisodes()", logs: [])
        }

        let mapped: [DirectEpisode] = raw.compactMap { dict in
            guard let idVal = dict["id"] else { return nil }
            let id = String(describing: idVal).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return nil }

            let epNumber: Int
            if let num = dict["number"] as? Int {
                epNumber = num
            } else if let numD = dict["number"] as? Double {
                epNumber = Int(numD.rounded())
            } else if let numStr = dict["number"] as? String, let parsed = Double(numStr) {
                epNumber = Int(parsed.rounded())
            } else {
                epNumber = 1
            }

            let safeNum = max(1, epNumber)
            let rawTitle = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTitle: String?
            if let rawTitle, !rawTitle.isEmpty {
                let formatted = SeanimeService.formattedEpisodeTitle(number: safeNum, rawTitle: rawTitle)
                cleanTitle = (formatted == "Episode \(safeNum)") ? nil : formatted
            } else {
                cleanTitle = nil
            }
            let hasSub = (dict["hasSub"] as? Bool) ?? true
            let hasDub = (dict["hasDub"] as? Bool) ?? false

            return DirectEpisode(
                id: id,
                number: safeNum,
                title: cleanTitle,
                hasSub: hasSub,
                hasDub: hasDub
            )
        }
        return mapped.sorted { $0.number < $1.number }
    }

    private func decodeStreams(from json: String) throws -> [DirectStreamSource] {
        guard let data = json.data(using: .utf8),
              let rawObj = try? JSONSerialization.jsonObject(with: data) else {
            throw JSExtensionError.invalidReturnValue("Expected stream object or array from getStream()", logs: [])
        }

        let dicts: [[String: Any]]
        if let arr = rawObj as? [[String: Any]] {
            dicts = arr
        } else if let single = rawObj as? [String: Any] {
            dicts = [single]
        } else {
            throw JSExtensionError.invalidReturnValue("Expected stream object or array from getStream()", logs: [])
        }

        var seenURLs = Set<String>()
        let parsed: [DirectStreamSource] = dicts.compactMap { dict in
            guard let rawUrl = dict["url"] as? String,
                  let urlStr = Self.sanitizeStreamURL(rawUrl),
                  seenURLs.insert(urlStr).inserted else {
                return nil
            }

            var headers: [String: String] = [:]
            if let rawHeaders = dict["headers"] as? [String: Any] {
                for (k, v) in rawHeaders {
                    headers[k] = String(describing: v)
                }
            }

            var subtitles: [DirectSubtitle] = []
            if let rawSubs = dict["subtitles"] as? [[String: Any]] {
                for sub in rawSubs {
                    guard let rawSubUrl = sub["url"] as? String,
                          let subUrl = Self.sanitizeStreamURL(rawSubUrl) else { continue }
                    let lang = (sub["lang"] as? String) ?? "en"
                    let label = (sub["label"] as? String) ?? lang.uppercased()
                    subtitles.append(DirectSubtitle(url: subUrl, lang: lang, label: label))
                }
            }

            let quality = (dict["quality"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "auto"
            return DirectStreamSource(
                url: urlStr,
                headers: headers,
                subtitles: subtitles,
                quality: quality.isEmpty ? "auto" : quality
            )
        }

        func score(_ src: DirectStreamSource) -> Int {
            let lowerURL = src.url.lowercased()
            let lowerQ = src.quality.lowercased()
            let isPreview = lowerURL.contains("preview")
                || lowerURL.contains("trailer")
                || lowerURL.contains("teaser")
                || lowerURL.contains("sample")
                || lowerQ.contains("preview")
            let previewPenalty = isPreview ? -1000 : 0
            let resScore: Int
            if lowerQ.contains("1080") || lowerURL.contains("1080") {
                resScore = 100
            } else if lowerQ.contains("720") || lowerURL.contains("720") {
                resScore = 70
            } else if lowerQ.contains("480") || lowerURL.contains("480") {
                resScore = 40
            } else if lowerQ.contains("360") || lowerURL.contains("360") {
                resScore = 20
            } else {
                resScore = 50
            }
            return previewPenalty + resScore
        }

        return parsed.sorted { score($0) > score($1) }
    }

    private static func performNativeFetch(
        url: URL,
        urlStr: String,
        optionsJSON: String,
        allowInteractiveVerification: Bool,
        overrideUserAgent: String? = nil,
        onVerificationStart: @escaping @Sendable () -> Void,
        onVerificationEnd: @escaping @Sendable () -> Void
    ) async -> Result<String, Error> {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = true

        var hasCustomUserAgent = false

        if let optData = optionsJSON.data(using: .utf8),
           let opts = try? JSONSerialization.jsonObject(with: optData) as? [String: Any] {
            if let method = opts["method"] as? String, !method.isEmpty {
                request.httpMethod = method.uppercased()
            }
            if let headers = opts["headers"] as? [String: Any] {
                for (k, v) in headers {
                    if k.caseInsensitiveCompare("User-Agent") == .orderedSame {
                        hasCustomUserAgent = true
                    }
                    request.setValue(String(describing: v), forHTTPHeaderField: k)
                }
            }
            if let bodyStr = opts["body"] as? String {
                request.httpBody = bodyStr.data(using: .utf8)
            }
        }

        if let overrideUserAgent, !overrideUserAgent.isEmpty {
            request.setValue(overrideUserAgent, forHTTPHeaderField: "User-Agent")
        } else if !hasCustomUserAgent,
                  let cachedUA = await WebVerificationManager.shared.userAgent(for: url),
                  !cachedUA.isEmpty {
            request.setValue(cachedUA, forHTTPHeaderField: "User-Agent")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let ok = (200...299).contains(status)
            var respHeaders: [String: String] = [:]
            if let allFields = http?.allHeaderFields {
                for (k, v) in allFields {
                    respHeaders[String(describing: k).lowercased()] = String(describing: v)
                }
            }

            let bodyString = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""

            if allowInteractiveVerification,
               WebVerificationManager.requiresInteractiveVerification(
                   statusCode: status,
                   headers: respHeaders,
                   body: bodyString
               ) {
                onVerificationStart()
                let targetURL = response.url ?? url
                let requestedUA = request.value(forHTTPHeaderField: "User-Agent")
                let outcome = await WebVerificationManager.shared.requestVerification(
                    for: targetURL,
                    userAgent: requestedUA
                )
                onVerificationEnd()

                if case .completed(let verifiedUA) = outcome {
                    return await performNativeFetch(
                        url: url,
                        urlStr: urlStr,
                        optionsJSON: optionsJSON,
                        allowInteractiveVerification: false,
                        overrideUserAgent: verifiedUA,
                        onVerificationStart: onVerificationStart,
                        onVerificationEnd: onVerificationEnd
                    )
                }
            }

            let payload: [String: Any] = [
                "status": status,
                "ok": ok,
                "headers": respHeaders,
                "body": bodyString,
                "finalUrl": response.url?.absoluteString ?? urlStr
            ]

            guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                  let jsonStr = String(data: jsonData, encoding: .utf8) else {
                return .failure(NSError(
                    domain: "JSExtensionRuntime",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to serialize HTTP response."]
                ))
            }
            return .success(jsonStr)
        } catch {
            return .failure(error)
        }
    }
}
