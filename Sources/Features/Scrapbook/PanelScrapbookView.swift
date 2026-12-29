import PencilKit
import SwiftUI
import UIKit

struct PanelScrapbookView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var vault = KomaUserVaultStore.shared
    @State private var editingClip: ScrapbookClipItem? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if vault.scrapbookClips.isEmpty {
                    KomaStateCard(
                        icon: "photo.on.rectangle.angled",
                        title: "Panel Scrapbook is Empty",
                        subtitle: "Long-press any manga page or Guided View panel and tap \"Clip to Scrapbook\" to collect favorite panels locally without cluttering Photos.",
                        accentColor: store.selectedTheme.accentColor
                    )
                    .padding(24)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(vault.scrapbookClips) { clip in
                                VStack(alignment: .leading, spacing: 8) {
                                    if let img = vault.loadClipImage(for: clip) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(height: 190)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(clip.title)
                                            .font(.caption.weight(.bold))
                                            .lineLimit(1)
                                        Text("Ch. \(clip.chapterLabel) · p.\(clip.pageNumber)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    HStack {
                                        Button {
                                            editingClip = clip
                                        } label: {
                                            Label("Markup", systemImage: "pencil.tip.crop.circle")
                                                .font(.caption2.weight(.bold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)

                                        Spacer()

                                        Button(role: .destructive) {
                                            vault.deleteClip(id: clip.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                                .padding(10)
                                .komaLiquidGlass(.elevatedCard)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Panel Scrapbook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(item: $editingClip) { clip in
                if let img = vault.loadClipImage(for: clip) {
                    ScrapbookMarkupEditorSheet(
                        clip: clip,
                        baseImage: img,
                        onSave: { rendered in
                            vault.replaceClipImage(clipId: clip.id, newImage: rendered)
                            store.showToast("Saved markup to Scrapbook")
                        },
                        onExportPhotos: { rendered in
                            UIImageWriteToSavedPhotosAlbum(rendered, nil, nil, nil)
                            store.showToast("Exported panel to Photos")
                        }
                    )
                }
            }
        }
    }
}

private struct ScrapbookMarkupEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let clip: ScrapbookClipItem
    let baseImage: UIImage
    let onSave: (UIImage) -> Void
    let onExportPhotos: (UIImage) -> Void

    @State private var canvasView = PKCanvasView()

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: baseImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)

                    ScrapbookPencilKitCanvas(canvasView: $canvasView)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .navigationTitle("Markup · Ch. \(clip.chapterLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 12) {
                        Button {
                            let merged = renderMergedImage()
                            onExportPhotos(merged)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }

                        Button("Save") {
                            let merged = renderMergedImage()
                            onSave(merged)
                            dismiss()
                        }
                        .fontWeight(.bold)
                    }
                }
            }
        }
    }

    private func renderMergedImage() -> UIImage {
        let size = baseImage.size
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let drawingImg = canvasView.drawing.image(from: canvasView.bounds, scale: 2.0)

        return renderer.image { _ in
            baseImage.draw(in: CGRect(origin: .zero, size: size))
            if drawingImg.size.width > 0 && drawingImg.size.height > 0 {
                drawingImg.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}

private struct ScrapbookPencilKitCanvas: UIViewRepresentable {
    @Binding var canvasView: PKCanvasView

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PKCanvasView {
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.drawingPolicy = .anyInput
        canvasView.tool = PKInkingTool(.pen, color: .systemPink, width: 4)
        context.coordinator.attachToolPicker(to: canvasView)
        return canvasView
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {}

    final class Coordinator {
        private var toolPicker: PKToolPicker?

        func attachToolPicker(to canvasView: PKCanvasView) {
            DispatchQueue.main.async {
                let picker = PKToolPicker()
                picker.setVisible(true, forFirstResponder: canvasView)
                picker.addObserver(canvasView)
                canvasView.becomeFirstResponder()
                self.toolPicker = picker
            }
        }
    }
}
