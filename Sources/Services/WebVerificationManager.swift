import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class WebVerificationManager {
    static let shared = WebVerificationManager()

    struct VerificationRequest: Identifiable, Equatable {
        let id: UUID
        let url: URL
        let host: String
        let customUserAgent: String?
    }

    enum VerificationOutcome: Sendable {
        case completed(userAgent: String?)
        case cancelled
    }

    var activeRequest: VerificationRequest? = nil
    private(set) var verifiedUserAgents: [String: String] = [:]

    @ObservationIgnored private var hostContinuations: [String: [CheckedContinuation<VerificationOutcome, Never>]] = [:]
    @ObservationIgnored private var pendingQueue: [VerificationRequest] = []
    @ObservationIgnored private var isCompleting = false

    private init() {}

    nonisolated static func normalizedHost(for url: URL) -> String {
        url.host?.lowercased() ?? url.absoluteString.lowercased()
    }

    func userAgent(for url: URL) -> String? {
        verifiedUserAgents[Self.normalizedHost(for: url)]
    }

    nonisolated static func requiresInteractiveVerification(
        statusCode: Int,
        headers: [String: String],
        body: String
    ) -> Bool {
        if let cfMitigated = headers["cf-mitigated"]?.lowercased(),
           cfMitigated.contains("challenge") {
            return true
        }

        guard [403, 429, 503].contains(statusCode) else {
            return false
        }

        let lowerBody = body.lowercased()
        let markers = [
            "cdn-cgi/challenge-platform",
            "just a moment",
            "cf-turnstile",
            "_cf_chl_opt",
            "verify you are human",
            "attention required! | cloudflare",
            "ddos-guard",
            "checking your browser"
        ]
        return markers.contains { lowerBody.contains($0) }
    }

    func requestVerification(for url: URL, userAgent: String?) async -> VerificationOutcome {
        let host = Self.normalizedHost(for: url)
        return await withCheckedContinuation { continuation in
            hostContinuations[host, default: []].append(continuation)

            let alreadyActiveOrQueued = activeRequest?.host == host
                || pendingQueue.contains(where: { $0.host == host })
            guard !alreadyActiveOrQueued else { return }

            let req = VerificationRequest(
                id: UUID(),
                url: url,
                host: host,
                customUserAgent: userAgent
            )
            if activeRequest == nil {
                activeRequest = req
            } else {
                pendingQueue.append(req)
            }
        }
    }

    func completeActiveVerification(webView: WKWebView?) async {
        guard let current = activeRequest, !isCompleting else { return }
        isCompleting = true
        defer { isCompleting = false }

        let cookieStore = WKWebsiteDataStore.default().httpCookieStore
        let allCookies = await cookieStore.allCookies()
        let host = current.host

        for cookie in allCookies {
            let cookieDomain = cookie.domain
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
            guard !cookieDomain.isEmpty else { continue }
            if cookieDomain == host
                || host.hasSuffix("." + cookieDomain)
                || cookieDomain.hasSuffix("." + host) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }

        var capturedUA: String? = nil
        if let webView {
            if let evaluated = try? await webView.evaluateJavaScript("navigator.userAgent") as? String,
               !evaluated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                capturedUA = evaluated
            } else if let custom = webView.customUserAgent, !custom.isEmpty {
                capturedUA = custom
            }
        }
        if capturedUA == nil, let reqUA = current.customUserAgent, !reqUA.isEmpty {
            capturedUA = reqUA
        }
        if let capturedUA, !capturedUA.isEmpty {
            verifiedUserAgents[host] = capturedUA
        }

        activeRequest = nil
        let continuations = hostContinuations.removeValue(forKey: host) ?? []
        for cont in continuations {
            cont.resume(returning: .completed(userAgent: capturedUA))
        }
        advanceQueueAfterDismiss()
    }

    func cancelActiveVerification() {
        guard let current = activeRequest else { return }
        activeRequest = nil
        let continuations = hostContinuations.removeValue(forKey: current.host) ?? []
        for cont in continuations {
            cont.resume(returning: .cancelled)
        }
        advanceQueueAfterDismiss()
    }

    func handleSheetDismissed(requestId: UUID) {
        if activeRequest?.id == requestId {
            cancelActiveVerification()
        }
    }

    private func advanceQueueAfterDismiss() {
        guard !pendingQueue.isEmpty, activeRequest == nil else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if activeRequest == nil, !pendingQueue.isEmpty {
                activeRequest = pendingQueue.removeFirst()
            }
        }
    }
}
