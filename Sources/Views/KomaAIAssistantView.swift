import SwiftUI
import UIKit

struct KomaAIAssistantView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let focusedItem: MediaItem?

    @State private var messages: [KomaAIChatMessage] = []
    @State private var inputText = ""
    @State private var isStreaming = false
    @State private var streamingTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var lastFailedPrompt: String?
    @State private var spoilerShield = true
    @State private var selectedRecommendedItem: MediaItem?
    @State private var isResolvingTitle = false
    @State private var resolvedMediaByTitle: [String: MediaItem] = [:]

    private var starterPrompts: [String] {
        if focusedItem != nil {
            return [
                "Recap up to my progress (no spoilers)",
                "Any filler episodes I can skip?",
                "Explain the characters/power system so far",
                "Anime/manga with this exact vibe"
            ]
        }
        return [
            "Based on what I just watched",
            "Like my top-rated favorites",
            "Next Dubbed Binge",
            "Worth a rewatch from my completed",
            "New Manhwa/Manga Pick"
        ]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: focusedItem?.coverURL,
                    accentHex: focusedItem?.accentHex
                )

                VStack(spacing: 0) {
                    statusHeaderBar

                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 14) {
                                if !store.aiConfig.isConfigured {
                                    notConfiguredCard
                                }

                                if messages.isEmpty {
                                    starterHeroSection
                                } else {
                                    ForEach(messages) { msg in
                                        messageRow(msg)
                                            .id(msg.id)
                                    }
                                }

                                if isStreaming && (messages.last?.role != .assistant || messages.last?.displayText.isEmpty == true) {
                                    HStack(spacing: 10) {
                                        ProgressView()
                                            .tint(store.selectedTheme.accentColor)
                                            .scaleEffect(0.85)
                                        Text("Thinking with \(store.aiConfig.activeModelDisplay)...")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(14)
                                    .komaEditorialCard(cornerRadius: 16)
                                    .id("thinking-bar")
                                }

                                if let errorMessage {
                                    diagnosticErrorCard(errorMessage)
                                        .id("error-card")
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .padding(.bottom, 22)
                        }
                        .onChange(of: messages.count) { _, _ in
                            scrollToBottom(proxy: proxy)
                        }
                        .onChange(of: messages.last?.displayText) { _, _ in
                            scrollToBottom(proxy: proxy)
                        }
                    }

                    if messages.isEmpty && store.aiConfig.isConfigured {
                        horizontalStarterStrip
                    }

                    composerBar
                }

                if isResolvingTitle {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    ProgressView("Opening title...")
                        .padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle("Koma AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !messages.isEmpty {
                        Button("Clear") {
                            stopStreaming()
                            messages.removeAll()
                            errorMessage = nil
                            lastFailedPrompt = nil
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        stopStreaming()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .navigationDestination(item: $selectedRecommendedItem) { item in
                MediaDetailView(item: item)
            }
            .onAppear {
                spoilerShield = store.aiSpoilerShieldDefault
            }
            .onDisappear {
                stopStreaming()
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        if let lastId = messages.last?.id {
            proxy.scrollTo(lastId, anchor: .bottom)
        }
    }

    private var statusHeaderBar: some View {
        HStack(spacing: 10) {
            KomaStatusDot(state: store.aiConfig.isConfigured ? .connected : .warning)

            VStack(alignment: .leading, spacing: 1) {
                if let focused = focusedItem {
                    Text(focused.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Text("\(focused.progressText) · \(store.aiConfig.activeModelDisplay)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("AniList Taste Engine")
                        .font(.caption.weight(.bold))
                    Text("\(store.library.filter { $0.source == .anilist }.count) titles · \(store.aiConfig.activeModelDisplay)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    spoilerShield.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: spoilerShield ? "shield.fill" : "shield.slash")
                    Text(spoilerShield ? "Spoiler Shield" : "Spoilers ON")
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    spoilerShield
                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                        : AnyShapeStyle(Color.primary.opacity(0.10)),
                    in: Capsule()
                )
                .foregroundStyle(spoilerShield ? .white : .secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var notConfiguredCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Gemini API Key Required", systemImage: "key.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
            Text("Open Settings → Koma AI Assistant and paste your Google AI Studio key (defaults to ultra-fast gemini-3.5-flash-lite).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    private var starterHeroSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(focusedItem == nil ? "What are we watching or reading next?" : "Ask anything about \(focusedItem?.title ?? "this title")")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text(
                    focusedItem == nil
                        ? "Grounded in your live AniList scores, active progress, and favorite genres."
                        : (spoilerShield
                            ? "Spoiler Shield is active — answers strictly stop at \(focusedItem?.progressText ?? "your progress")."
                            : "Spoiler Shield is off — full story discussion enabled.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.top, 10)

            ForEach(starterPrompts, id: \.self) { prompt in
                Button {
                    send(text: prompt)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(store.selectedTheme.accentColor)
                        Text(prompt)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .komaEditorialCard(cornerRadius: 14)
                }
                .buttonStyle(KomaPressStyle())
                .disabled(isStreaming || !store.aiConfig.isConfigured)
            }
        }
    }

    private var horizontalStarterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(starterPrompts, id: \.self) { prompt in
                    Button {
                        send(text: prompt)
                    } label: {
                        Text(prompt)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .komaEditorialCard(cornerRadius: 999)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isStreaming)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: KomaAIChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(msg.displayText)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        } else if !msg.displayText.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(.init(msg.displayText))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !msg.recommendedTitles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MENTIONED TITLES")
                            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                            .tracking(0.5)
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(msg.recommendedTitles, id: \.self) { title in
                                    let resolved = resolvedMediaByTitle[title]
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        if let resolved {
                                            selectedRecommendedItem = resolved
                                        } else {
                                            openTitle(title)
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if let resolved {
                                                PosterImage(urlString: resolved.coverURL, cornerRadius: 6)
                                                    .frame(width: 28, height: 40)
                                            } else {
                                                Image(systemName: "play.square.stack.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(store.selectedTheme.accentColor)
                                            }

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(resolved?.title ?? title)
                                                    .font(.caption.weight(.bold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                if let resolved {
                                                    HStack(spacing: 4) {
                                                        Text(resolved.badgeText)
                                                        if let avg = resolved.averageScore, avg > 0 {
                                                            Text("· \(avg)%")
                                                        }
                                                    }
                                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                }
                                            }

                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(store.selectedTheme.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(store.selectedTheme.accentColor.opacity(0.35), lineWidth: 0.5)
                                        )
                                    }
                                    .buttonStyle(KomaPressStyle())
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
            .komaEditorialCard(cornerRadius: 18)
        }
    }

    private func diagnosticErrorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Request Failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                Spacer()
                if let retryPrompt = lastFailedPrompt {
                    Button("Retry") {
                        send(text: retryPrompt, isRetry: true)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(store.selectedTheme.accentColor)
                }
            }
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(12)
        .komaEditorialCard(cornerRadius: 14)
    }

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField(
                focusedItem == nil ? "Ask Koma AI..." : "Ask about \(focusedItem?.title ?? "this title")...",
                text: $inputText,
                axis: .vertical
            )
            .lineLimit(1...4)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .komaEditorialCard(cornerRadius: 20)
            .onSubmit {
                sendCurrentInput()
            }

            if isStreaming {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    stopStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption.weight(.bold))
                        .frame(width: 40, height: 40)
                        .background(Color.red.opacity(0.88), in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    sendCurrentInput()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 40, height: 40)
                        .background(
                            canSend
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.12)),
                            in: Circle()
                        )
                        .foregroundStyle(canSend ? .white : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var canSend: Bool {
        !isStreaming
            && store.aiConfig.isConfigured
            && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func stopStreaming() {
        streamingTask?.cancel()
        streamingTask = nil
        isStreaming = false
    }

    private func sendCurrentInput() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }
        inputText = ""
        send(text: trimmed)
    }

    private func send(text: String, isRetry: Bool = false) {
        guard !isStreaming else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        errorMessage = nil
        lastFailedPrompt = nil

        if !isRetry {
            let userMsg = KomaAIChatMessage(role: .user, displayText: text)
            messages.append(userMsg)
        } else if messages.last?.role != .user {
            messages.append(KomaAIChatMessage(role: .user, displayText: text))
        }

        let historyForRequest = messages
        let placeholderId = UUID()
        messages.append(KomaAIChatMessage(id: placeholderId, role: .assistant, displayText: ""))
        isStreaming = true

        let configSnapshot = store.aiConfig
        let allowsRewatch = focusedItem != nil || WatchedExclusionIndex.userPromptRequestsRewatch(text)
        let exclusionSnapshot = store.buildWatchedExclusionIndex()
        let systemPrompt = KomaAIContextBuilder.buildSystemPrompt(
            library: store.library,
            watchHistory: store.watchHistory.sortedRecords,
            localRatings: store.allLocalRatings(),
            preferDub: store.seanimePreferDub,
            focusedItem: focusedItem,
            spoilerShield: spoilerShield
        )
        let aiService = store.aiService

        streamingTask = Task {
            defer {
                isStreaming = false
                streamingTask = nil
            }

            do {
                let finalReply = try await aiService.streamMessage(
                    config: configSnapshot,
                    systemInstruction: systemPrompt,
                    history: historyForRequest,
                    onPartialText: { partial in
                        await MainActor.run {
                            if let idx = messages.firstIndex(where: { $0.id == placeholderId }) {
                                messages[idx].displayText = partial
                            }
                        }
                    }
                )

                let filteredTitles = allowsRewatch
                    ? finalReply.recommendedTitles
                    : finalReply.recommendedTitles.filter { !exclusionSnapshot.isTitleStringAlreadyWatched($0) }

                if let idx = messages.firstIndex(where: { $0.id == placeholderId }) {
                    messages[idx] = KomaAIChatMessage(
                        id: placeholderId,
                        role: .assistant,
                        displayText: finalReply.displayText,
                        recommendedTitles: filteredTitles,
                        rawGeminiPartsJSON: finalReply.rawGeminiPartsJSON
                    )
                }
                if !filteredTitles.isEmpty {
                    Task {
                        await resolveRecommendedCards(
                            for: filteredTitles,
                            messageId: placeholderId,
                            allowsRewatch: allowsRewatch,
                            exclusion: exclusionSnapshot
                        )
                    }
                }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            } catch is CancellationError {
                // Keep whatever partial text already streamed; remove empty placeholder if stopped before first token
                if let idx = messages.firstIndex(where: { $0.id == placeholderId }),
                   messages[idx].displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    messages.remove(at: idx)
                } else if let idx = messages.firstIndex(where: { $0.id == placeholderId }) {
                    let parsed = aiService.parseRecommendedTitles(from: messages[idx].displayText)
                    messages[idx].recommendedTitles = allowsRewatch
                        ? parsed.titles
                        : parsed.titles.filter { !exclusionSnapshot.isTitleStringAlreadyWatched($0) }
                }
            } catch {
                if let idx = messages.firstIndex(where: { $0.id == placeholderId }),
                   messages[idx].displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    messages.remove(at: idx)
                }
                lastFailedPrompt = text
                errorMessage = error.localizedDescription
            }
        }
    }

    private func resolveRecommendedCards(
        for titles: [String],
        messageId: UUID,
        allowsRewatch: Bool,
        exclusion: WatchedExclusionIndex
    ) async {
        for title in titles.prefix(8) {
            if let cached = resolvedMediaByTitle[title] {
                if !allowsRewatch && exclusion.isAlreadyWatched(cached) {
                    removeExcludedTitleFromMessage(title, messageId: messageId)
                }
                continue
            }
            if let found = await store.findAniListTitleForAI(title) {
                if !allowsRewatch && exclusion.isAlreadyWatched(found) {
                    removeExcludedTitleFromMessage(title, messageId: messageId)
                } else {
                    resolvedMediaByTitle[title] = found
                }
            }
        }
    }

    private func removeExcludedTitleFromMessage(_ title: String, messageId: UUID) {
        if let idx = messages.firstIndex(where: { $0.id == messageId }) {
            messages[idx].recommendedTitles.removeAll { $0.caseInsensitiveCompare(title) == .orderedSame }
        }
    }

    private func openTitle(_ title: String) {
        isResolvingTitle = true
        Task {
            defer { isResolvingTitle = false }
            let found = await store.findAniListTitleForAI(title)
            if let found {
                selectedRecommendedItem = found
            } else {
                store.showToast("Couldn't find \"\(title)\" on AniList")
            }
        }
    }
}
