import AVFoundation
import CoreImage
import CoreVideo
import Metal
import MetalKit
import Observation
import SwiftUI
import UIKit

enum KomaUpscalerMode: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case fast = "Fast (CAS)"
    case quality = "Quality (Anime4K)"

    var id: String { rawValue }

    var shaderModeIndex: Int32 {
        switch self {
        case .off: return 0
        case .fast: return 1
        case .quality: return 2
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .fast: return "Fast"
        case .quality: return "Anime4K"
        }
    }
}

struct AmbientEdgeColors: Equatable, Sendable {
    var top: Color
    var bottom: Color
    var left: Color
    var right: Color
    var tint: Color

    static let neutral = AmbientEdgeColors(
        top: Color.black,
        bottom: Color.black,
        left: Color.black,
        right: Color.black,
        tint: Color.white.opacity(0.08)
    )
}

private struct KomaShaderUniformsSwift {
    var mode: Int32
    var splitCompare: Int32
    var splitPosition: Float
    var videoAspect: Float
    var viewAspect: Float
    var fillMode: Int32
    var pad0: Float = 0
    var pad1: Float = 0
}

@MainActor
@Observable
final class KomaMetalVideoEngine {
    static let sharedDefaultsModeKey = "koma_metal_upscaler_mode"
    static let sharedDefaultsAmbientKey = "koma_ambient_glow_enabled"

    var upscalerMode: KomaUpscalerMode {
        didSet {
            UserDefaults.standard.set(upscalerMode.rawValue, forKey: Self.sharedDefaultsModeKey)
            if upscalerMode == .off {
                splitScreenCompare = false
            }
        }
    }

    var ambientGlowEnabled: Bool {
        didSet {
            UserDefaults.standard.set(ambientGlowEnabled, forKey: Self.sharedDefaultsAmbientKey)
            if !ambientGlowEnabled {
                ambientColors = .neutral
            }
        }
    }

    var splitScreenCompare: Bool = false
    var splitPosition: CGFloat = 0.5
    var useFillGravity: Bool = false

    private(set) var ambientColors: AmbientEdgeColors = .neutral
    private(set) var hasExtractedPixelBuffer: Bool = false
    private(set) var didFallbackToAVPlayerLayer: Bool = false

    @ObservationIgnored private weak var attachedItem: AVPlayerItem?
    @ObservationIgnored private(set) var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var latestPixelBuffer: CVPixelBuffer?
    @ObservationIgnored private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    @ObservationIgnored private var smoothedRGB: [SIMD3<Float>] = Array(repeating: SIMD3<Float>(0, 0, 0), count: 4)

    var shouldRenderWithMetal: Bool {
        (upscalerMode != .off || ambientGlowEnabled || ImpactHapticsEngine.shared.intensity != .off)
            && !didFallbackToAVPlayerLayer
            && MTLCreateSystemDefaultDevice() != nil
    }

    init() {
        let savedRaw = UserDefaults.standard.string(forKey: Self.sharedDefaultsModeKey) ?? KomaUpscalerMode.off.rawValue
        self.upscalerMode = KomaUpscalerMode(rawValue: savedRaw) ?? .off
        self.ambientGlowEnabled = UserDefaults.standard.bool(forKey: Self.sharedDefaultsAmbientKey)
    }

    func reloadPreferencesFromDefaults() {
        let savedRaw = UserDefaults.standard.string(forKey: Self.sharedDefaultsModeKey) ?? KomaUpscalerMode.off.rawValue
        let parsed = KomaUpscalerMode(rawValue: savedRaw) ?? .off
        if upscalerMode != parsed {
            upscalerMode = parsed
        }
        let savedAmbient = UserDefaults.standard.bool(forKey: Self.sharedDefaultsAmbientKey)
        if ambientGlowEnabled != savedAmbient {
            ambientGlowEnabled = savedAmbient
        }
    }

    func attach(to playerItem: AVPlayerItem) {
        if attachedItem === playerItem, videoOutput != nil { return }
        detach()

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        output.suppressesPlayerRendering = false
        playerItem.add(output)
        self.attachedItem = playerItem
        self.videoOutput = output
        self.hasExtractedPixelBuffer = false
        self.didFallbackToAVPlayerLayer = false
        self.latestPixelBuffer = nil
    }

    func detach() {
        if let item = attachedItem, let out = videoOutput {
            item.remove(out)
        }
        attachedItem = nil
        videoOutput = nil
        latestPixelBuffer = nil
        hasExtractedPixelBuffer = false
        didFallbackToAVPlayerLayer = false
        ambientColors = .neutral
    }

    func recordExtractedPixelBuffer(_ buffer: CVPixelBuffer) {
        latestPixelBuffer = buffer
        if !hasExtractedPixelBuffer {
            hasExtractedPixelBuffer = true
        }
        if didFallbackToAVPlayerLayer {
            didFallbackToAVPlayerLayer = false
        }
    }

    func markFallbackToAVPlayerLayer() {
        guard !didFallbackToAVPlayerLayer else { return }
        didFallbackToAVPlayerLayer = true
    }

    func updateAmbientRGB(_ rawEdges: [SIMD3<Float>]) {
        guard rawEdges.count == 4 else { return }
        ImpactHapticsEngine.shared.processVisualEdges(rawEdges)
        guard ambientGlowEnabled else { return }
        let alpha: Float = 0.14
        for i in 0..<4 {
            smoothedRGB[i] = smoothedRGB[i] * (1.0 - alpha) + rawEdges[i] * alpha
        }
        let top = Color(red: Double(smoothedRGB[0].x), green: Double(smoothedRGB[0].y), blue: Double(smoothedRGB[0].z))
        let bottom = Color(red: Double(smoothedRGB[1].x), green: Double(smoothedRGB[1].y), blue: Double(smoothedRGB[1].z))
        let left = Color(red: Double(smoothedRGB[2].x), green: Double(smoothedRGB[2].y), blue: Double(smoothedRGB[2].z))
        let right = Color(red: Double(smoothedRGB[3].x), green: Double(smoothedRGB[3].y), blue: Double(smoothedRGB[3].z))
        let avg = (smoothedRGB[0] + smoothedRGB[1] + smoothedRGB[2] + smoothedRGB[3]) * 0.25
        let tint = Color(red: Double(avg.x), green: Double(avg.y), blue: Double(avg.z))
        ambientColors = AmbientEdgeColors(top: top, bottom: bottom, left: left, right: right, tint: tint)
    }

    /// Captures the current clean video frame (free of player HUD), optionally burning in active SwiftUI subtitle text.
    func captureCleanFrameImage(subtitleText: String?, player: AVPlayer?) -> UIImage? {
        var baseImage: UIImage? = nil

        if let out = videoOutput, let item = attachedItem {
            let itemTime = item.currentTime()
            if itemTime.isValid, let pb = out.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                latestPixelBuffer = pb
            }
        }

        if let pb = latestPixelBuffer {
            let ciImg = CIImage(cvPixelBuffer: pb)
            if let cgImg = ciContext.createCGImage(ciImg, from: ciImg.extent) {
                baseImage = UIImage(cgImage: cgImg)
            }
        }

        if baseImage == nil, let player, let item = player.currentItem {
            let generator = AVAssetImageGenerator(asset: item.asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: item.currentTime(), actualTime: nil) {
                baseImage = UIImage(cgImage: cgImg)
            }
        }

        guard let cleanFrame = baseImage else { return nil }
        guard let subtitle = subtitleText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !subtitle.isEmpty else {
            return cleanFrame
        }

        return compositeSubtitle(subtitle, onto: cleanFrame)
    }

    private func compositeSubtitle(_ text: String, onto image: UIImage) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))

            let fontSize = max(18, min(size.height * 0.048, 52))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = 4

            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.92)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = CGSize(width: 0, height: 2)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: UIColor.white,
                .strokeColor: UIColor.black,
                .strokeWidth: -3.0,
                .paragraphStyle: paragraph,
                .shadow: shadow
            ]

            let horizontalPadding = size.width * 0.08
            let maxWidth = size.width - horizontalPadding * 2
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textRect = attrStr.boundingRect(
                with: CGSize(width: maxWidth, height: size.height * 0.35),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

            let bottomMargin = size.height * 0.06
            let drawRect = CGRect(
                x: horizontalPadding,
                y: size.height - textRect.height - bottomMargin,
                width: maxWidth,
                height: textRect.height + 8
            )
            attrStr.draw(in: drawRect)
        }
    }
}

// MARK: - MTKView Video Renderer

struct KomaMetalVideoView: UIViewRepresentable {
    let player: AVPlayer
    let engine: KomaMetalVideoEngine
    let upscalerMode: KomaUpscalerMode
    let splitScreenCompare: Bool
    let splitPosition: CGFloat
    let ambientGlowEnabled: Bool
    let useFillGravity: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = context.coordinator.device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.backgroundColor = .black
        view.delegate = context.coordinator
        context.coordinator.updateState(
            player: player,
            mode: upscalerMode,
            splitCompare: splitScreenCompare,
            splitPosition: splitPosition,
            ambientGlowEnabled: ambientGlowEnabled,
            useFillGravity: useFillGravity
        )
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.updateState(
            player: player,
            mode: upscalerMode,
            splitCompare: splitScreenCompare,
            splitPosition: splitPosition,
            ambientGlowEnabled: ambientGlowEnabled,
            useFillGravity: useFillGravity
        )
        let active = engine.shouldRenderWithMetal
        if uiView.isPaused == active {
            uiView.isPaused = !active
        }
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        uiView.isPaused = true
        uiView.delegate = nil
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let device: MTLDevice?
        private let commandQueue: MTLCommandQueue?
        private let renderPipeline: MTLRenderPipelineState?
        private let ambientComputePipeline: MTLComputePipelineState?
        private let ambientBuffer: MTLBuffer?
        private var textureCache: CVMetalTextureCache?

        private weak var engine: KomaMetalVideoEngine?
        private weak var player: AVPlayer?
        private var mode: KomaUpscalerMode = .off
        private var splitCompare: Bool = false
        private var splitPosition: Float = 0.5
        private var ambientGlowEnabled: Bool = false
        private var useFillGravity: Bool = false

        private var cachedPixelBuffer: CVPixelBuffer?
        private var lastAmbientDispatchTime: CFTimeInterval = 0
        private var missingBufferStartTime: CFTimeInterval?

        init(engine: KomaMetalVideoEngine) {
            self.engine = engine
            let dev = MTLCreateSystemDefaultDevice()
            self.device = dev
            self.commandQueue = dev?.makeCommandQueue()

            if let dev {
                var cache: CVMetalTextureCache?
                CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &cache)
                self.textureCache = cache
                self.ambientBuffer = dev.makeBuffer(
                    length: MemoryLayout<SIMD4<Float>>.stride * 4,
                    options: .storageModeShared
                )

                if let library = dev.makeDefaultLibrary(),
                   let vertexFn = library.makeFunction(name: "komaVideoVertex"),
                   let fragmentFn = library.makeFunction(name: "komaAnime4KFragment") {
                    let desc = MTLRenderPipelineDescriptor()
                    desc.vertexFunction = vertexFn
                    desc.fragmentFunction = fragmentFn
                    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
                    self.renderPipeline = try? dev.makeRenderPipelineState(descriptor: desc)
                    if let kernelFn = library.makeFunction(name: "komaAmbientEdgeKernel") {
                        self.ambientComputePipeline = try? dev.makeComputePipelineState(function: kernelFn)
                    } else {
                        self.ambientComputePipeline = nil
                    }
                } else {
                    self.renderPipeline = nil
                    self.ambientComputePipeline = nil
                }
            } else {
                self.renderPipeline = nil
                self.ambientComputePipeline = nil
                self.ambientBuffer = nil
            }
            super.init()
        }

        func updateState(
            player: AVPlayer,
            mode: KomaUpscalerMode,
            splitCompare: Bool,
            splitPosition: CGFloat,
            ambientGlowEnabled: Bool,
            useFillGravity: Bool
        ) {
            self.player = player
            self.mode = mode
            self.splitCompare = splitCompare
            self.splitPosition = Float(min(max(splitPosition, 0.05), 0.95))
            self.ambientGlowEnabled = ambientGlowEnabled
            self.useFillGravity = useFillGravity
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let engine,
                  let player,
                  let commandQueue,
                  let renderPipeline,
                  let textureCache else {
                return
            }

            if let currentItem = player.currentItem, engine.videoOutput == nil {
                Task { @MainActor in
                    engine.attach(to: currentItem)
                }
                return
            }

            if let output = engine.videoOutput, let item = player.currentItem {
                let itemTime = item.currentTime()
                if itemTime.isValid && output.hasNewPixelBuffer(forItemTime: itemTime),
                   let pb = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                    cachedPixelBuffer = pb
                    missingBufferStartTime = nil
                    Task { @MainActor in
                        engine.recordExtractedPixelBuffer(pb)
                    }
                } else if cachedPixelBuffer == nil && player.rate > 0 && item.status == .readyToPlay {
                    let now = CACurrentMediaTime()
                    if let started = missingBufferStartTime {
                        if now - started > 2.2 {
                            Task { @MainActor in
                                engine.markFallbackToAVPlayerLayer()
                            }
                            return
                        }
                    } else {
                        missingBufferStartTime = now
                    }
                }
            }

            guard let pb = cachedPixelBuffer else { return }

            let width = CVPixelBufferGetWidth(pb)
            let height = CVPixelBufferGetHeight(pb)
            guard width > 0, height > 0 else { return }

            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault,
                textureCache,
                pb,
                nil,
                .bgra8Unorm,
                width,
                height,
                0,
                &cvTex
            )
            guard status == kCVReturnSuccess,
                  let cvTex,
                  let inputTex = CVMetalTextureGetTexture(cvTex),
                  let drawable = view.currentDrawable,
                  let rpd = view.currentRenderPassDescriptor,
                  let cmdBuffer = commandQueue.makeCommandBuffer() else {
                return
            }

            let viewWidth = max(Float(view.drawableSize.width), 1)
            let viewHeight = max(Float(view.drawableSize.height), 1)
            var uniforms = KomaShaderUniformsSwift(
                mode: mode.shaderModeIndex,
                splitCompare: (splitCompare && mode != .off) ? 1 : 0,
                splitPosition: splitPosition,
                videoAspect: Float(width) / Float(height),
                viewAspect: viewWidth / viewHeight,
                fillMode: useFillGravity ? 1 : 0
            )

            if let enc = cmdBuffer.makeRenderCommandEncoder(descriptor: rpd) {
                enc.setRenderPipelineState(renderPipeline)
                enc.setVertexBytes(&uniforms, length: MemoryLayout<KomaShaderUniformsSwift>.stride, index: 0)
                enc.setFragmentTexture(inputTex, index: 0)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<KomaShaderUniformsSwift>.stride, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc.endEncoding()
            }

            // Encode lightweight 4-thread edge downsample at ~16Hz for Ambient Glow & 4D Impact Haptics
            let now = CACurrentMediaTime()
            var didEncodeAmbient = false
            let needsEdgeSampling = ambientGlowEnabled || (UserDefaults.standard.string(forKey: "koma_4d_haptics_intensity") ?? "Off") != "Off"
            if needsEdgeSampling,
               (now - lastAmbientDispatchTime) >= 0.06,
               let computePipeline = ambientComputePipeline,
               let ambientBuffer {
                lastAmbientDispatchTime = now
                if let cEnc = cmdBuffer.makeComputeCommandEncoder() {
                    cEnc.setComputePipelineState(computePipeline)
                    cEnc.setTexture(inputTex, index: 0)
                    cEnc.setBuffer(ambientBuffer, offset: 0, index: 0)
                    cEnc.dispatchThreads(MTLSize(width: 4, height: 1, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: 4, height: 1, depth: 1))
                    cEnc.endEncoding()
                    didEncodeAmbient = true
                }
            }

            if didEncodeAmbient, let ambientBuffer {
                cmdBuffer.addCompletedHandler { [weak engine] _ in
                    let ptr = ambientBuffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: 4)
                    let edges = (0..<4).map { idx in
                        SIMD3<Float>(ptr[idx].x, ptr[idx].y, ptr[idx].z)
                    }
                    Task { @MainActor [weak engine] in
                        engine?.updateAmbientRGB(edges)
                    }
                }
            }

            cmdBuffer.present(drawable)
            cmdBuffer.commit()
        }
    }
}
