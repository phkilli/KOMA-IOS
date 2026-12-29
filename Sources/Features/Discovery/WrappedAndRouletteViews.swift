import Charts
import SwiftUI
import UIKit

// MARK: - Koma Wrapped (Swift Charts + 1-Tap ImageRenderer Export)

struct KomaWrappedView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var exportedImage: UIImage? = nil

    private var visibleItems: [MediaItem] {
        store.library.filter { !PrivacyVaultManager.shared.isHiddenByVault($0) }
    }

    private var totalWatchHours: Double {
        let trackedSec = Double(store.watchTime.totalAnimeSeconds)
        if trackedSec > 3600 { return trackedSec / 3600.0 }
        let episodes = visibleItems.filter { $0.category == .anime }.reduce(0) { $0 + $1.progress }
        return Double(episodes) * 0.4
    }

    private var totalChaptersRead: Int {
        visibleItems.filter { $0.category == .manga }.reduce(0) { $0 + $1.progress }
    }

    private var topGenres: [(genre: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in visibleItems {
            for g in item.genres {
                counts[g, default: 0] += 1
            }
        }
        return counts
            .map { (genre: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
            .prefix(6)
            .map { $0 }
    }

    private var statusBreakdown: [(label: String, count: Int, color: Color)] {
        [
            ("Active", visibleItems.filter { $0.status == .current }.count, .cyan),
            ("Completed", visibleItems.filter { $0.status == .completed }.count, .green),
            ("Planned", visibleItems.filter { $0.status == .planning }.count, .purple),
            ("Paused", visibleItems.filter { $0.status == .paused }.count, .orange)
        ]
        .filter { $0.count > 0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    wrappedHeroCard

                    if !topGenres.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Top Genres")
                                .font(.headline.weight(.bold))

                            Chart(topGenres, id: \.genre) { entry in
                                BarMark(
                                    x: .value("Count", entry.count),
                                    y: .value("Genre", entry.genre)
                                )
                                .foregroundStyle(store.selectedTheme.accentGradient)
                                .cornerRadius(6)
                            }
                            .frame(height: 220)
                        }
                        .padding(16)
                        .komaLiquidGlass(.elevatedCard)
                    }

                    if !statusBreakdown.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Library Distribution")
                                .font(.headline.weight(.bold))

                            Chart(statusBreakdown, id: \.label) { seg in
                                SectorMark(
                                    angle: .value("Titles", seg.count),
                                    innerRadius: .ratio(0.55),
                                    angularInset: 2
                                )
                                .foregroundStyle(seg.color)
                            }
                            .frame(height: 190)

                            HStack(spacing: 12) {
                                ForEach(statusBreakdown, id: \.label) { seg in
                                    HStack(spacing: 4) {
                                        Circle().fill(seg.color).frame(width: 8, height: 8)
                                        Text("\(seg.label): \(seg.count)")
                                            .font(.caption2.monospacedDigit())
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .komaLiquidGlass(.elevatedCard)
                    }

                    Button {
                        exportWrappedCard()
                    } label: {
                        Label("Export Wrapped Card to Photos", systemImage: "square.and.arrow.up.circle.fill")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .navigationTitle("Koma Wrapped")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var wrappedHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("KOMA WRAPPED")
                    .font(.caption.weight(.black))
                    .tracking(2)
                    .foregroundStyle(store.selectedTheme.accentColor)
                Spacer()
                Text(KomaAppVersionInfo.marketingVersion)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                statPill(value: String(format: "%.1fh", totalWatchHours), label: "Watch Time", tint: .cyan)
                statPill(value: "\(totalChaptersRead)", label: "Chapters", tint: .purple)
                statPill(value: "\(StreakManager.shared.currentStreak)d", label: "Binge Streak", tint: .orange)
            }

            if let topGenre = topGenres.first {
                Text("Signature Taste: **\(topGenre.genre)** (\(topGenre.count) titles)")
                    .font(.subheadline)
            }
        }
        .padding(18)
        .komaLiquidGlass(.elevatedCard, tint: store.selectedTheme.accentColor)
    }

    private func statPill(value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.title3.weight(.black).monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func exportWrappedCard() {
        let cardView = wrappedHeroCard
            .frame(width: 420)
            .padding(24)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0
        if let uiImg = renderer.uiImage {
            exportedImage = uiImg
            UIImageWriteToSavedPhotosAlbum(uiImg, nil, nil, nil)
            store.showToast("Saved Koma Wrapped Card to Photos")
        }
    }
}

// MARK: - Haptic Mood Roulette ("Pick For Me")

enum RouletteTimeBudget: String, CaseIterable, Identifiable {
    case short25 = "25 min"
    case oneHour = "1 Hour"
    case binge = "Binge"

    var id: String { rawValue }
}

struct HapticMoodRouletteSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let onOpenMedia: (MediaItem) -> Void

    @State private var selectedCategory: MediaCategory = .all
    @State private var dubOnly = false
    @State private var selectedGenre = "Any"
    @State private var timeBudget: RouletteTimeBudget = .short25
    @State private var isSpinning = false
    @State private var highlightedItem: MediaItem? = nil

    private var availableGenres: [String] {
        let all = Set(store.library.flatMap(\.genres))
        return ["Any"] + all.sorted()
    }

    private var candidatePool: [MediaItem] {
        store.library.filter { item in
            guard !PrivacyVaultManager.shared.isHiddenByVault(item) else { return false }
            guard item.status == .planning || item.status == .current || item.status == .paused else { return false }
            if selectedCategory != .all && item.category != selectedCategory { return false }
            if dubOnly && item.category == .anime && !store.hasEnglishDub(item) { return false }
            if selectedGenre != "Any" && !item.genres.contains(selectedGenre) { return false }
            if timeBudget == .short25, let total = item.totalCount, item.category == .anime && total > 26 {
                return false
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(spacing: 10) {
                    Picker("Format", selection: $selectedCategory) {
                        Text("Any").tag(MediaCategory.all)
                        Text("Anime").tag(MediaCategory.anime)
                        Text("Manga").tag(MediaCategory.manga)
                    }
                    .pickerStyle(.segmented)

                    Picker("Time Available", selection: $timeBudget) {
                        ForEach(RouletteTimeBudget.allCases) { b in
                            Text(b.rawValue).tag(b)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Picker("Mood / Genre", selection: $selectedGenre) {
                            ForEach(availableGenres, id: \.self) { g in
                                Text(g).tag(g)
                            }
                        }
                        Spacer()
                        Toggle("Dub Only", isOn: $dubOnly)
                            .labelsHidden()
                        Text("Dub")
                            .font(.caption.weight(.semibold))
                    }
                }
                .padding(14)
                .komaLiquidGlass(.elevatedCard)

                if let winner = highlightedItem {
                    VStack(spacing: 12) {
                        PosterImage(urlString: winner.coverURL, cornerRadius: 14)
                            .frame(width: 132, height: 190)
                            .clipped()
                            .shadow(color: store.selectedTheme.accentColor.opacity(0.4), radius: 14)

                        Text(winner.title)
                            .font(.headline.weight(.bold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text("\(winner.category.rawValue) · \(winner.genres.prefix(3).joined(separator: " · "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if !isSpinning {
                            Button {
                                dismiss()
                                onOpenMedia(winner)
                            } label: {
                                Label("Launch Now", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 11)
                                    .background(store.selectedTheme.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity)
                    .komaLiquidGlass(.elevatedCard, tint: store.selectedTheme.accentColor)
                } else {
                    KomaStateCard(
                        icon: "dice.fill",
                        title: "\(candidatePool.count) Eligible Titles",
                        subtitle: "Tap Spin to roll your next watch or read with haptic ticks.",
                        accentColor: store.selectedTheme.accentColor
                    )
                }

                Spacer()

                Button {
                    spinRoulette()
                } label: {
                    Label(isSpinning ? "Spinning..." : "Spin Mood Roulette", systemImage: "dice.fill")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isSpinning || candidatePool.isEmpty)
            }
            .padding(16)
            .navigationTitle("Pick For Me")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func spinRoulette() {
        let pool = candidatePool
        guard !pool.isEmpty else { return }
        isSpinning = true
        let tickGen = UIImpactFeedbackGenerator(style: .light)
        let winGen = UINotificationFeedbackGenerator()

        Task {
            let steps = 14
            for step in 0..<steps {
                highlightedItem = pool.randomElement()
                tickGen.impactOccurred()
                let delayMs = UInt64(50 + step * 16)
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            highlightedItem = pool.randomElement()
            winGen.notificationOccurred(.success)
            isSpinning = false
        }
    }
}
