import SwiftUI
import CryptoKit
import UIKit
import ImageIO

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
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryCache.countLimit = 180
        memoryCache.totalCostLimit = 64 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("KomaImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.memoryCache.removeAllObjects()
        }
    }

    func memoryImage(for urlString: String) -> UIImage? {
        memoryCache.object(forKey: urlString as NSString)
    }

    func loadImage(from urlString: String, maxPixelSize: CGFloat = 720) async -> UIImage? {
        if let mem = memoryImage(for: urlString) {
            return mem
        }

        let fileURL = diskURL(for: urlString)
        return await deduplicator.load(urlString: urlString) { [weak self] in
            if let data = try? Data(contentsOf: fileURL),
               let diskImage = await self?.decodeImageOffMain(from: data, maxPixelSize: maxPixelSize) {
                self?.storeInMemory(diskImage, for: urlString)
                return diskImage
            }

            guard let url = URL(string: urlString) else { return nil }
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            request.timeoutInterval = 20

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                guard let image = await self?.decodeImageOffMain(from: data, maxPixelSize: maxPixelSize) else { return nil }
                try? data.write(to: fileURL, options: .atomic)
                self?.storeInMemory(image, for: urlString)
                return image
            } catch {
                return nil
            }
        }
    }

    private func decodeImageOffMain(from data: Data, maxPixelSize: CGFloat = 900) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
                    let ui = UIImage(cgImage: cgImage)
                    return ui.preparingForDisplay() ?? ui
                }
            }
            guard let fallback = UIImage(data: data) else { return nil }
            return fallback.preparingForDisplay() ?? fallback
        }.value
    }

    func currentDiskCacheBytes() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return urls.reduce(Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func formattedCacheSize() -> String {
        let mb = Double(currentDiskCacheBytes()) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        let fm = FileManager.default
        if let urls = try? fm.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: nil) {
            for url in urls {
                try? fm.removeItem(at: url)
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

// MARK: - Theme-Aware Dynamic Ambient Backdrop (120Hz GPU-Safe, Zero Fullscreen Image Blur)
struct AmbientGlassBackground: View {
    let imageURL: String?
    let accentHex: String?
    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = store.selectedTheme
        let base = KomaSurface.canvas(for: scheme, theme: theme)

        base
            .overlay {
                if theme != .oledNoir {
                    LinearGradient(
                        colors: [
                            (theme == .midnight && accentHex != nil ? Color(hex: accentHex) : theme.accentColor)
                                .opacity(scheme == .dark ? 0.12 : 0.08),
                            Color.clear,
                            theme.secondaryColor.opacity(scheme == .dark ? 0.06 : 0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .ignoresSafeArea()
    }
}

// MARK: - Theme-Aware Liquid Glass Surface Modifier
struct LiquidGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 22
    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let theme = store.selectedTheme
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: theme.cardFillColors(for: scheme),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: theme.cardBorderColors(for: scheme),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: theme.isIconMatch ? 1.15 : 0.9
                            )
                    )
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? (theme == .oledNoir ? 0.55 : 0.35) : 0.10),
                radius: 16,
                x: 0,
                y: 8
            )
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
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.primary : KomaSurface.elevatedCard(for: scheme, theme: store.selectedTheme))
                                )
                                .foregroundStyle(selected ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(KomaSurface.hairline(for: scheme), lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 16)
                }
                .mask {
                    if showSort {
                        HStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 18)
                        }
                    } else {
                        Color.black
                    }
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
                    .accessibilityLabel("Sort")
                    .padding(.trailing, 16)
                }
            }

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
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule()
                                            .fill(isSub ? store.selectedTheme.accentColor.opacity(0.9) : Color.primary.opacity(0.08))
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
                .allowsHitTesting(false)
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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

    @EnvironmentObject var store: KomaStore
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
                            .background(store.selectedTheme.accentGradient, in: Capsule())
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
            .contextMenu {
                Button {
                    WatchReadLauncher.open(item)
                } label: {
                    Label(item.category == .manga ? "Read Now" : "Watch Now", systemImage: "safari")
                }
                Button {
                    withAnimation { isHidden = true }
                } label: {
                    Label("Hide Quick Bar", systemImage: "chevron.down.circle")
                }
            }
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
