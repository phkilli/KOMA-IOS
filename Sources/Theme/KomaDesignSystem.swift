import SwiftUI
import UIKit
import CoreImage

// MARK: - Per-Title Dynamic Theme Palette (Cached, Contrast-Clamped for 120Hz)
struct TitleThemePalette: Equatable, Sendable {
    let r: Double
    let g: Double
    let b: Double

    var accent: Color {
        Color(red: r, green: g, blue: b)
    }

    var accentGradient: LinearGradient {
        LinearGradient(
            colors: [
                accent,
                Color(red: max(0.08, r * 0.76), green: max(0.08, g * 0.76), blue: min(1.0, b * 1.10))
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func ambientTint(for scheme: ColorScheme) -> Color {
        accent.opacity(scheme == .dark ? 0.28 : 0.14)
    }

    var posterGlow: Color {
        accent.opacity(0.42)
    }

    var pillFill: Color {
        accent.opacity(0.18)
    }

    static func fromHex(_ hex: String?, fallback: Color) -> TitleThemePalette {
        guard let raw = hex?.trimmingCharacters(in: CharacterSet.alphanumerics.inverted),
              raw.count == 6,
              let value = UInt64(raw, radix: 16) else {
            return fromUIColor(UIColor(fallback))
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return fromUIColor(UIColor(red: r, green: g, blue: b, alpha: 1.0))
    }

    static func fromUIColor(_ uiColor: UIColor) -> TitleThemePalette {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0

        if !uiColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            var white: CGFloat = 0.5
            uiColor.getWhite(&white, alpha: &a)
            return TitleThemePalette(r: 0.90, g: 0.45, b: 0.65)
        }

        // If near-grayscale cover, preserve subtle warm/cool hue or gentle saturation
        let clampedSat = s < 0.08 ? 0.45 : min(max(s, 0.48), 0.86)
        let clampedBri = min(max(b, 0.60), 0.90)
        let adjusted = UIColor(hue: h, saturation: clampedSat, brightness: clampedBri, alpha: 1.0)

        var outR: CGFloat = 0.9
        var outG: CGFloat = 0.45
        var outB: CGFloat = 0.65
        adjusted.getRed(&outR, green: &outG, blue: &outB, alpha: &a)
        return TitleThemePalette(r: Double(outR), g: Double(outG), b: Double(outB))
    }
}

actor TitleThemePaletteCache {
    static let shared = TitleThemePaletteCache()
    private var cache: [String: TitleThemePalette] = [:]
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    private let maxEntries = 200

    func clearMemoryCache() {
        cache.removeAll()
    }

    private func store(_ palette: TitleThemePalette, for id: String) {
        if cache.count >= maxEntries {
            cache.removeAll(keepingCapacity: false)
        }
        cache[id] = palette
    }

    func palette(for item: MediaItem, fallback: Color) async -> TitleThemePalette {
        if let cached = cache[item.id] {
            return cached
        }

        if let hex = item.accentHex?.trimmingCharacters(in: CharacterSet.alphanumerics.inverted),
           hex.count == 6,
           UInt64(hex, radix: 16) != nil {
            let p = TitleThemePalette.fromHex(hex, fallback: fallback)
            store(p, for: item.id)
            return p
        }

        if let url = item.coverURL, !url.isEmpty {
            let image: UIImage?
            if let mem = ImageCacheManager.shared.memoryImage(for: url) {
                image = mem
            } else {
                image = await ImageCacheManager.shared.loadImage(from: url)
            }
            if let image, let avg = averageColor(of: image) {
                let p = TitleThemePalette.fromUIColor(avg)
                store(p, for: item.id)
                return p
            }
        }

        return TitleThemePalette.fromUIColor(UIColor(fallback))
    }

    private func averageColor(of image: UIImage) -> UIColor? {
        guard let ciImage = CIImage(image: image) else { return nil }
        let extent = ciImage.extent
        guard !extent.isEmpty else { return nil }
        let extentVector = CIVector(
            x: extent.origin.x,
            y: extent.origin.y,
            z: extent.size.width,
            w: extent.size.height
        )
        guard let filter = CIFilter(
            name: "CIAreaAverage",
            parameters: [
                kCIInputImageKey: ciImage,
                kCIInputExtentKey: extentVector
            ]
        ),
        let output = filter.outputImage else {
            return nil
        }

        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return UIColor(
            red: CGFloat(bitmap[0]) / 255.0,
            green: CGFloat(bitmap[1]) / 255.0,
            blue: CGFloat(bitmap[2]) / 255.0,
            alpha: 1.0
        )
    }
}

// MARK: - Koma Editorial Design Tokens
enum KomaTokens {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 22
        static let xxl: CGFloat = 28
    }

    enum Radius {
        static let poster: CGFloat = 12
        static let landscape: CGFloat = 16
        static let hero: CGFloat = 22
        static let card: CGFloat = 16
    }
}

// MARK: - 120Hz-Safe Semantic Surfaces (Zero Blur / Material Inside Scroll Cells)
enum KomaSurface {
    static func canvas(for scheme: ColorScheme, theme: KomaTheme) -> Color {
        if scheme == .light || theme == .prismFrost {
            return Color(red: 0.96, green: 0.965, blue: 0.98)
        }
        switch theme {
        case .oledNoir:
            return .black
        case .sakuraVelvet:
            return Color(red: 0.06, green: 0.04, blue: 0.06)
        case .neonTokyo:
            return Color(red: 0.04, green: 0.05, blue: 0.09)
        case .emeraldZen:
            return Color(red: 0.04, green: 0.06, blue: 0.06)
        case .sunsetEmber:
            return Color(red: 0.06, green: 0.045, blue: 0.04)
        default:
            return Color(red: 0.045, green: 0.05, blue: 0.07)
        }
    }

    static func elevatedCard(for scheme: ColorScheme, theme: KomaTheme) -> Color {
        if scheme == .light || theme == .prismFrost {
            return .white
        }
        switch theme {
        case .oledNoir:
            return Color(red: 0.08, green: 0.085, blue: 0.10)
        default:
            return Color(red: 0.095, green: 0.105, blue: 0.135)
        }
    }

    static func secondaryElevated(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.13, green: 0.145, blue: 0.185)
            : Color(red: 0.92, green: 0.93, blue: 0.955)
    }

    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }
}

// MARK: - Lightweight Opaque Editorial Card Modifier (120Hz Scroll-Safe)
struct KomaEditorialCardModifier: ViewModifier {
    var cornerRadius: CGFloat = KomaTokens.Radius.card
    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(KomaSurface.elevatedCard(for: scheme, theme: store.selectedTheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(KomaSurface.hairline(for: scheme), lineWidth: 0.5)
            )
    }
}

extension View {
    func komaEditorialCard(cornerRadius: CGFloat = KomaTokens.Radius.card) -> some View {
        modifier(KomaEditorialCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Tactile Press Button Style
struct KomaPressStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Section Header
struct KomaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var trailingIcon: String? = nil
    var onTapTrailing: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)

            Spacer()

            if let subtitle, !subtitle.isEmpty {
                if let onTapTrailing {
                    Button(action: onTapTrailing) {
                        HStack(spacing: 3) {
                            Text(subtitle)
                                .font(.caption.weight(.semibold).monospacedDigit())
                            if let trailingIcon {
                                Image(systemName: trailingIcon)
                                    .font(.caption2.weight(.bold))
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(subtitle)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, KomaTokens.Spacing.lg)
    }
}

// MARK: - Status Indicator Dot (Settings Health)
enum KomaHealthState {
    case connected
    case warning
    case inactive

    var color: Color {
        switch self {
        case .connected: return .green
        case .warning: return .orange
        case .inactive: return .gray.opacity(0.55)
        }
    }
}

struct KomaStatusDot: View {
    let state: KomaHealthState
    var label: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.color)
                .frame(width: 8, height: 8)
            if let label {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Lightweight Shimmer / Skeleton Loader (Zero Blur, GPU Opacity Pulse)
struct KomaShimmerBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat = KomaTokens.Radius.poster

    @State private var pulsing = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(KomaSurface.secondaryElevated(for: scheme))
            .frame(width: width, height: height)
            .opacity(pulsing ? 0.45 : 0.88)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

struct KomaSkeletonPosterRail: View {
    var count: Int = 5

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(0..<count, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 6) {
                        KomaShimmerBlock(width: 124, height: 184, cornerRadius: KomaTokens.Radius.poster)
                        KomaShimmerBlock(width: 100, height: 12, cornerRadius: 4)
                        KomaShimmerBlock(width: 64, height: 10, cornerRadius: 4)
                    }
                }
            }
            .padding(.horizontal, KomaTokens.Spacing.lg)
        }
    }
}

struct KomaSkeletonEpisodeList: View {
    var count: Int = 4

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { _ in
                HStack(spacing: 12) {
                    KomaShimmerBlock(width: 116, height: 66, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 6) {
                        KomaShimmerBlock(width: 140, height: 13, cornerRadius: 4)
                        KomaShimmerBlock(width: 80, height: 10, cornerRadius: 4)
                    }
                    Spacer()
                }
                .padding(8)
                .komaEditorialCard(cornerRadius: 14)
            }
        }
    }
}

// MARK: - Responsive iPad / iPhone Layout Helper
enum KomaLayout {
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    static func adaptivePosterColumns(for availableWidth: CGFloat) -> [GridItem] {
        guard isPad else {
            return [
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14)
            ]
        }
        let count: Int
        if availableWidth >= 1200 {
            count = 6
        } else if availableWidth >= 960 {
            count = 5
        } else if availableWidth >= 700 {
            count = 4
        } else {
            count = 3
        }
        return Array(repeating: GridItem(.flexible(), spacing: 14), count: count)
    }
}

// MARK: - Editorial Hero Showcase Banner
struct KomaHeroBanner: View {
    let item: MediaItem
    let eyebrow: String
    let primaryLabel: String
    let primaryIcon: String
    var subtitleInfo: String? = nil
    let onPrimaryAction: () -> Void
    let onOpenDetail: () -> Void

    @EnvironmentObject var store: KomaStore

    var body: some View {
        let isPad = KomaLayout.isPad
        ZStack(alignment: .bottomLeading) {
            PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: KomaTokens.Radius.hero)
                .frame(height: isPad ? 360 : 310)
                .frame(maxWidth: .infinity)
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.08),
                    Color.black.opacity(0.35),
                    Color.black.opacity(0.92)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous))

            if isPad {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.75),
                        Color.black.opacity(0.28),
                        Color.clear
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(eyebrow.uppercased())
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(0.6)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(store.selectedTheme.accentColor, in: Capsule())
                        .foregroundStyle(.white)

                    Text(item.badgeText)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .foregroundStyle(.white.opacity(0.9))

                    if let avg = item.averageScore, avg > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.yellow)
                            Text("\(avg)%")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55), in: Capsule())
                    }
                }

                Text(item.title)
                    .font(.system(size: isPad ? 30 : 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: isPad ? 540 : .infinity, alignment: .leading)

                if let subtitleInfo, !subtitleInfo.isEmpty {
                    Text(subtitleInfo)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                } else if !item.genres.isEmpty {
                    Text(item.genres.prefix(3).joined(separator: " · "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onPrimaryAction()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: primaryIcon)
                                .font(.caption.weight(.bold))
                            Text(primaryLabel)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(store.selectedTheme.accentGradient, in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(KomaPressStyle())

                    Button {
                        onOpenDetail()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.caption.weight(.bold))
                            Text("Details")
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.16), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(KomaPressStyle())
                }
                .padding(.top, 2)
            }
            .padding(18)
        }
        .frame(height: isPad ? 360 : 310)
        .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .padding(.horizontal, KomaTokens.Spacing.lg)
    }
}

// MARK: - 2:3 Editorial Poster Card (120Hz Scroll-Safe)
struct KomaPosterCard: View {
    let item: MediaItem
    var captionOverride: String? = nil
    var accentCaption: Bool = false
    var width: CGFloat = 126

    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme

    private var height: CGFloat { (width * 3.0) / 2.0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                PosterImage(urlString: item.coverURL, cornerRadius: KomaTokens.Radius.poster)
                    .frame(width: width, height: height)
                    .clipped()

                HStack(spacing: 4) {
                    Text(item.badgeText)
                        .font(.system(size: 8.5, weight: .heavy))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .foregroundStyle(.white)

                    if item.category == .anime && store.hasEnglishDub(item) {
                        Text("DUB")
                            .font(.system(size: 8, weight: .heavy))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(store.selectedTheme.accentColor.opacity(0.90), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Spacer()

                    if let avg = item.averageScore, avg > 0 {
                        Text("\(avg)%")
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(7)
            }
            .overlay(
                RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous)
                    .strokeBorder(KomaSurface.hairline(for: scheme), lineWidth: 0.5)
            )

            Text(item.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .frame(width: width, alignment: .leading)
                .foregroundStyle(.primary)

            Text(captionOverride ?? item.progressText)
                .font(.caption2.weight(accentCaption ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(accentCaption ? store.selectedTheme.accentColor : .secondary)
                .lineLimit(2)
                .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous))
    }
}

// MARK: - 16:9 Continue Watching / Reading Landscape Card (120Hz Scroll-Safe)
struct KomaContinueCard: View {
    let title: String
    let badgeText: String
    let imageURL: String?
    let progressSubtitle: String
    let ctaText: String
    let ctaIcon: String
    let progressFraction: Double
    let onPrimaryTap: () -> Void
    let onOpenDetail: () -> Void
    var onQuickPlus: (() -> Void)? = nil

    @EnvironmentObject var store: KomaStore

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onPrimaryTap()
        } label: {
            ZStack(alignment: .bottomLeading) {
                PosterImage(urlString: imageURL, cornerRadius: KomaTokens.Radius.landscape)
                    .frame(width: 284, height: 160)
                    .clipped()

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.15),
                        Color.black.opacity(0.45),
                        Color.black.opacity(0.90)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(badgeText)
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .foregroundStyle(.white)

                        Spacer()

                        if let onQuickPlus {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                onQuickPlus()
                            } label: {
                                Text("+1")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            onOpenDetail()
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.caption.weight(.bold))
                                .frame(width: 26, height: 26)
                                .background(Color.black.opacity(0.65), in: Circle())
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    HStack(alignment: .bottom, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Text(progressSubtitle)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 4) {
                            Image(systemName: ctaIcon)
                                .font(.system(size: 10, weight: .bold))
                            Text(ctaText)
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(store.selectedTheme.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                    }

                    // Crisp Edge-to-Edge Progress Track
                    GeometryReader { geo in
                        let clamped = min(max(progressFraction, 0.03), 1.0)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.22))
                                .frame(height: 3.5)
                            Capsule()
                                .fill(store.selectedTheme.accentColor)
                                .frame(width: geo.size.width * clamped, height: 3.5)
                        }
                    }
                    .frame(height: 3.5)
                }
                .padding(12)
            }
            .frame(width: 284, height: 160)
            .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            )
        }
        .buttonStyle(KomaPressStyle())
    }
}

// MARK: - 120Hz-Safe Library Grid Cell (Replaces Material/Shadow Grid Card)
struct KomaLibraryCell: View {
    let item: MediaItem
    let onQuickPlus: () -> Void

    @EnvironmentObject var store: KomaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                PosterImage(urlString: item.coverURL, cornerRadius: KomaTokens.Radius.poster)
                    .frame(height: 224)
                    .frame(maxWidth: .infinity)

                if item.status == .current {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onQuickPlus()
                    } label: {
                        Text(item.quickActionLabel)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.76), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                HStack {
                    Text(item.progressText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if item.score > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                            Text(String(format: "%.1f", Double(item.score) / 10.0))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                        .foregroundStyle(.yellow)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
        .padding(7)
        .komaEditorialCard(cornerRadius: KomaTokens.Radius.landscape)
    }
}
