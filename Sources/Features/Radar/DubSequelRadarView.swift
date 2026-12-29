import SwiftUI
import UserNotifications

struct DubSequelRadarView: View {
    @EnvironmentObject var store: KomaStore
    @State private var selectedSection = 0
    @State private var scheduledAlertIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "koma_radar_alerts") ?? [])

    private var visibleLibrary: [MediaItem] {
        store.library.filter { !PrivacyVaultManager.shared.isHiddenByVault($0) }
    }

    private var airingCountdowns: [MediaItem] {
        visibleLibrary
            .filter { $0.category == .anime && $0.nextAiringAt != nil }
            .sorted { ($0.nextAiringAt ?? .distantFuture) < ($1.nextAiringAt ?? .distantFuture) }
    }

    private var sequelAlerts: [(source: MediaItem, sequel: RelatedMedia)] {
        var hits: [(MediaItem, RelatedMedia)] = []
        let trackedIds = Set(visibleLibrary.compactMap(\.anilistId))
        for item in visibleLibrary where item.status == .current || item.status == .completed || item.status == .planning {
            for rel in item.relations {
                let type = rel.relationType.uppercased()
                if type == "SEQUEL" || type == "SPIN_OFF" {
                    if !trackedIds.contains(rel.id) {
                        hits.append((item, rel))
                    }
                }
            }
        }
        return hits
    }

    private var dubRadarItems: [MediaItem] {
        visibleLibrary
            .filter { $0.category == .anime && store.hasEnglishDub($0) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("Radar", selection: $selectedSection) {
                    Text("Airing (\(airingCountdowns.count))").tag(0)
                    Text("Sequels (\(sequelAlerts.count))").tag(1)
                    Text("Dubs (\(dubRadarItems.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if selectedSection == 0 {
                    airingList
                } else if selectedSection == 1 {
                    sequelList
                } else {
                    dubList
                }
            }
            .padding(.top, 10)
            .padding(.bottom, KomaLayout.isPad ? 56 : 150)
        }
        .navigationTitle("Radar")
    }

    @ViewBuilder
    private var airingList: some View {
        if airingCountdowns.isEmpty {
            KomaStateCard(
                icon: "antenna.radiowaves.left.and.right",
                title: "No Active Airing Countdowns",
                subtitle: "Currently airing anime in your library will appear here with local episode reminders.",
                accentColor: store.selectedTheme.accentColor
            )
            .padding(.horizontal, 16)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(airingCountdowns) { item in
                    let alertKey = "air-\(item.id)-\(item.nextAiringEpisode ?? 0)"
                    let isScheduled = scheduledAlertIds.contains(alertKey)
                    HStack(spacing: 12) {
                        NavigationLink {
                            MediaDetailView(item: item)
                        } label: {
                            HStack(spacing: 12) {
                                PosterImage(urlString: item.coverURL, cornerRadius: 10)
                                    .frame(width: 52, height: 74)
                                    .clipped()

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    if let ep = item.nextAiringEpisode, let date = item.nextAiringAt {
                                        Text("Episode \(ep) · \(date, style: .relative)")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                    }
                                    if store.hasEnglishDub(item) {
                                        Text("ENGLISH DUB TRACKED")
                                            .font(.system(size: 9, weight: .heavy))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.green.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 4)

                        Button {
                            if let date = item.nextAiringAt {
                                scheduleLocalReminder(
                                    key: alertKey,
                                    title: "\(item.title) Episode \(item.nextAiringEpisode ?? 1)",
                                    body: "New episode is now airing!",
                                    fireDate: date
                                )
                            }
                        } label: {
                            Image(systemName: isScheduled ? "bell.fill" : "bell")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .background(
                                    isScheduled ? store.selectedTheme.accentColor.opacity(0.25) : Color.secondary.opacity(0.14),
                                    in: Circle()
                                )
                                .foregroundStyle(isScheduled ? store.selectedTheme.accentColor : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .komaLiquidGlass(.elevatedCard)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var sequelList: some View {
        if sequelAlerts.isEmpty {
            KomaStateCard(
                icon: "sparkles",
                title: "All Sequels Tracked",
                subtitle: "Unwatched sequels or spin offs linked to your Watching, Completed, and Plan to Watch shows appear here.",
                accentColor: store.selectedTheme.accentColor
            )
            .padding(.horizontal, 16)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(sequelAlerts, id: \.sequel.id) { entry in
                    HStack(spacing: 12) {
                        PosterImage(urlString: entry.sequel.coverURL ?? entry.source.coverURL, cornerRadius: 10)
                            .frame(width: 52, height: 74)
                            .clipped()

                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.sequel.relationType.replacingOccurrences(of: "_", with: " "))
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(store.selectedTheme.accentColor.opacity(0.22), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)

                            Text(entry.sequel.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(2)

                            Text("Follows \(entry.source.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .komaLiquidGlass(.elevatedCard)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var dubList: some View {
        if dubRadarItems.isEmpty {
            KomaStateCard(
                icon: "captions.bubble.fill",
                title: "No Dubbed Titles Detected",
                subtitle: "Anime with English dubs in your library will appear here automatically.",
                accentColor: store.selectedTheme.accentColor
            )
            .padding(.horizontal, 16)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(dubRadarItems) { item in
                    NavigationLink {
                        MediaDetailView(item: item)
                    } label: {
                        HStack(spacing: 12) {
                            PosterImage(urlString: item.coverURL, cornerRadius: 10)
                                .frame(width: 50, height: 70)
                                .clipped()

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Text("DUB AVAILABLE · \(item.progressText)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .komaLiquidGlass(.elevatedCard)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func scheduleLocalReminder(key: String, title: String, body: String, fireDate: Date) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let targetDate = fireDate > Date() ? fireDate : Date().addingTimeInterval(60)
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: targetDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: "koma.radar.\(key)", content: content, trigger: trigger)
            center.add(request)
            Task { @MainActor in
                scheduledAlertIds.insert(key)
                UserDefaults.standard.set(Array(scheduledAlertIds), forKey: "koma_radar_alerts")
                store.showToast("Scheduled local reminder for \(title)")
            }
        }
    }
}
