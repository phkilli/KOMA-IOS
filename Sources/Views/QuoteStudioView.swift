import SwiftUI
import UIKit

struct CapturedQuoteFrame: Identifiable {
    let id = UUID()
    let image: UIImage
    let timestampSeconds: Double
    let subtitleText: String?
}

struct QuoteStudioCollageSheet: View {
    @Environment(\.dismiss) private var dismiss

    let animeTitle: String
    let episodeNumber: Int
    @Binding var frames: [CapturedQuoteFrame]
    let accentColor: Color
    let onSavedToast: (String) -> Void

    @State private var includeWatermark = true
    @State private var cinemaBorder = true
    @State private var renderedCollage: UIImage? = nil
    @State private var isSavingToPhotos = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if frames.isEmpty {
                        ContentUnavailableView(
                            "No Frames Captured",
                            systemImage: "photo.on.rectangle.angled",
                            description: Text("Capture 1 to 4 moments from the player toolbar to stitch a shareable quote strip.")
                        )
                        .padding(.top, 40)
                    } else {
                        if let collage = renderedCollage {
                            Image(uiImage: collage)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                                )
                                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                        }

                        VStack(spacing: 10) {
                            Toggle("Anime & Episode Watermark", isOn: $includeWatermark)
                            Toggle("Cinema Matte Framing", isOn: $cinemaBorder)
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Captured Moments (\(frames.count)/4)")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Button("Clear All", role: .destructive) {
                                    frames.removeAll()
                                    renderedCollage = nil
                                }
                                .font(.caption.weight(.semibold))
                            }

                            ForEach(Array(frames.enumerated()), id: \.element.id) { idx, frame in
                                HStack(spacing: 12) {
                                    Image(uiImage: frame.image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 76, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Frame \(idx + 1) · \(formatTimestamp(frame.timestampSeconds))")
                                            .font(.caption.weight(.bold).monospacedDigit())
                                        if let sub = frame.subtitleText, !sub.isEmpty {
                                            Text(sub)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()

                                    if idx > 0 {
                                        Button {
                                            frames.swapAt(idx, idx - 1)
                                        } label: {
                                            Image(systemName: "arrow.up.circle")
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Button(role: .destructive) {
                                        frames.remove(at: idx)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(10)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }

                        if let collage = renderedCollage {
                            HStack(spacing: 12) {
                                ShareLink(
                                    item: Image(uiImage: collage),
                                    preview: SharePreview("\(animeTitle) Ep. \(episodeNumber)", image: Image(uiImage: collage))
                                ) {
                                    Label("Share Strip", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .foregroundStyle(.white)
                                }

                                Button {
                                    isSavingToPhotos = true
                                    UIImageWriteToSavedPhotosAlbum(collage, nil, nil, nil)
                                    isSavingToPhotos = false
                                    onSavedToast("Saved Quote Strip to Photos")
                                } label: {
                                    Label("Save Photos", systemImage: "photo.badge.arrow.down")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                                        )
                                        .foregroundStyle(.primary)
                                }
                                .disabled(isSavingToPhotos)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Quote Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { regenerateCollage() }
            .onChange(of: frames.map(\.id)) { _, _ in regenerateCollage() }
            .onChange(of: includeWatermark) { _, _ in regenerateCollage() }
            .onChange(of: cinemaBorder) { _, _ in regenerateCollage() }
        }
    }

    private func regenerateCollage() {
        renderedCollage = Self.stitchCollage(
            frames: frames,
            animeTitle: animeTitle,
            episodeNumber: episodeNumber,
            includeWatermark: includeWatermark,
            cinemaBorder: cinemaBorder
        )
    }

    static func stitchCollage(
        frames: [CapturedQuoteFrame],
        animeTitle: String,
        episodeNumber: Int,
        includeWatermark: Bool,
        cinemaBorder: Bool
    ) -> UIImage? {
        guard !frames.isEmpty else { return nil }
        let targetWidth: CGFloat = 1280
        let outerPad: CGFloat = cinemaBorder ? 28 : 0
        let gap: CGFloat = cinemaBorder ? 14 : 4
        let innerWidth = targetWidth - outerPad * 2
        let watermarkHeight: CGFloat = includeWatermark ? 54 : 0

        let frameHeights: [CGFloat] = frames.map { frame in
            let w = max(frame.image.size.width, 1)
            let h = max(frame.image.size.height, 1)
            return round(innerWidth * (h / w))
        }

        let totalHeight = outerPad * 2
            + frameHeights.reduce(0, +)
            + gap * CGFloat(max(0, frames.count - 1))
            + watermarkHeight

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetWidth, height: totalHeight), format: format)

        return renderer.image { ctx in
            UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: totalHeight))

            var cursorY = outerPad
            for (idx, frame) in frames.enumerated() {
                let h = frameHeights[idx]
                let rect = CGRect(x: outerPad, y: cursorY, width: innerWidth, height: h)
                if cinemaBorder {
                    let clipPath = UIBezierPath(roundedRect: rect, cornerRadius: 12)
                    ctx.cgContext.saveGState()
                    clipPath.addClip()
                    frame.image.draw(in: rect)
                    ctx.cgContext.restoreGState()
                } else {
                    frame.image.draw(in: rect)
                }
                cursorY += h + gap
            }

            if includeWatermark {
                let wmY = totalHeight - outerPad - watermarkHeight + 16
                let titleText = "\(animeTitle)  ·  Episode \(episodeNumber)"
                let leftAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.86)
                ]
                let rightAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 18, weight: .bold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.50)
                ]

                let insetX = max(outerPad, 22)
                (titleText as NSString).draw(
                    in: CGRect(x: insetX, y: wmY, width: targetWidth - insetX * 2 - 140, height: 32),
                    withAttributes: leftAttrs
                )

                let brand = "KOMA" as NSString
                let brandSize = brand.size(withAttributes: rightAttrs)
                brand.draw(
                    at: CGPoint(x: targetWidth - insetX - brandSize.width, y: wmY + 3),
                    withAttributes: rightAttrs
                )
            }
        }
    }

    private func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
