import SwiftUI
import WebKit

struct WebVerificationSheet: View {
    let request: WebVerificationManager.VerificationRequest
    var manager: WebVerificationManager = .shared

    @State private var estimatedProgress: Double = 0
    @State private var isLoading: Bool = true
    @State private var navigationError: String? = nil
    @State private var isFinishing: Bool = false
    @State private var webViewRef: WKWebView? = nil
    @State private var reloadToken: Int = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading && estimatedProgress < 1.0 {
                    ProgressView(value: estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }

                if let navigationError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(navigationError)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        Button("Retry") {
                            self.navigationError = nil
                            if let webViewRef {
                                if webViewRef.url != nil {
                                    webViewRef.reload()
                                } else {
                                    webViewRef.load(URLRequest(url: request.url))
                                }
                            } else {
                                reloadToken += 1
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }

                VerificationWebViewRepresentable(
                    url: request.url,
                    customUserAgent: request.customUserAgent,
                    reloadToken: reloadToken,
                    estimatedProgress: $estimatedProgress,
                    isLoading: $isLoading,
                    navigationError: $navigationError,
                    webViewRef: $webViewRef
                )

                Divider()

                HStack(spacing: 8) {
                    Image(systemName: "hand.tap")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Complete the verification or sign-in above, then tap Continue.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
            .navigationTitle(request.host)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        manager.cancelActiveVerification()
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 12) {
                        Button {
                            navigationError = nil
                            if let webViewRef {
                                if webViewRef.url != nil {
                                    webViewRef.reload()
                                } else {
                                    webViewRef.load(URLRequest(url: request.url))
                                }
                            } else {
                                reloadToken += 1
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Reload")

                        Button("Continue") {
                            Task {
                                isFinishing = true
                                await manager.completeActiveVerification(webView: webViewRef)
                                isFinishing = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isFinishing)
                    }
                }
            }
        }
        .onDisappear {
            manager.handleSheetDismissed(requestId: request.id)
        }
    }
}

private struct VerificationWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let customUserAgent: String?
    let reloadToken: Int
    @Binding var estimatedProgress: Double
    @Binding var isLoading: Bool
    @Binding var navigationError: String?
    @Binding var webViewRef: WKWebView?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        if let customUserAgent, !customUserAgent.isEmpty {
            webView.customUserAgent = customUserAgent
        }

        context.coordinator.observe(webView)
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.loadedURL = url

        DispatchQueue.main.async {
            self.webViewRef = webView
        }

        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if webView.url != nil {
                webView.reload()
            } else {
                webView.load(URLRequest(url: url))
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.invalidateObservers()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: VerificationWebViewRepresentable
        var lastReloadToken: Int = 0
        var loadedURL: URL?
        private var progressObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?

        init(parent: VerificationWebViewRepresentable) {
            self.parent = parent
        }

        func observe(_ webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                let value = wv.estimatedProgress
                DispatchQueue.main.async {
                    self?.parent.estimatedProgress = value
                }
            }
            loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                let loading = wv.isLoading
                DispatchQueue.main.async {
                    self?.parent.isLoading = loading
                }
            }
        }

        func invalidateObservers() {
            progressObservation?.invalidate()
            progressObservation = nil
            loadingObservation?.invalidate()
            loadingObservation = nil
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let targetURL = navigationAction.request.url {
                webView.load(URLRequest(url: targetURL))
            }
            return nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.navigationError = nil
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.navigationError = nil
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        private func handleNavigationError(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return
            }
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
                return
            }
            let message = error.localizedDescription
            DispatchQueue.main.async {
                self.parent.navigationError = message
            }
        }
    }
}
