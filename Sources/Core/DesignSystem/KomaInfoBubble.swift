import SwiftUI

// MARK: - Reusable Plain-English (i) Info Bubble

struct KomaInfoContent: Hashable, Sendable {
    let title: String
    let whatItDoes: String
    let steps: [String]

    init(title: String, whatItDoes: String, steps: [String] = []) {
        self.title = title
        self.whatItDoes = whatItDoes
        self.steps = steps
    }
}

struct KomaInfoBubble: View {
    let content: KomaInfoContent
    var tint: Color = .secondary

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isPresented = false

    init(_ content: KomaInfoContent, tint: Color = .secondary) {
        self.content = content
        self.tint = tint
    }

    init(title: String, whatItDoes: String, steps: [String] = [], tint: Color = .secondary) {
        self.content = KomaInfoContent(title: title, whatItDoes: whatItDoes, steps: steps)
        self.tint = tint
    }

    private var prefersCompactSheet: Bool {
        horizontalSizeClass == .compact && (content.steps.count >= 4 || content.whatItDoes.count > 160)
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More info about \(content.title)")
        .modifier(
            KomaInfoPresentationModifier(
                isPresented: $isPresented,
                useSheet: prefersCompactSheet,
                content: content
            )
        )
    }
}

private struct KomaInfoPresentationModifier: ViewModifier {
    @Binding var isPresented: Bool
    let useSheet: Bool
    let content: KomaInfoContent

    func body(content base: Content) -> some View {
        if useSheet {
            base.sheet(isPresented: $isPresented) {
                KomaInfoCardBody(content: content) {
                    isPresented = false
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        } else {
            base.popover(isPresented: $isPresented, arrowEdge: .top) {
                KomaInfoCardBody(content: content) {
                    isPresented = false
                }
                .frame(minWidth: 270, idealWidth: 320, maxWidth: 340)
                .presentationCompactAdaptation(.popover)
            }
        }
    }
}

private struct KomaInfoCardBody: View {
    let content: KomaInfoContent
    let onDismiss: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(content.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("What it does")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text(content.whatItDoes)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !content.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("How to use it")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)

                        ForEach(Array(content.steps.enumerated()), id: \.offset) { idx, step in
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(idx + 1).")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 20, alignment: .trailing)
                                Text(step)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Button(action: onDismiss) {
                    Text("Got it")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .padding(18)
        }
        .textCase(nil)
    }
}

struct KomaInfoSectionHeader: View {
    let title: String
    let info: KomaInfoContent

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            KomaInfoBubble(info)
        }
    }
}

// MARK: - Centralized Plain-English Help Topics

enum KomaHelpTopics {
    static let whereToLoadShows = KomaInfoContent(
        title: "Where to Load Shows From",
        whatItDoes: "Controls whether Koma loads episodes and chapters from add-ons installed on this device, your home or remote servers, or both.",
        steps: [
            "Pick Hybrid to get the fastest match from both your add-ons and servers.",
            "Pick Direct Only when you want to stay on this device without remote servers.",
            "Keep Auto-Use PC on Home Wi-Fi turned on so Koma falls back to your Windows PC whenever other sources are offline."
        ]
    )

    static let connectPC = KomaInfoContent(
        title: "Connect to Koma on Your PC",
        whatItDoes: "Lets your iPhone or iPad stream local folders and use every extension running inside Koma on your Windows PC over home Wi-Fi.",
        steps: [
            "Open Koma on your Windows PC while both devices are on the same Wi-Fi.",
            "Wait a few seconds for the Found on Wi-Fi card to appear, then tap Connect.",
            "If your PC doesn't show up automatically, type the PC address shown in Koma on Windows.",
            "Enter the optional PIN if you set one on your PC."
        ]
    )

    static let directSourceSearch = KomaInfoContent(
        title: "Direct Source Search",
        whatItDoes: "Searches one or more sources directly and shows their exact unfiltered results—even for titles not listed on AniList.",
        steps: [
            "Tap the Sources pill to pick one or several anime or manga sources.",
            "Type a title and press Search to query each chosen source side by side.",
            "Tap any result to watch episodes or read chapters directly, or optionally link it to AniList later."
        ]
    )

    static let antiBlockHelper = KomaInfoContent(
        title: "Anti-Block Helper",
        whatItDoes: "An optional helper service that gets past security checks on stubborn websites so searches and chapters can load.",
        steps: [
            "Leave this blank unless a source says it is blocked by a site check.",
            "If you run the helper on your computer or home server, paste its web address here.",
            "Run the Server Health Check below to make sure Koma can reach it."
        ]
    )

    static let serverHealthCheck = KomaInfoContent(
        title: "Server Health Check",
        whatItDoes: "Pings each server, your Windows PC, and your add-on lists so you can quickly see what is reachable and how fast it responds.",
        steps: [
            "Green means everything is online and fast.",
            "Orange means it answered slowly or needs attention.",
            "Red means Koma could not reach it—check Wi-Fi, your VPN, or the saved address."
        ]
    )

    static let cloudSyncAndTrackers = KomaInfoContent(
        title: "Cloud Sync & Trackers",
        whatItDoes: "Keeps your watch progress, saved lists, ratings, and settings backed up and matching across all your devices.",
        steps: [
            "Sign in to AniList for anime and manga progress, or Trakt for TV shows and movies.",
            "Set up Cloud Vault with a personal passphrase to keep settings and history synced across devices.",
            "Export a backup file anytime to keep an extra offline copy."
        ]
    )

    static let offlineDownloadsAndCommute = KomaInfoContent(
        title: "Downloads & Commute Packs",
        whatItDoes: "Saves upcoming episodes and unread chapters onto this device so you can watch and read with zero internet.",
        steps: [
            "Tap Build Commute Pack to grab your next unwatched episodes and unread chapters in one tap.",
            "Turn on Wi-Fi Only if you want to avoid using mobile data.",
            "Use Storage Breakdown to clear cached files or old downloads whenever you need space."
        ]
    )

    static let watchPartyAndHandoff = KomaInfoContent(
        title: "Watch Party & Nearby Devices",
        whatItDoes: "Lets nearby phones, tablets, and your PC on the same Wi-Fi watch in sync, share your place, or copy settings.",
        steps: [
            "Keep Koma open on both devices while connected to the same Wi-Fi.",
            "Allow Local Network access if iOS asks.",
            "Tap a nearby device below to copy your setup or send what you are watching."
        ]
    )

    static let playerAdvanced = KomaInfoContent(
        title: "Anime Player Options",
        whatItDoes: "Tune picture sharpness, cinema glow, automatic intro/outro skipping, audio balance, and touch haptics while watching.",
        steps: [
            "Try the picture enhancer if older anime looks soft.",
            "Turn on Auto-Skip if you want Koma to jump past intros and credits after a short countdown.",
            "Pick your preferred audio style and haptic strength for action scenes."
        ]
    )

    static let readerAdvanced = KomaInfoContent(
        title: "Manga Reader Options",
        whatItDoes: "Customize how manga and manhwa pages look and scroll, including dark-screen friendly filters and hands-free controls.",
        steps: [
            "Turn on Seamless Next Chapter to keep scrolling straight into the next webtoon chapter.",
            "Try Page Appearance filters for softer night reading or trimming white borders.",
            "Enable AirPods or hands-free head scrolling when you want to read without tapping."
        ]
    )

    static let privacyAndVault = KomaInfoContent(
        title: "Privacy & Private Vault",
        whatItDoes: "Protects sensitive titles and pauses tracking history whenever you want private reading or watching.",
        steps: [
            "Turn on Face ID lock to require unlocking before Koma opens.",
            "Move specific titles into your Private Vault to keep them hidden behind Face ID.",
            "Toggle Incognito Mode to watch or read without updating trackers or local history."
        ]
    )
}
