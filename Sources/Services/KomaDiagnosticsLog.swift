import Foundation
import UIKit

// MARK: - Lightweight Rolling In-App Diagnostics Logger (Cable-Free, Max 200 KB)

final class KomaDiagnosticsLog: @unchecked Sendable {
    static let shared = KomaDiagnosticsLog()

    private static let maxLogBytes = 200 * 1024
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let lock = NSLock()
    private let fileURL: URL
    private var jsInvocationCount: Int = 0
    private var memoryWarningCount: Int = 0
    private var installedExceptionHandler = false

    private init() {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        var dir = base.appendingPathComponent("KomaDiagnostics", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? dir.setResourceValues(rv)
        self.fileURL = dir.appendingPathComponent("KomaDiagnostics.log")
    }

    func installUncaughtExceptionHandler() {
        lock.lock()
        guard !installedExceptionHandler else {
            lock.unlock()
            return
        }
        installedExceptionHandler = true
        lock.unlock()

        NSSetUncaughtExceptionHandler { exception in
            let reason = exception.reason ?? "No reason"
            let name = exception.name.rawValue
            let stack = exception.callStackSymbols.prefix(12).joined(separator: " | ")
            KomaDiagnosticsLog.shared.recordSync("UNCAUGHT", "\(name): \(reason) :: \(stack)")
        }
        record("LIFECYCLE", "App session diagnostics ready")
    }

    func incrementJSInvocation() {
        lock.lock()
        jsInvocationCount += 1
        let count = jsInvocationCount
        lock.unlock()
        if count == 1 || count % 25 == 0 {
            record("JSC", "Total invocations: \(count)")
        }
    }

    func recordMemoryWarning() {
        lock.lock()
        memoryWarningCount += 1
        let count = memoryWarningCount
        lock.unlock()
        record("MEMORY", "didReceiveMemoryWarning #\(count)")
    }

    func record(_ category: String, _ message: String) {
        let line = "[\(Self.isoFormatter.string(from: Date()))] [\(category)] \(message)\n"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.appendLine(line)
        }
    }

    private func recordSync(_ category: String, _ message: String) {
        let line = "[\(Self.isoFormatter.string(from: Date()))] [\(category)] \(message)\n"
        appendLine(line)
    }

    private func appendLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            var existing = (try? Data(contentsOf: fileURL)) ?? Data()
            existing.append(data)
            if existing.count > Self.maxLogBytes {
                let trimStart = existing.count - Self.maxLogBytes
                existing = existing.subdata(in: trimStart..<existing.count)
            }
            try? existing.write(to: fileURL, options: [.atomic])
        } else {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    func exportReport(activeHLSSockets: Int) -> String {
        lock.lock()
        let jsCount = jsInvocationCount
        let memCount = memoryWarningCount
        let logText = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        lock.unlock()

        let header = [
            "=== Koma Diagnostics Report ===",
            "Generated: \(Self.isoFormatter.string(from: Date()))",
            "Version: \(KomaAppVersionInfo.fullBadge)",
            "Device: \(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)",
            "JS Invocations: \(jsCount)",
            "Memory Warnings: \(memCount)",
            "Active LocalHLS Connections: \(activeHLSSockets)",
            "================================"
        ].joined(separator: "\n")

        if logText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return header + "\n(No events recorded yet.)"
        }
        return header + "\n" + logText
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
