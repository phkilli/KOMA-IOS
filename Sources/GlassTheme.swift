import SwiftUI

// MARK: - Color Hex Helper
extension Color {
    init(hex: String?) {
        guard let hex = hex?.trimmingCharacters(in: CharacterSet.alphanumerics.inverted),
              hex.count == 6,
              let value = UInt64(hex, radix: 16) else {
            self = Color.pink
            return
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }
}

// MARK: - Apple Music Dynamic Ambient Backdrop
struct AmbientGlassBackground: View {
    let imageURL: String?
    let accentHex: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        (scheme == .dark ? Color(red: 0.05, green: 0.05, blue: 0.07) : Color(red: 0.94, green: 0.95, blue: 0.98))
            .overlay {
                if let urlStr = imageURL, let url = URL(string: urlStr) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 75)
                                .saturation(1.6)
                                .opacity(scheme == .dark ? 0.38 : 0.25)
                        }
                    }
                }
            }
            .overlay {
                RadialGradient(
                    colors: [
                        Color(hex: accentHex).opacity(scheme == .dark ? 0.32 : 0.20),
                        .clear
                    ],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 420
                )
            }
            .overlay {
                RadialGradient(
                    colors: [
                        Color.indigo.opacity(scheme == .dark ? 0.22 : 0.12),
                        .clear
                    ],
                    center: .bottomLeading,
                    startRadius: 30,
                    endRadius: 380
                )
            }
            .clipped()
            .ignoresSafeArea()
    }
}

// MARK: - Liquid Glass Surface Modifier
struct LiquidGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 22
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(scheme == .dark ? 0.14 : 0.55),
                                        Color.white.opacity(scheme == .dark ? 0.02 : 0.15)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(scheme == .dark ? 0.32 : 0.85),
                                        Color.white.opacity(scheme == .dark ? 0.06 : 0.25)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    )
            )
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 16, x: 0, y: 8)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = 22) -> some View {
        modifier(LiquidGlassCard(cornerRadius: cornerRadius))
    }
}

// MARK: - Media Filter Pills + Sort Menu
struct CategoryAndSortBar: View {
    @EnvironmentObject var store: KomaStore
    var showSort: Bool = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MediaCategory.allCases) { cat in
                            let selected = store.selectedCategory == cat
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    store.selectedCategory = cat
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: cat.icon)
                                        .font(.caption.weight(.semibold))
                                    Text(cat.rawValue)
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.primary : Color.clear)
                                        .background(.ultraThinMaterial, in: Capsule())
                                )
                                .foregroundStyle(selected ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(scheme == .dark ? 0.18 : 0.6), lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, showSort ? 4 : 16)
                }

                if showSort {
                    Menu {
                        ForEach(SortOption.allCases) { option in
                            Button {
                                store.selectedSort = option
                            } label: {
                                Label(
                                    option.rawValue,
                                    systemImage: store.selectedSort == option ? "checkmark" : ""
                                )
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                            .foregroundStyle(.primary)
                    }
                    .padding(.trailing, 16)
                }
            }

            // Manga / Manhwa / Manhua / Light Novel sub-chips
            if store.selectedCategory == .manga {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MangaSubFilter.allCases) { sub in
                            let isSub = store.selectedMangaSubFilter == sub
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    store.selectedMangaSubFilter = sub
                                }
                            } label: {
                                Text(sub.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule()
                                            .fill(isSub ? Color.pink.opacity(0.85) : Color.primary.opacity(0.08))
                                    )
                                    .foregroundStyle(isSub ? .white : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

// MARK: - Artwork Image Helper
struct PosterImage: View {
    let urlString: String?
    var cornerRadius: CGFloat = 14

    var body: some View {
        Color.clear
            .overlay {
                if let str = urlString, let url = URL(string: str) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay(
                Image(systemName: "film.stack")
                    .font(.title3)
                    .foregroundStyle(.secondary.opacity(0.5))
            )
    }
}

// MARK: - Floating Quick-Track Pill (Apple Music Mini-Player Slot)
struct QuickTrackPill: View {
    let item: MediaItem
    let onTapCard: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTapCard) {
                HStack(spacing: 12) {
                    PosterImage(urlString: item.coverURL, cornerRadius: 10)
                        .frame(width: 40, height: 48)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(.primary)

                        Text("\(item.badgeText) · \(item.progressText)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)

            Button(action: onIncrement) {
                Text(item.quickActionLabel)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(hex: item.accentHex).gradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlass(cornerRadius: 24)
        .padding(.horizontal, 16)
    }
}
