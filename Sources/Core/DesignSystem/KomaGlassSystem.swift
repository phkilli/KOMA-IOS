import SwiftUI

// MARK: - App Version & Build Metadata

enum KomaAppVersionInfo {
    static var marketingVersion: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "1.0" || trimmed == "1.0.0" || trimmed.contains("$(") {
            return "2.0.0"
        }
        return trimmed
    }

    static var shortVersion: String {
        let parts = marketingVersion.split(separator: ".")
        if parts.count >= 2 {
            if parts.count == 3 && parts[2] == "0" {
                return "\(parts[0]).\(parts[1])"
            }
            return marketingVersion
        }
        return marketingVersion
    }

    static var cleanVersionLabel: String {
        "Version \(shortVersion)"
    }

    static var shortTag: String {
        "v\(shortVersion)"
    }

    static var buildNumber: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed.contains("$(")) ? "1" : trimmed
    }

    static var gitSHA: String {
        let raw = (Bundle.main.infoDictionary?["KomaGitSHA"] as? String) ?? "release"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed.contains("$(") || trimmed == "dev") ? "release" : trimmed
    }

    static var fullBadge: String {
        "v\(marketingVersion) (Build \(buildNumber) · \(gitSHA))"
    }
}

// MARK: - Native Liquid Glass Elevation Tiers (iOS 26+ .glassEffect + iOS 17–18 Specular Fallback)

enum KomaGlassElevation {
    case baseSurface
    case elevatedCard
    case floatingPill
    case modalGlass

    var cornerRadius: CGFloat {
        switch self {
        case .baseSurface: return 14
        case .elevatedCard: return 20
        case .floatingPill: return 999
        case .modalGlass: return 26
        }
    }

    var strokeOpacity: Double {
        switch self {
        case .baseSurface: return 0.10
        case .elevatedCard: return 0.18
        case .floatingPill: return 0.24
        case .modalGlass: return 0.22
        }
    }
}

struct KomaLiquidGlassModifier: ViewModifier {
    let elevation: KomaGlassElevation
    let tint: Color?
    let cornerRadiusOverride: CGFloat?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let radius = cornerRadiusOverride ?? elevation.cornerRadius
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    tint.map { .regular.tint($0.opacity(0.22)) } ?? .regular,
                    in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                )
        } else {
            fallbackGlass(content: content, radius: radius)
        }
        #else
        fallbackGlass(content: content, radius: radius)
        #endif
    }

    @ViewBuilder
    private func fallbackGlass(content: Content, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.08))
                    }
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? elevation.strokeOpacity * 1.4 : 0.65),
                            Color.white.opacity(elevation.strokeOpacity * 0.35)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(
                color: Color.black.opacity(elevation == .baseSurface ? 0.08 : 0.22),
                radius: elevation == .baseSurface ? 6 : 16,
                y: elevation == .baseSurface ? 2 : 8
            )
    }
}

struct KomaGlassMorphContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    func komaLiquidGlass(
        _ elevation: KomaGlassElevation = .elevatedCard,
        tint: Color? = nil,
        cornerRadius: CGFloat? = nil
    ) -> some View {
        modifier(KomaLiquidGlassModifier(elevation: elevation, tint: tint, cornerRadiusOverride: cornerRadius))
    }
}

// MARK: - Unified Empty / Offline / Error States with 1-Tap Retry

struct KomaStateCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let accentColor: Color
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 58, height: 58)
                .background(accentColor.opacity(0.16), in: Circle())

            VStack(spacing: 4) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .komaLiquidGlass(.elevatedCard, tint: accentColor)
    }
}

// MARK: - What's New v2.0 Sheet

struct WhatsNewV2Sheet: View {
    @Environment(\.dismiss) private var dismiss
    let accentColor: Color

    private let highlights: [(icon: String, title: String, detail: String)] = [
        ("square.3.layers.3d", "Refined Navigation & Layout", "Independent tab stacks, adaptive iPad sidebar, collapsible Mini Player and Reading Bar, and Quick Jump search."),
        ("arrow.down.circle.fill", "Background Downloads & Commute Pack", "Reliable background transfers for episodes and chapters, persistent offline storage, and quick Commute Pack downloads."),
        ("sparkles", "Koma AI Assistant", "Connect Google Gemini, local servers, cloud endpoints, or Apple Intelligence with automatic fallback, spoiler protection, and frame analysis."),
        ("wand.and.stars", "Enhanced Player & Manga Reader", "Metal Anime4K upscaling, Ambient Glow, AniSkip, 4D haptics, 10-band EQ, OLED manga shaders, Guided View, gaze scrolling, and Panel Scrapbook."),
        ("antenna.radiowaves.left.and.right", "Watch Party, Radar & Privacy", "Nearby LAN Watch Party with manual IP fallback, instant Device Handoff, Dub & Sequel Radar, Face ID Vault, and Koma Wrapped.")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("KOMA \(KomaAppVersionInfo.shortTag.uppercased())")
                            .font(.caption.weight(.heavy))
                            .tracking(2)
                            .foregroundStyle(accentColor)
                        Text("What's New")
                            .font(.largeTitle.weight(.black))
                        Text(KomaAppVersionInfo.cleanVersionLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 14) {
                        ForEach(highlights, id: \.title) { item in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: item.icon)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(accentColor)
                                    .frame(width: 40, height: 40)
                                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.bold))
                                    Text(item.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .komaLiquidGlass(.elevatedCard)
                        }
                    }

                    Button {
                        UserDefaults.standard.set(KomaAppVersionInfo.marketingVersion, forKey: "koma_last_seen_whats_new")
                        dismiss()
                    } label: {
                        Text("Continue to Koma")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") {
                        UserDefaults.standard.set(KomaAppVersionInfo.marketingVersion, forKey: "koma_last_seen_whats_new")
                        dismiss()
                    }
                }
            }
        }
    }
}
