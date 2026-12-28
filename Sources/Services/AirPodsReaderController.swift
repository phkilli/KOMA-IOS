import AVFoundation
import CoreMotion
import Foundation
import MediaPlayer
import Observation

enum AirPodsControlMode: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case stemSqueeze = "Stem Squeeze"
    case headMotion = "Head Motion"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .off:
            return "Disabled"
        case .stemSqueeze:
            return "1× Play/Pause · 2× Faster · 3× Slower"
        case .headMotion:
            return "Quick nod toggles scroll (keeps music playing)"
        }
    }
}

@MainActor
@Observable
final class AirPodsReaderController {
    var onToggleAutoScroll: (() -> Void)?
    var onIncreaseSpeed: (() -> Void)?
    var onDecreaseSpeed: (() -> Void)?

    private(set) var activeMode: AirPodsControlMode = .off

    @ObservationIgnored private var silentPlayer: AVAudioPlayer?
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private let motionManager = CMHeadphoneMotionManager()
    @ObservationIgnored private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.koma.airpods.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    @ObservationIgnored private var baselinePitch: Double?
    @ObservationIgnored private var dipStartTime: TimeInterval?
    @ObservationIgnored private var lastNodTriggerTime: TimeInterval = 0

    var isHeadMotionAvailable: Bool {
        motionManager.isDeviceMotionAvailable
    }

    func activate(mode: AirPodsControlMode) {
        deactivate()
        activeMode = mode

        switch mode {
        case .off:
            break
        case .stemSqueeze:
            startStemSqueezeMode()
        case .headMotion:
            startHeadMotionMode()
        }
    }

    func deactivate() {
        stopStemSqueezeMode()
        stopHeadMotionMode()
        activeMode = .off
    }

    // MARK: - Stem Squeeze Mode (MPRemoteCommandCenter + Silent Loop)

    private func startStemSqueezeMode() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)

        let silentData = Self.makeSilentWAVData(durationSeconds: 1.0, sampleRate: 8_000)
        if let player = try? AVAudioPlayer(data: silentData, fileTypeHint: AVFileType.wav.rawValue) {
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()
            self.silentPlayer = player
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Koma Reader Auto-Scroll",
            MPMediaItemPropertyArtist: "AirPods Controls Active",
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]

        let center = MPRemoteCommandCenter.shared()
        let toggleTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onToggleAutoScroll?() }
            return .success
        }
        let playTarget = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onToggleAutoScroll?() }
            return .success
        }
        let pauseTarget = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onToggleAutoScroll?() }
            return .success
        }
        let nextTarget = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onIncreaseSpeed?() }
            return .success
        }
        let prevTarget = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onDecreaseSpeed?() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true

        commandTargets = [
            (center.togglePlayPauseCommand, toggleTarget),
            (center.playCommand, playTarget),
            (center.pauseCommand, pauseTarget),
            (center.nextTrackCommand, nextTarget),
            (center.previousTrackCommand, prevTarget)
        ]
    }

    private func stopStemSqueezeMode() {
        let hadPlayer = silentPlayer != nil
        silentPlayer?.stop()
        silentPlayer = nil

        if !commandTargets.isEmpty {
            for (cmd, target) in commandTargets {
                cmd.removeTarget(target)
            }
            commandTargets.removeAll()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }

        if hadPlayer {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private static func makeSilentWAVData(durationSeconds: Double, sampleRate: Int) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples = Int(durationSeconds * Double(sampleRate))
        let byteRate = UInt32(sampleRate * Int(channels) * Int(bitsPerSample / 8))
        let blockAlign = UInt16(channels * (bitsPerSample / 8))
        let dataSize = UInt32(numSamples * Int(blockAlign))
        let chunkSize = UInt32(36) + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ str: String) {
            data.append(contentsOf: str.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(chunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(channels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }

    // MARK: - Head Motion Mode (CMHeadphoneMotionManager)

    private func startHeadMotionMode() {
        guard motionManager.isDeviceMotionAvailable else { return }
        baselinePitch = nil
        dipStartTime = nil

        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let pitch = motion.attitude.pitch
            let now = ProcessInfo.processInfo.systemUptime

            Task { @MainActor [weak self] in
                guard let self, self.activeMode == .headMotion else { return }
                self.processHeadPitch(pitch, at: now)
            }
        }
    }

    private func processHeadPitch(_ pitch: Double, at now: TimeInterval) {
        if let base = baselinePitch {
            let delta = pitch - base
            // Detect deliberate quick nod down (pitch dip <= -0.25 rad) and return within 0.7s
            if dipStartTime == nil {
                if delta <= -0.25 && (now - lastNodTriggerTime) >= 1.5 {
                    dipStartTime = now
                } else {
                    baselinePitch = base * 0.92 + pitch * 0.08
                }
            } else if let started = dipStartTime {
                if now - started > 0.7 {
                    // Too slow — treat as normal posture shift
                    dipStartTime = nil
                    baselinePitch = pitch
                } else if delta >= -0.08 {
                    // Returned back up cleanly within 0.7s -> fire nod toggle
                    dipStartTime = nil
                    lastNodTriggerTime = now
                    baselinePitch = pitch
                    onToggleAutoScroll?()
                }
            }
        } else {
            baselinePitch = pitch
        }
    }

    private func stopHeadMotionMode() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        baselinePitch = nil
        dipStartTime = nil
    }
}
