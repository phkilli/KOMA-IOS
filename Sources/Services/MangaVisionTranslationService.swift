import Foundation
import SwiftUI
import UIKit
import Vision
#if canImport(Translation)
import Translation
#endif

// MARK: - Vision Smart Panel Detector (Normalized Top-Left Coordinates 0...1)

actor MangaPanelDetector {
    static let shared = MangaPanelDetector()

    private var cache: [String: [CGRect]] = [:]

    func detectPanels(
        in image: UIImage,
        cacheKey: String,
        isRTL: Bool
    ) async -> [CGRect] {
        let fullKey = "\(cacheKey)|\(isRTL ? "rtl" : "ltr")"
        if let cached = cache[fullKey] {
            return cached
        }

        guard let cgImage = image.cgImage else {
            return [CGRect(x: 0, y: 0, width: 1, height: 1)]
        }

        let detected = await Task.detached(priority: .userInitiated) {
            Self.runDetection(cgImage: cgImage, isRTL: isRTL)
        }.value

        cache[fullKey] = detected
        if cache.count > 80 {
            cache.removeAll()
            cache[fullKey] = detected
        }
        return detected
    }

    private static func runDetection(cgImage: CGImage, isRTL: Bool) -> [CGRect] {
        var rects = detectViaVisionRectangles(cgImage: cgImage)
        if rects.count < 2 {
            let gutterRects = detectViaGutterAnalysis(cgImage: cgImage)
            if gutterRects.count >= rects.count {
                rects = gutterRects
            }
        }

        let filtered = deduplicateAndFilter(rects)
        guard !filtered.isEmpty else {
            return [CGRect(x: 0, y: 0, width: 1, height: 1)]
        }
        return sortPanels(filtered, isRTL: isRTL)
    }

    private static func detectViaVisionRectangles(cgImage: CGImage) -> [CGRect] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 12
        request.minimumConfidence = 0.52
        request.minimumSize = 0.14
        request.minimumAspectRatio = 0.22
        request.quadratureTolerance = 14

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])

        guard let observations = request.results, !observations.isEmpty else { return [] }
        return observations.map { obs in
            // Convert Vision bottom-left normalized coordinates to SwiftUI top-left normalized coordinates
            let bb = obs.boundingBox
            return CGRect(
                x: max(0, min(1, bb.minX)),
                y: max(0, min(1, 1.0 - bb.maxY)),
                width: max(0.05, min(1, bb.width)),
                height: max(0.05, min(1, bb.height))
            )
        }
    }

    /// Gutter whitespace/black-border projection analysis fallback for manga pages without crisp rectangular borders.
    private static func detectViaGutterAnalysis(cgImage: CGImage) -> [CGRect] {
        let sampleW = 160
        let sampleH = max(160, min(320, Int(Double(sampleW) * Double(cgImage.height) / Double(max(1, cgImage.width)))))
        let colorSpace = CGColorSpaceCreateDeviceGray()
        var pixels = [UInt8](repeating: 255, count: sampleW * sampleH)

        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return []
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        func isUniformGutterRow(_ y: Int) -> Bool {
            var whiteCount = 0
            var blackCount = 0
            let rowStart = y * sampleW
            for x in 0..<sampleW {
                let v = pixels[rowStart + x]
                if v > 236 { whiteCount += 1 }
                else if v < 18 { blackCount += 1 }
            }
            let ratio = Double(max(whiteCount, blackCount)) / Double(sampleW)
            return ratio >= 0.93
        }

        func isUniformGutterCol(_ x: Int, yStart: Int, yEnd: Int) -> Bool {
            let span = max(1, yEnd - yStart)
            var whiteCount = 0
            var blackCount = 0
            for y in yStart..<yEnd {
                let v = pixels[y * sampleW + x]
                if v > 236 { whiteCount += 1 }
                else if v < 18 { blackCount += 1 }
            }
            let ratio = Double(max(whiteCount, blackCount)) / Double(span)
            return ratio >= 0.92
        }

        // 1. Split page horizontally into row bands
        var rowBands: [(Int, Int)] = []
        var bandStart: Int? = nil
        for y in 0..<sampleH {
            let gutter = isUniformGutterRow(y)
            if !gutter && bandStart == nil {
                bandStart = y
            } else if gutter, let start = bandStart {
                if (y - start) >= Int(Double(sampleH) * 0.10) {
                    rowBands.append((start, y))
                }
                bandStart = nil
            }
        }
        if let start = bandStart, (sampleH - start) >= Int(Double(sampleH) * 0.10) {
            rowBands.append((start, sampleH))
        }

        if rowBands.isEmpty {
            rowBands = [(0, sampleH)]
        }

        // 2. Within each row band, split vertically into individual panels
        var results: [CGRect] = []
        for (y0, y1) in rowBands {
            var colStart: Int? = nil
            var rowRects: [CGRect] = []
            for x in 0..<sampleW {
                let gutter = isUniformGutterCol(x, yStart: y0, yEnd: y1)
                if !gutter && colStart == nil {
                    colStart = x
                } else if gutter, let start = colStart {
                    if (x - start) >= Int(Double(sampleW) * 0.16) {
                        rowRects.append(CGRect(
                            x: Double(start) / Double(sampleW),
                            y: Double(y0) / Double(sampleH),
                            width: Double(x - start) / Double(sampleW),
                            height: Double(y1 - y0) / Double(sampleH)
                        ))
                    }
                    colStart = nil
                }
            }
            if let start = colStart, (sampleW - start) >= Int(Double(sampleW) * 0.16) {
                rowRects.append(CGRect(
                    x: Double(start) / Double(sampleW),
                    y: Double(y0) / Double(sampleH),
                    width: Double(sampleW - start) / Double(sampleW),
                    height: Double(y1 - y0) / Double(sampleH)
                ))
            }

            if rowRects.isEmpty {
                results.append(CGRect(
                    x: 0.02,
                    y: Double(y0) / Double(sampleH),
                    width: 0.96,
                    height: Double(y1 - y0) / Double(sampleH)
                ))
            } else {
                results.append(contentsOf: rowRects)
            }
        }

        return results
    }

    private static func deduplicateAndFilter(_ rects: [CGRect]) -> [CGRect] {
        let valid = rects.filter { rect in
            let area = rect.width * rect.height
            return area >= 0.04 && area <= 0.96
        }

        var kept: [CGRect] = []
        for rect in valid.sorted(by: { ($0.width * $0.height) > ($1.width * $1.height) }) {
            let overlaps = kept.contains { existing in
                let inter = existing.intersection(rect)
                guard !inter.isNull else { return false }
                let interArea = inter.width * inter.height
                let minArea = min(existing.width * existing.height, rect.width * rect.height)
                return minArea > 0 && (interArea / minArea) > 0.65
            }
            if !overlaps {
                kept.append(rect)
            }
        }
        return kept
    }

    private static func sortPanels(_ rects: [CGRect], isRTL: Bool) -> [CGRect] {
        // Group into horizontal tiers by vertical overlap, then sort each tier RTL (Manga) or LTR (Manhwa)
        let byTop = rects.sorted { $0.minY < $1.minY }
        var rows: [[CGRect]] = []

        for rect in byTop {
            if var lastRow = rows.last,
               let anchor = lastRow.first,
               rect.midY <= anchor.maxY - min(anchor.height, rect.height) * 0.15 {
                lastRow.append(rect)
                rows[rows.count - 1] = lastRow
            } else {
                rows.append([rect])
            }
        }

        return rows.flatMap { row in
            row.sorted { a, b in
                isRTL ? (a.midX > b.midX) : (a.midX < b.midX)
            }
        }
    }
}

// MARK: - On-Device Bubble OCR + Language Detection

struct BubbleOCRResult: Identifiable, Equatable, Sendable {
    let id = UUID()
    let recognizedText: String
    let detectedLanguageCode: String
    let normalizedAnchor: CGPoint
}

enum MangaBubbleOCR {
    static func recognizeBubble(
        in image: UIImage,
        normalizedPoint: CGPoint
    ) async -> BubbleOCRResult? {
        guard let cgImage = image.cgImage else { return nil }
        let clampedPoint = CGPoint(
            x: min(max(normalizedPoint.x, 0.02), 0.98),
            y: min(max(normalizedPoint.y, 0.02), 0.98)
        )

        return await Task.detached(priority: .userInitiated) {
            let imgW = CGFloat(cgImage.width)
            let imgH = CGFloat(cgImage.height)
            let cropW = imgW * 0.42
            let cropH = imgH * 0.30
            let originX = min(max(0, clampedPoint.x * imgW - cropW * 0.5), max(0, imgW - cropW))
            let originY = min(max(0, clampedPoint.y * imgH - cropH * 0.5), max(0, imgH - cropH))
            let cropRect = CGRect(x: originX, y: originY, width: min(cropW, imgW), height: min(cropH, imgH))

            guard let cropped = cgImage.cropping(to: cropRect) else { return nil }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "en-US"]

            let handler = VNImageRequestHandler(cgImage: cropped, options: [:])
            try? handler.perform([request])

            guard let observations = request.results, !observations.isEmpty else {
                return nil
            }

            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return nil }

            let joined = lines.joined(separator: " ")
            let lang = detectScriptLanguage(in: joined)
            return BubbleOCRResult(
                recognizedText: joined,
                detectedLanguageCode: lang,
                normalizedAnchor: clampedPoint
            )
        }.value
    }

    private static func detectScriptLanguage(in text: String) -> String {
        var hiraganaKatakana = 0
        var hangul = 0
        var cjk = 0
        var latin = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) {
                hiraganaKatakana += 1
            } else if (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) {
                hangul += 1
            } else if (0x4E00...0x9FFF).contains(v) {
                cjk += 1
            } else if (0x0041...0x007A).contains(v) {
                latin += 1
            }
        }

        if hangul >= 2 { return "ko" }
        if hiraganaKatakana >= 1 { return "ja" }
        if cjk >= 2 { return "zh-Hans" }
        if latin >= 2 { return "en" }
        return "ja"
    }
}

// MARK: - Floating Liquid Glass Bubble Translation Overlay

struct MangaBubbleTranslationOverlay: View {
    let ocrResult: BubbleOCRResult
    let accentColor: Color
    let onCopy: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            IOS18TranslationBubbleCard(
                ocrResult: ocrResult,
                accentColor: accentColor,
                onCopy: onCopy,
                onDismiss: onDismiss
            )
        } else {
            LegacyOCRBubbleCard(
                ocrResult: ocrResult,
                accentColor: accentColor,
                onCopy: onCopy,
                onDismiss: onDismiss
            )
        }
        #else
        LegacyOCRBubbleCard(
            ocrResult: ocrResult,
            accentColor: accentColor,
            onCopy: onCopy,
            onDismiss: onDismiss
        )
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18.0, *)
private struct IOS18TranslationBubbleCard: View {
    let ocrResult: BubbleOCRResult
    let accentColor: Color
    let onCopy: (String) -> Void
    let onDismiss: () -> Void

    @State private var configuration: TranslationSession.Configuration? = nil
    @State private var translatedText: String? = nil
    @State private var aiContextText: String? = nil
    @State private var isLoadingAIContext = false
    @State private var statusMessage: String = "Translating on-device..."
    @State private var needsDownload = false

    private var sourceLanguage: Locale.Language {
        Locale.Language(identifier: ocrResult.detectedLanguageCode)
    }

    private var targetLanguage: Locale.Language {
        Locale.Language(identifier: "en")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Bubble Translate (\(ocrResult.detectedLanguageCode.uppercased()) → EN)", systemImage: "character.bubble.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accentColor)
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
            }

            if let translatedText {
                Text(translatedText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
            } else {
                HStack(spacing: 8) {
                    if !needsDownload {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.8)
                    }
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }

            if needsDownload {
                Button {
                    needsDownload = false
                    statusMessage = "Preparing offline language pack..."
                    configuration = TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
                } label: {
                    Label("Download Offline Pack & Translate", systemImage: "arrow.down.circle.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            Divider()
                .overlay(Color.white.opacity(0.18))

            Text(ocrResult.recognizedText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(3)

            if let aiContextText {
                VStack(alignment: .leading, spacing: 4) {
                    Label("AI Localization & Context", systemImage: "sparkles")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(accentColor)
                    Text(aiContextText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.92))
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 8) {
                Button {
                    onCopy(ocrResult.recognizedText)
                } label: {
                    Label("Raw", systemImage: "doc.on.doc")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                if let translatedText {
                    Button {
                        onCopy(translatedText)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(accentColor.opacity(0.85), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    runAIContextTranslate()
                } label: {
                    HStack(spacing: 4) {
                        if isLoadingAIContext {
                            ProgressView().tint(.white).scaleEffect(0.65)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text("AI Context")
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.purple.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isLoadingAIContext)
            }
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accentColor.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        .task(id: ocrResult.id) {
            await checkAvailabilityAndStart()
        }
        .translationTask(configuration) { session in
            do {
                try await session.prepareTranslation()
                let response = try await session.translate(ocrResult.recognizedText)
                await MainActor.run {
                    translatedText = response.targetText
                    needsDownload = false
                }
            } catch {
                await MainActor.run {
                    statusMessage = "On-device translation unavailable: \(error.localizedDescription)"
                }
            }
        }
    }

    private func checkAvailabilityAndStart() async {
        translatedText = nil
        needsDownload = false

        if ocrResult.detectedLanguageCode.lowercased().hasPrefix("en") {
            translatedText = ocrResult.recognizedText
            return
        }

        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLanguage, to: targetLanguage)
        switch status {
        case .installed:
            statusMessage = "Translating on-device..."
            if configuration == nil {
                configuration = TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
            } else {
                configuration?.invalidate()
            }
        case .supported:
            needsDownload = true
            statusMessage = "Offline language pack needs a one-time Apple download."
        case .unsupported:
            statusMessage = "Offline translation for \(ocrResult.detectedLanguageCode.uppercased()) is not supported on this device."
        @unknown default:
            statusMessage = "Offline translation status unknown."
        }
    }

    private func runAIContextTranslate() {
        isLoadingAIContext = true
        aiContextText = ""
        let sys = "You are a manga localization specialist. Provide a natural English translation and briefly explain any idioms, honorifics, slang, or SFX nuance in 2-3 short lines."
        Task {
            do {
                _ = try await KomaAIEngine.shared.streamResponse(
                    systemPrompt: sys,
                    userPrompt: "Manga bubble text (\(ocrResult.detectedLanguageCode)): \(ocrResult.recognizedText)"
                ) { delta in
                    aiContextText = (aiContextText ?? "") + delta
                }
            } catch {
                aiContextText = error.localizedDescription
            }
            isLoadingAIContext = false
        }
    }
}
#endif

private struct LegacyOCRBubbleCard: View {
    let ocrResult: BubbleOCRResult
    let accentColor: Color
    let onCopy: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Detected Text (\(ocrResult.detectedLanguageCode.uppercased()))", systemImage: "text.viewfinder")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accentColor)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
            }

            Text(ocrResult.recognizedText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .textSelection(.enabled)

            Text("On-device Apple Translation requires iOS 18+.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))

            Button {
                onCopy(ocrResult.recognizedText)
            } label: {
                Label("Copy Text", systemImage: "doc.on.doc")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accentColor.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
    }
}
