import SwiftUI
import UIKit

struct KomaAIAssistantView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let focusedItem: MediaItem?

    @State private var messages: [KomaAIChatMessage] = []
    @State private var inputText = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var spoilerShield = true
    @State private var selectedRecommendedItem: MediaItem?
    @State private var isResolvingTitle = false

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
            "Recommend an anime from my favorites",
            "Short gripping anime tonight",
            "Manhwa similar to what I'm reading",
            "Roast my AniList taste"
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
                    headerBanner

                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 14) {
                                if !store.aiConfig.isConfigured {
                                    notConfiguredCard
                                }

                                if messages.isEmpty {
                                    starterSection
                                } else {
                                    ForEach(messages) { msg in
                                        messageBubble(msg)
                                            .id(msg.id)
                                    }
                                }

                                if isSending {
                                    HStack(spacing: 10) {
                                        ProgressView()
                                            .tint(store.selectedTheme.accentColor)
                                        Text("Thinking...")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(14)
                                    .liquidGlass(cornerRadius: 18)
                                    .id("typing-indicator")
                                }

                                if let errorMessage {
                                    Text(errorMessage)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(12)
                                        .liquidGlass(cornerRadius: 14)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 20)
                        }
                        .onChange(of: messages.count) { _, _ in
                            if let lastId = messages.last?.id {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                        }
                    }

                    composerBar
                }

                if isResolvingTitle {
                    Color.black.opacity(0.28).ignoresSafeArea()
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
                            messages.removeAll()
                            errorMessage = nil
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .navigationDestination(item: $selectedRecommendedItem) { item in
                MediaDetailView(item: item)
            }
            .onAppear {
                spoilerShield = store.aiSpoilerShieldDefault
            }
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let focused = focusedItem {
                    Text(focused.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Text("\(focused.progressText) · \(store.aiConfig.activeModelDisplay)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("AniList-Grounded Assistant")
                        .font(.caption.weight(.bold))
                    Text("\(store.library.filter { $0.source == .anilist }.count) titles in context · \(store.aiConfig.activeModelDisplay)")
                        .font(.caption2)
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
            Label("API Key Needed", systemImage: "key.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
            Text("Add your Google Gemini API key (or OpenAI-compatible endpoint) in Settings → Koma AI Assistant to start chatting.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlass(cornerRadius: 18)
    }

    private var starterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(focusedItem == nil ? "Ask about your taste or get picks" : "Ask safely about this title")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 8)

            ForEach(starterPrompts, id: \.self) { prompt in
                Button {
                    send(text: prompt)
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                            .font(.caption)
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
                    .liquidGlass(cornerRadius: 16)
                }
                .buttonStyle(.plain)
                .disabled(isSending || !store.aiConfig.isConfigured)
            }
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: KomaAIChatMessage) -> some View {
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
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(.init(msg.displayText))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !msg.recommendedTitles.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(msg.recommendedTitles, id: \.self) { title in
                                Button {
                                    openTitle(title)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "sparkle.magnifyingglass")
                                            .font(.caption2)
                                        Text(title)
                                            .font(.caption.weight(.bold))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(store.selectedTheme.accentColor.opacity(0.18), in: Capsule())
                                    .overlay(Capsule().strokeBorder(store.selectedTheme.accentColor.opacity(0.45), lineWidth: 0.8))
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .liquidGlass(cornerRadius: 20)
        }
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
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
            )
            .onSubmit {
                sendCurrentInput()
            }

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
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var canSend: Bool {
        !isSending
            && store.aiConfig.isConfigured
            && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendCurrentInput() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inputText = ""
        send(text: trimmed)
    }

    private func send(text: String) {
        guard !isSending else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        errorMessage = nil

        let userMsg = KomaAIChatMessage(role: .user, displayText: text)
        messages.append(userMsg)
        isSending = true

        let historySnapshot = messages
        let systemPrompt = KomaAIContextBuilder.buildSystemPrompt(
            library: store.library,
            focusedItem: focusedItem,
            spoilerShield: spoilerShield
        )

        Task {
            do {
                let reply = try await store.aiService.sendMessage(
                    config: store.aiConfig,
                    systemInstruction: systemPrompt,
                    history: historySnapshot
                )
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                messages.append(reply)
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }

    private func openTitle(_ title: String) {
        isResolvingTitle = true
        Task {
            let found = await store.findAniListTitleForAI(title)
            isResolvingTitle = false
            if let found {
                selectedRecommendedItem = found
            } else {
                store.showToast("Couldn't find \"\(title)\" on AniList")
            }
        }
    }
}
