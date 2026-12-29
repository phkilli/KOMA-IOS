import SwiftUI
import UIKit

// MARK: - 1. Spoiler-Safe "Catch Me Up" Lore Companion Detent Sheet

struct SpoilerSafeLoreCompanionSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let isManga: Bool
    let currentUnitNumber: Int
    let accentColor: Color

    @State private var ai = KomaAIEngine.shared
    @State private var inputText = ""
    @State private var isStreaming = false
    @State private var streamingText = ""
    @State private var errorMessage: String? = nil

    private var chatKey: String {
        "\(isManga ? "manga" : "anime")-\(title.lowercased())"
    }

    private let quickChips = [
        "Recap up to here",
        "Who is this character?",
        "Explain current arc",
        "Power system / terms"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "shield.checkered")
                        .foregroundStyle(accentColor)
                    Text("Spoiler Shield locked to \(isManga ? "Ch." : "Ep.") \(currentUnitNumber)")
                        .font(.caption.weight(.bold))
                    Spacer()
                    if !ai.activeEngineBadge.isEmpty {
                        Text(ai.activeEngineBadge)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickChips, id: \.self) { chip in
                            Button(chip) {
                                sendPrompt(chip)
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(accentColor)
                            .disabled(isStreaming)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(ai.loreMessages(forKey: chatKey)) { msg in
                            loreBubble(isUser: msg.isUser, text: msg.text, badge: msg.engineBadge)
                        }
                        if isStreaming {
                            loreBubble(
                                isUser: false,
                                text: streamingText.isEmpty ? "Thinking spoiler-free..." : streamingText,
                                badge: ai.activeEngineBadge
                            )
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(10)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(16)
                }

                Divider()

                HStack(spacing: 10) {
                    TextField("Ask anything up to \(isManga ? "Ch." : "Ep.") \(currentUnitNumber)...", text: $inputText)
                        .textFieldStyle(.roundedBorder)
                        .disabled(isStreaming)

                    Button {
                        let q = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty else { return }
                        inputText = ""
                        sendPrompt(q)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(accentColor)
                    }
                    .disabled(isStreaming || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
                .background(.ultraThinMaterial)
            }
            .navigationTitle("AI Lore · \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { ai.clearLoreMessages(forKey: chatKey) }
                        .font(.caption)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func loreBubble(isUser: Bool, text: String, badge: String?) -> some View {
        HStack {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(isUser ? .white : .primary)
                    .textSelection(.enabled)
                if !isUser, let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(
                isUser ? AnyShapeStyle(accentColor) : AnyShapeStyle(.ultraThinMaterial),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            if !isUser { Spacer(minLength: 32) }
        }
    }

    private func sendPrompt(_ prompt: String) {
        errorMessage = nil
        ai.appendLoreMessage(
            KomaLoreChatMessage(id: UUID(), isUser: true, text: prompt, engineBadge: nil, timestamp: Date()),
            forKey: chatKey
        )
        isStreaming = true
        streamingText = ""
        let sys = ai.buildSpoilerSafeSystemPrompt(title: title, isManga: isManga, unitNumber: currentUnitNumber)

        Task {
            do {
                let result = try await ai.streamResponse(systemPrompt: sys, userPrompt: prompt) { delta in
                    streamingText += delta
                }
                ai.appendLoreMessage(
                    KomaLoreChatMessage(id: UUID(), isUser: false, text: result.fullText, engineBadge: result.engineBadge, timestamp: Date()),
                    forKey: chatKey
                )
                isStreaming = false
                streamingText = ""
            } catch {
                errorMessage = error.localizedDescription
                isStreaming = false
                streamingText = ""
            }
        }
    }
}

// MARK: - 2. Ask AI About This Frame (Vision Frame Analysis + Subtitle Context)

struct AskAIAboutFrameSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let episodeNumber: Int
    let frameImage: UIImage
    let subtitleText: String?
    let accentColor: Color

    @State private var question = "Translate any on-screen signs/text and explain any visual reference or Easter egg here (spoiler-free)."
    @State private var answerText = ""
    @State private var engineBadge = ""
    @State private var isAnalyzing = false
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Image(uiImage: frameImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let subtitleText, !subtitleText.isEmpty {
                        Text("Subtitle: \"\(subtitleText)\"")
                            .font(.caption.italic())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        TextField("Ask about this frame...", text: $question)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            analyzeFrame()
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.headline)
                                .padding(10)
                                .background(accentColor, in: Circle())
                                .foregroundStyle(.white)
                        }
                        .disabled(isAnalyzing)
                    }

                    if isAnalyzing && answerText.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Analyzing frame...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !answerText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            if !engineBadge.isEmpty {
                                Text(engineBadge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(accentColor)
                            }
                            Text(answerText)
                                .font(.subheadline)
                                .textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .komaLiquidGlass(.elevatedCard)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Ask AI About Frame")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { analyzeFrame() }
        }
        .presentationDetents([.medium, .large])
    }

    private func analyzeFrame() {
        isAnalyzing = true
        answerText = ""
        errorMessage = nil

        let sys = KomaAIEngine.shared.buildSpoilerSafeSystemPrompt(title: title, isManga: false, unitNumber: episodeNumber)
        let subHint = subtitleText.map { "\nActive subtitle line: \"\($0)\"" } ?? ""
        let userPrompt = "\(question)\(subHint)"
        let jpegData = frameImage.jpegData(compressionQuality: 0.72)

        Task {
            do {
                let res = try await KomaAIEngine.shared.streamResponse(
                    systemPrompt: sys,
                    userPrompt: userPrompt,
                    imageJPEGData: jpegData
                ) { delta in
                    answerText += delta
                }
                engineBadge = res.engineBadge
                isAnalyzing = false
            } catch {
                errorMessage = error.localizedDescription
                isAnalyzing = false
            }
        }
    }
}

// MARK: - 3. AI Taste Concierge Discovery Sheet

struct AITasteConciergeSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var prompt = ""
    @State private var responseText = ""
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var matchedItems: [MediaItem] = []

    private let examplePrompts = [
        "Dubbed OP MC fantasy like Slime I haven't watched",
        "Short 12-episode psychological thriller anime",
        "Action manhwa like Solo Leveling with great art",
        "Cozy slice-of-life for winding down tonight"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        TextField("Describe what you're in the mood for...", text: $prompt)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            runConcierge()
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.headline)
                                .padding(10)
                                .background(store.selectedTheme.accentColor, in: Circle())
                                .foregroundStyle(.white)
                        }
                        .disabled(isLoading || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(examplePrompts, id: \.self) { ex in
                                Button(ex) {
                                    prompt = ex
                                    runConcierge()
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(store.selectedTheme.accentColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)
                            }
                        }
                    }

                    if isLoading && responseText.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Curating personalized picks from your taste profile...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !responseText.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(responseText)
                                .font(.subheadline)
                                .textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .komaLiquidGlass(.elevatedCard)
                    }

                    if !matchedItems.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Quick Open / Add")
                                .font(.headline.weight(.bold))
                            ForEach(matchedItems) { item in
                                HStack(spacing: 12) {
                                    NavigationLink {
                                        MediaDetailView(item: item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            PosterImage(urlString: item.coverURL, cornerRadius: 8)
                                                .frame(width: 44, height: 62)
                                                .clipped()
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                                Text(item.genres.prefix(3).joined(separator: " · "))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()

                                    Button {
                                        store.toggleSaved(item)
                                    } label: {
                                        Image(systemName: store.isSaved(item) ? "bookmark.fill" : "plus.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(10)
                                .komaLiquidGlass(.elevatedCard)
                            }
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(16)
            }
            .navigationTitle("AI Taste Concierge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func runConcierge() {
        let q = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isLoading = true
        responseText = ""
        matchedItems = []
        errorMessage = nil

        let watchedTitles = store.library.prefix(40).map(\.title).joined(separator: ", ")
        let sys = """
        You are Koma's anime & manga taste concierge.
        The user already has these titles in their library (DO NOT recommend them unless explicitly asked): \(watchedTitles).
        Recommend 4–5 strong matches. Wrap every title name in double brackets like [[Title Name]] and add a brief "Why you'll like it:" line for each.
        """

        Task {
            do {
                let res = try await KomaAIEngine.shared.streamResponse(systemPrompt: sys, userPrompt: q) { delta in
                    responseText += delta
                }
                let extractedTitles = extractBracketTitles(from: res.fullText)
                var resolved: [MediaItem] = []
                for title in extractedTitles.prefix(4) {
                    if let hit = (try? await store.aniList.search(query: title, category: .anime, includeAdult: store.showNSFWContent))?.first {
                        resolved.append(hit)
                    }
                }
                matchedItems = resolved
                isLoading = false
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func extractBracketTitles(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "\\[\\[([^\\]]+)\\]\\]") else { return [] }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }
}

// MARK: - 4. Welcome Back 14-Day Memory Card

struct WelcomeBackRecapCard: View {
    let item: MediaItem
    let daysAway: Int
    let accentColor: Color
    let onDismiss: () -> Void

    @State private var recapText = ""
    @State private var isLoading = false
    @State private var errorText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Welcome Back · \(daysAway)d away", systemImage: "sparkles")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(accentColor)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if recapText.isEmpty && !isLoading {
                Text("Picked up through \(item.progressText). Want a spoiler-free 3-bullet \"Previously On...\" recap?")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    generateRecap()
                } label: {
                    Label("Generate Spoiler-Safe Recap", systemImage: "wand.and.stars")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            } else {
                if isLoading && recapText.isEmpty {
                    ProgressView().tint(accentColor)
                } else {
                    Text(recapText)
                        .font(.caption)
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .komaLiquidGlass(.elevatedCard, tint: accentColor)
    }

    private func generateRecap() {
        isLoading = true
        errorText = nil
        recapText = ""
        let isManga = item.category == .manga
        let sys = KomaAIEngine.shared.buildSpoilerSafeSystemPrompt(
            title: item.title,
            isManga: isManga,
            unitNumber: max(1, item.progress)
        )
        let prompt = "Give me a concise 3-bullet \"Previously On...\" memory refresher covering only events up to \(item.progressText)."

        Task {
            do {
                _ = try await KomaAIEngine.shared.streamResponse(systemPrompt: sys, userPrompt: prompt) { delta in
                    recapText += delta
                }
                isLoading = false
            } catch {
                errorText = error.localizedDescription
                isLoading = false
            }
        }
    }
}

// MARK: - 5. Subtitle Slang & Cultural Explainer Sheet

struct SubtitleSlangExplainerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let episodeNumber: Int
    let subtitleLine: String
    let accentColor: Color

    @State private var explanation = ""
    @State private var isLoading = false
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\"\(subtitleLine)\"")
                        .font(.headline.italic())
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .komaLiquidGlass(.elevatedCard, tint: accentColor)

                    if isLoading && explanation.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Explaining nuance, slang & cultural phrasing...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if !explanation.isEmpty {
                        Text(explanation)
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }

                    if let errorMessage {
                        Text(errorMessage).font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Subtitle Nuance Explainer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { runExplain() }
        }
        .presentationDetents([.medium])
    }

    private func runExplain() {
        isLoading = true
        let sys = KomaAIEngine.shared.buildSpoilerSafeSystemPrompt(title: title, isManga: false, unitNumber: episodeNumber)
        let prompt = "Explain any Japanese/Korean slang, honorifics, idioms, or cultural nuance behind this subtitle line in 3–4 short bullets: \"\(subtitleLine)\""
        Task {
            do {
                _ = try await KomaAIEngine.shared.streamResponse(systemPrompt: sys, userPrompt: prompt) { delta in
                    explanation += delta
                }
                isLoading = false
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}
