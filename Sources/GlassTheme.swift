import SwiftUI
import CryptoKit
import UIKit

// MARK: - Persistent Memory + Disk Image Cache
private actor ImageDownloadDeduplicator {
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func load(
        urlString: String,
        operation: @escaping @Sendable () async -> UIImage?
    ) async -> UIImage? {
        if let existing = inFlight[urlString] {
            return await existing.value
        }
        let task = Task {
            await operation()
        }
        inFlight[urlString] = task
        let result = await task.value
        inFlight[urlString] = nil
        return result
    }
}

final class ImageCacheManager: @unchecked Sendable {
    static let shared = ImageCacheManager()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let deduplicator = ImageDownloadDeduplicator()

    private init() {
        memoryCache.countLimit = 250
        memoryCache.totalCostLimit = 100 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("KomaImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func memoryImage(for urlString: String) -> UIImage? {
        memoryCache.object(forKey: urlString as NSString)
    }

    func loadImage(from urlString: String) async -> UIImage? {
        if let mem = memoryImage(for: urlString) {
            return mem
        }

        let fileURL = diskURL(for: urlString)
        return await deduplicator.load(urlString: urlString) { [weak self] in
            // 1. Load from local disk cache if previously saved
            if let data = try? Data(contentsOf: fileURL),
               let diskImage = UIImage(data: data) {
                self?.storeInMemory(diskImage, for: urlString)
                return diskImage
            }

            // 2. Download once and save to disk + memory
            guard let url = URL(string: urlString) else { return nil }
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            request.timeoutInterval = 20

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                guard let image = UIImage(data: data) else { return nil }
                try? data.write(to: fileURL, options: .atomic)
                self?.storeInMemory(image, for: urlString)
                return image
            } catch {
                return nil
            }
        }
    }

    private func storeInMemory(_ image: UIImage, for urlString: String) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        memoryCache.setObject(image, forKey: urlString as NSString, cost: max(cost, 1))
    }

    private func diskURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let filename = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(filename)
    }
}

struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let urlString: String?
    var resetOnChange: Bool = true
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var uiImage: UIImage?
    @State private var loadedURL: String?

    init(
        urlString: String?,
        resetOnChange: Bool = true,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.urlString = urlString
        self.resetOnChange = resetOnChange
        self.content = content
        self.placeholder = placeholder

        if let urlString, let cached = ImageCacheManager.shared.memoryImage(for: urlString) {
            _uiImage = State(initialValue: cached)
            _loadedURL = State(initialValue: urlString)
        } else {
            _uiImage = State(initialValue: nil)
            _loadedURL = State(initialValue: nil)
        }
    }

    var body: some View {
        Group {
            if let uiImage {
                content(Image(uiImage: uiImage))
            } else {
                placeholder()
            }
        }
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                if resetOnChange {
                    uiImage = nil
                    loadedURL = nil
                }
                return
            }

            if loadedURL == urlString && uiImage != nil {
                return
            }

            if let mem = ImageCacheManager.shared.memoryImage(for: urlString) {
                uiImage = mem
                loadedURL = urlString
                return
            }

            if resetOnChange && loadedURL != urlString {
                uiImage = nil
            }

            let loaded = await ImageCacheManager.shared.loadImage(from: urlString)
            if !Task.isCancelled, let loaded {
                uiImage = loaded
                loadedURL = urlString
            }
        }
    }
}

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
                CachedAsyncImage(urlString: imageURL, resetOnChange: false) { image in
                    image
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 75)
                        .saturation(1.6)
                        .opacity(scheme == .dark ? 0.38 : 0.25)
                } placeholder: {
                    Color.clear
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

// MARK: - Artwork Image Helper (Cached)
struct PosterImage: View {
    let urlString: String?
    var cornerRadius: CGFloat = 14

    var body: some View {
        Color.clear
            .overlay {
                CachedAsyncImage(urlString: urlString) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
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

// MARK: - Floating Quick-Track Pill (Swipe Down to Close)
struct QuickTrackPill: View {
    let item: MediaItem
    let onTapCard: () -> Void
    let onIncrement: () -> Void

    @AppStorage("koma_quick_track_hidden") private var isHidden = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        if isHidden {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    isHidden = false
                }
            } label: {
                Capsule()
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 40, height: 5)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onEnded { value in
                        if value.translation.height < -15 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                isHidden = false
                            }
                        }
                    }
            )
            .transition(.opacity)
        } else {
            VStack(spacing: 4) {
                Capsule()
                    .fill(Color.primary.opacity(0.22))
                    .frame(width: 32, height: 3.5)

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
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .liquidGlass(cornerRadius: 24)
            .padding(.horizontal, 16)
            .offset(y: dragOffset)
            .opacity(max(0.15, 1.0 - Double(dragOffset) / 110.0))
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .local)
                    .onChanged { value in
                        if value.translation.height > 0 && abs(value.translation.height) >= abs(value.translation.width) {
                            dragOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        if value.translation.height > 36 || value.predictedEndTranslation.height > 90 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                isHidden = true
                                dragOffset = 0
                            }
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
