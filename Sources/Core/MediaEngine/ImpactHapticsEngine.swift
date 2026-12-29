import Accelerate
import CoreHaptics
import Foundation
import Observation

enum ImpactHapticsIntensity: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case subtle = "Subtle"
    case cinema = "Cinema"

    var id: String { rawValue }

    var gain: Float {
        switch self {
        case .off: return 0
        case .subtle: return 0.55
        case .cinema: return 1.0
        }
    }

    var flashThreshold: Float {
        switch self {
        case .off: return 99
        case .subtle: return 0.24
        case .cinema: return 0.16
        }
    }
}

@MainActor
@Observable
final class ImpactHapticsEngine {
    static let shared = ImpactHapticsEngine()

    var intensity: ImpactHapticsIntensity {
        didSet {
            UserDefaults.standard.set(intensity.rawValue, forKey: "koma_4d_haptics_intensity")
            if intensity == .off {
                stopEngine()
            } else {
                prepareEngineIfSupported()
            }
        }
    }

    private(set) var isHardwareSupported: Bool

    @ObservationIgnored private var engine: CHHapticEngine?
    @ObservationIgnored private var previousLuma: Float?
    @ObservationIgnored private var lastTriggerTime: TimeInterval = 0

    private init() {
        let raw = UserDefaults.standard.string(forKey: "koma_4d_haptics_intensity") ?? ImpactHapticsIntensity.off.rawValue
        self.intensity = ImpactHapticsIntensity(rawValue: raw) ?? .off
        self.isHardwareSupported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    func prepareEngineIfSupported() {
        guard isHardwareSupported, intensity != .off, engine == nil else { return }
        do {
            let hapticEngine = try CHHapticEngine()
            hapticEngine.resetHandler = { [weak self] in
                Task { @MainActor [weak self] in
                    try? self?.engine?.start()
                }
            }
            try hapticEngine.start()
            self.engine = hapticEngine
        } catch {
            self.engine = nil
        }
    }

    func stopEngine() {
        engine?.stop(completionHandler: nil)
        engine = nil
        previousLuma = nil
    }

    /// Analyze frame edge luminance/motion deltas from KomaMetalVideoEngine (works seamlessly on HLS streams).
    func processVisualEdges(_ edges: [SIMD3<Float>]) {
        guard isHardwareSupported, intensity != .off, !edges.isEmpty else { return }
        let lumaValues: [Float] = edges.map { $0.x * 0.299 + $0.y * 0.587 + $0.z * 0.114 }
        var meanLuma: Float = 0
        vDSP_meanv(lumaValues, 1, &meanLuma, vDSP_Length(lumaValues.count))

        defer { previousLuma = meanLuma }
        guard let prev = previousLuma else { return }

        let delta = abs(meanLuma - prev)
        let now = ProcessInfo.processInfo.systemUptime
        guard delta >= intensity.flashThreshold, (now - lastTriggerTime) >= 0.35 else { return }
        lastTriggerTime = now

        let strength = min(max((delta / 0.45) * intensity.gain, 0.25), 1.0)
        let sharpness: Float = meanLuma > prev ? 0.78 : 0.35
        playTransientPulse(intensity: strength, sharpness: sharpness)
    }

    /// Analyze PCM audio samples via Accelerate vDSP RMS intensity envelope (for local/direct playback).
    func processAudioSamples(_ samples: [Float]) {
        guard isHardwareSupported, intensity != .off, !samples.isEmpty else { return }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        let now = ProcessInfo.processInfo.systemUptime
        let threshold: Float = intensity == .cinema ? 0.32 : 0.45
        guard rms >= threshold, (now - lastTriggerTime) >= 0.32 else { return }
        lastTriggerTime = now
        let strength = min(max(rms * 1.4 * intensity.gain, 0.3), 1.0)
        playTransientPulse(intensity: strength, sharpness: 0.42)
    }

    private func playTransientPulse(intensity: Float, sharpness: Float) {
        if engine == nil { prepareEngineIfSupported() }
        guard let engine else { return }
        let pIntensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity)
        let pSharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [pIntensity, pSharpness], relativeTime: 0)
        if let pattern = try? CHHapticPattern(events: [event], parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
    }
}
