import ARKit
import CoreImage
import Foundation
import Metal
import Observation
import UIKit

// MARK: - Metal Manga Shaders (Smart OLED Dark, Warm E-Ink Paper, Screentone De-Moiré)

enum KomaMangaShaderMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off = "Original"
    case smartOLEDDark = "Smart OLED Dark"
    case warmEInk = "Warm E-Ink"
    case screentoneCleaner = "De-Moiré Cleaner"

    var id: String { rawValue }

    var kernelMode: Int32 {
        switch self {
        case .off: return 0
        case .smartOLEDDark: return 1
        case .warmEInk: return 2
        case .screentoneCleaner: return 3
        }
    }

    var icon: String {
        switch self {
        case .off: return "doc"
        case .smartOLEDDark: return "moon.stars.fill"
        case .warmEInk: return "sun.dust.fill"
        case .screentoneCleaner: return "sparkles"
        }
    }
}

enum MangaTapZonePreset: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard (L / HUD / R)"
    case oneHandRight = "One-Hand Right"
    case oneHandLeft = "One-Hand Left"

    var id: String { rawValue }
}

private struct KomaMangaShaderParamsSwift {
    var mode: Int32
    var strength: Float
}

actor MangaMetalShaderEngine {
    static let shared = MangaMetalShaderEngine()

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let pipeline: MTLComputePipelineState?
    private var processedCache: [String: UIImage] = [:]

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        if let dev,
           let lib = dev.makeDefaultLibrary(),
           let fn = lib.makeFunction(name: "komaMangaFilterKernel") {
            self.pipeline = try? dev.makeComputePipelineState(function: fn)
        } else {
            self.pipeline = nil
        }
    }

    func process(image: UIImage, cacheKey: String, mode: KomaMangaShaderMode, autoTrimBorders: Bool) async -> UIImage {
        if mode == .off && !autoTrimBorders { return image }
        let fullKey = "\(cacheKey)|\(mode.rawValue)|\(autoTrimBorders)"
        if let hit = processedCache[fullKey] { return hit }

        var working = image
        if autoTrimBorders {
            working = Self.trimWhiteBorders(of: working)
        }

        if mode != .off, let filtered = applyMetalFilter(to: working, mode: mode) {
            working = filtered
        }

        if processedCache.count > 24 {
            processedCache.removeAll()
        }
        processedCache[fullKey] = working
        return working
    }

    private func applyMetalFilter(to image: UIImage, mode: KomaMangaShaderMode) -> UIImage? {
        guard let device, let commandQueue, let pipeline, let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        texDesc.usage = [.shaderRead]
        guard let inTex = device.makeTexture(descriptor: texDesc) else { return nil }
        inTex.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: rgba,
            bytesPerRow: bytesPerRow
        )

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        outDesc.usage = [.shaderWrite]
        guard let outTex = device.makeTexture(descriptor: outDesc),
              let cmdBuffer = commandQueue.makeCommandBuffer(),
              let enc = cmdBuffer.makeComputeCommandEncoder() else { return nil }

        var params = KomaMangaShaderParamsSwift(mode: mode.kernelMode, strength: 1.0)
        enc.setComputePipelineState(pipeline)
        enc.setTexture(inTex, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setBytes(&params, length: MemoryLayout<KomaMangaShaderParamsSwift>.stride, index: 0)

        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        let threadsPerGroup = MTLSize(width: w, height: h, depth: 1)
        let threadsPerGrid = MTLSize(width: width, height: height, depth: 1)
        enc.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        enc.endEncoding()
        cmdBuffer.commit()
        cmdBuffer.waitUntilCompleted()

        var outBytes = [UInt8](repeating: 0, count: height * bytesPerRow)
        outTex.getBytes(
            &outBytes,
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )

        guard let outCtx = CGContext(
            data: &outBytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
        let outCG = outCtx.makeImage() else {
            return nil
        }

        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Trims uniform white margins from manga pages cleanly.
    private static func trimWhiteBorders(of image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let sampleW = 120
        let sampleH = max(120, min(260, Int(Double(sampleW) * Double(cg.height) / Double(max(1, cg.width)))))
        var gray = [UInt8](repeating: 255, count: sampleW * sampleH)
        guard let ctx = CGContext(
            data: &gray,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        func rowIsWhite(_ y: Int) -> Bool {
            let base = y * sampleW
            var white = 0
            for x in 0..<sampleW where gray[base + x] > 240 { white += 1 }
            return Double(white) / Double(sampleW) > 0.97
        }
        func colIsWhite(_ x: Int) -> Bool {
            var white = 0
            for y in 0..<sampleH where gray[y * sampleW + x] > 240 { white += 1 }
            return Double(white) / Double(sampleH) > 0.97
        }

        var top = 0
        while top < sampleH / 4 && rowIsWhite(top) { top += 1 }
        var bottom = sampleH - 1
        while bottom > (sampleH * 3) / 4 && rowIsWhite(bottom) { bottom -= 1 }
        var left = 0
        while left < sampleW / 4 && colIsWhite(left) { left += 1 }
        var right = sampleW - 1
        while right > (sampleW * 3) / 4 && colIsWhite(right) { right -= 1 }

        let cropRect = CGRect(
            x: CGFloat(left) / CGFloat(sampleW) * CGFloat(cg.width),
            y: CGFloat(top) / CGFloat(sampleH) * CGFloat(cg.height),
            width: CGFloat(max(1, right - left + 1)) / CGFloat(sampleW) * CGFloat(cg.width),
            height: CGFloat(max(1, bottom - top + 1)) / CGFloat(sampleH) * CGFloat(cg.height)
        )
        guard cropRect.width >= CGFloat(cg.width) * 0.6,
              cropRect.height >= CGFloat(cg.height) * 0.6,
              let cropped = cg.cropping(to: cropRect.integral) else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Hands-Free TrueDepth Gaze & Head-Tilt Scroll Controller (ARKit)

@MainActor
@Observable
final class GazeScrollController: NSObject, ARSessionDelegate {
    static var isSupportedOnDevice: Bool {
        ARFaceTrackingConfiguration.isSupported
    }

    private(set) var isRunning = false
    private(set) var isAttentive = true
    var onAttentionChanged: ((Bool) -> Void)?
    var onSpeedNudge: ((Double) -> Void)?

    @ObservationIgnored private var arSession: ARSession?
    @ObservationIgnored private var eyesClosedSince: TimeInterval?
    @ObservationIgnored private var lastNudgeTime: TimeInterval = 0

    func start() {
        guard Self.isSupportedOnDevice, !isRunning else { return }
        let session = ARSession()
        session.delegate = self
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = false
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        self.arSession = session
        self.isRunning = true
        self.isAttentive = true
        self.eyesClosedSince = nil
    }

    func stop() {
        arSession?.pause()
        arSession?.delegate = nil
        arSession = nil
        isRunning = false
        eyesClosedSince = nil
    }

    nonisolated func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let face = anchors.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        let leftBlink = face.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0
        let rightBlink = face.blendShapes[.eyeBlinkRight]?.floatValue ?? 0
        let eyesClosed = leftBlink > 0.68 && rightBlink > 0.68

        let lookAway = abs(face.lookAtPoint.x) > 0.28 || abs(face.lookAtPoint.y) > 0.34
        let pitch = atan2(face.transform.columns.2.y, face.transform.columns.2.z)
        let now = ProcessInfo.processInfo.systemUptime

        Task { @MainActor [weak self] in
            guard let self, self.isRunning else { return }

            if eyesClosed || lookAway {
                if let since = self.eyesClosedSince {
                    if (now - since) >= 1.2 && self.isAttentive {
                        self.isAttentive = false
                        self.onAttentionChanged?(false)
                    }
                } else {
                    self.eyesClosedSince = now
                }
            } else {
                self.eyesClosedSince = nil
                if !self.isAttentive {
                    self.isAttentive = true
                    self.onAttentionChanged?(true)
                }
            }

            // Head-pitch tilt gently nudges auto-scroll speed (with 1.4s cooldown)
            if self.isAttentive, (now - self.lastNudgeTime) >= 1.4 {
                if pitch < -0.22 {
                    self.lastNudgeTime = now
                    self.onSpeedNudge?(0.25)
                } else if pitch > 0.24 {
                    self.lastNudgeTime = now
                    self.onSpeedNudge?(-0.25)
                }
            }
        }
    }
}
