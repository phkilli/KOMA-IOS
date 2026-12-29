import Foundation
import Network
import Observation
import UIKit

// MARK: - Models

enum SyncMediaKind: String, Codable, Sendable {
    case anime
    case manga
}

enum WatchPartyRole: String, Sendable {
    case none
    case host
    case guest
}

struct DiscoveredSyncPeer: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let endpoint: NWEndpoint

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: DiscoveredSyncPeer, rhs: DiscoveredSyncPeer) -> Bool {
        lhs.id == rhs.id
    }
}

struct WatchPartyStatePayload: Codable, Hashable, Sendable {
    let anilistId: Int?
    let title: String
    let episodeNumber: Int
    let isDub: Bool
    let isPlaying: Bool
    let timestampSeconds: Double
    let playbackRate: Float
    let sentAtUnixMs: Double
    let streamURL: String?
    let providerId: String?
}

struct DeviceHandoffPayload: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let kind: SyncMediaKind
    let senderName: String
    let anilistId: Int?
    let title: String
    let coverURL: String?
    let episodeNumber: Int?
    let chapterNumber: Double?
    let timestampSeconds: Double?
    let pageIndex: Int?
    let isDub: Bool
    let sourceURL: String?
    let providerId: String?
}

private enum SyncWireEnvelope: Codable, Sendable {
    case watchPartySync(WatchPartyStatePayload)
    case reaction(emoji: String, sender: String)
    case ping(sentAtUnixMs: Double)
    case pong(originalSentAtUnixMs: Double)
    case handoff(DeviceHandoffPayload)
}

// MARK: - Zero-Server LAN Watch Party & Instant Device Handoff (Network.framework)

@MainActor
@Observable
final class LocalSyncService {
    static let shared = LocalSyncService()
    static let bonjourServiceType = "_komasync._tcp"

    private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    private(set) var connectedPeerNames: [String] = []
    private(set) var watchPartyRole: WatchPartyRole = .none
    private(set) var estimatedRTTMs: Int = 0
    private(set) var statusBanner: String? = nil
    var incomingHandoff: DeviceHandoffPayload? = nil

    @ObservationIgnored var onWatchPartyStateReceived: ((WatchPartyStatePayload, Double) -> Void)?
    @ObservationIgnored var onWatchPartyReactionReceived: ((String, String) -> Void)?

    @ObservationIgnored private let queue = DispatchQueue(label: "com.koma.localsync", qos: .userInitiated)
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var activeConnections: [UUID: (conn: NWConnection, peerName: String)] = [:]
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var localServiceName: String

    private init() {
        let baseName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(UUID().uuidString.prefix(4))
        self.localServiceName = baseName.isEmpty ? "Koma-\(suffix)" : "\(baseName) (\(suffix))"
        startPassiveListener()
    }

    var localDisplayName: String {
        UIDevice.current.name
    }

    private static func makePeerParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        return params
    }

    // MARK: - Passive Bonjour Listener (Always Ready for Handoff & Watch Party)

    func startPassiveListener() {
        guard listener == nil else { return }
        let params = Self.makePeerParameters()
        guard let nwListener = try? NWListener(using: params) else { return }
        nwListener.service = NWListener.Service(name: localServiceName, type: Self.bonjourServiceType)

        nwListener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor [weak self] in
                    self?.listener?.cancel()
                    self?.listener = nil
                }
            }
        }

        nwListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.acceptIncomingConnection(connection)
            }
        }

        self.listener = nwListener
        nwListener.start(queue: queue)
    }

    // MARK: - Peer Discovery (NWBrowser)

    func startBrowsing() {
        startPassiveListener()
        stopBrowsing()

        let params = Self.makePeerParameters()
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.bonjourServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: params)

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let selfName = self.localServiceName
            let mapped: [DiscoveredSyncPeer] = results.compactMap { result in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                guard name != selfName else { return nil }
                return DiscoveredSyncPeer(id: name, name: name, endpoint: result.endpoint)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

            Task { @MainActor [weak self] in
                self?.discoveredPeers = mapped
            }
        }

        self.browser = nwBrowser
        nwBrowser.start(queue: queue)
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
    }

    // MARK: - Watch Party Controls

    func startHostingWatchParty() {
        startPassiveListener()
        startBrowsing()
        watchPartyRole = .host
        statusBanner = "Hosting Watch Party as \(localDisplayName)"
        startPingLoop()
    }

    func joinWatchParty(peer: DiscoveredSyncPeer) {
        startPassiveListener()
        watchPartyRole = .guest
        statusBanner = "Connecting to \(peer.name)..."
        let conn = NWConnection(to: peer.endpoint, using: Self.makePeerParameters())
        registerConnection(conn, peerName: peer.name)
        startPingLoop()
    }

    func leaveWatchParty() {
        pingTask?.cancel()
        pingTask = nil
        for (_, entry) in activeConnections {
            entry.conn.cancel()
        }
        activeConnections.removeAll()
        connectedPeerNames = []
        watchPartyRole = .none
        estimatedRTTMs = 0
        statusBanner = nil
    }

    func broadcastWatchPartyState(_ payload: WatchPartyStatePayload) {
        guard watchPartyRole != .none, !activeConnections.isEmpty else { return }
        sendToAll(.watchPartySync(payload))
    }

    func sendReaction(_ emoji: String) {
        guard !activeConnections.isEmpty else { return }
        sendToAll(.reaction(emoji: emoji, sender: localDisplayName))
    }

    // MARK: - Instant Device Handoff

    func sendHandoff(_ payload: DeviceHandoffPayload, to peer: DiscoveredSyncPeer) {
        let conn = NWConnection(to: peer.endpoint, using: Self.makePeerParameters())
        let id = UUID()
        let encoded = Self.encodeFrame(.handoff(payload))

        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let encoded {
                    conn.send(content: encoded, completion: .contentProcessed { _ in
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
                            conn.cancel()
                        }
                    })
                } else {
                    conn.cancel()
                }
            case .failed, .cancelled:
                conn.cancel()
            default:
                break
            }
        }
        _ = id
        conn.start(queue: queue)
    }

    // MARK: - Connection Lifecycle & Framing

    private func acceptIncomingConnection(_ connection: NWConnection) {
        let peerLabel = "Nearby Device"
        registerConnection(connection, peerName: peerLabel)
    }

    private func registerConnection(_ connection: NWConnection, peerName: String) {
        let connId = UUID()
        activeConnections[connId] = (connection, peerName)

        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    self.refreshConnectedPeerNames()
                    if self.watchPartyRole == .guest {
                        self.statusBanner = "Joined \(peerName)"
                    }
                    self.receiveNextFrame(on: connection, connId: connId)
                case .failed, .cancelled:
                    self.activeConnections.removeValue(forKey: connId)
                    self.refreshConnectedPeerNames()
                default:
                    break
                }
            }
        }

        connection.start(queue: queue)
    }

    private func refreshConnectedPeerNames() {
        connectedPeerNames = activeConnections.values.map(\.peerName)
    }

    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled, self.watchPartyRole != .none else { break }
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                self.sendToAll(.ping(sentAtUnixMs: nowMs))
            }
        }
    }

    private func sendToAll(_ envelope: SyncWireEnvelope) {
        guard let frame = Self.encodeFrame(envelope) else { return }
        for (_, entry) in activeConnections {
            entry.conn.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    private func sendSingle(_ envelope: SyncWireEnvelope, on connection: NWConnection) {
        guard let frame = Self.encodeFrame(envelope) else { return }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    private static func encodeFrame(_ envelope: SyncWireEnvelope) -> Data? {
        guard let json = try? JSONEncoder().encode(envelope) else { return nil }
        var length = UInt32(json.count).bigEndian
        var frame = Data(capacity: 4 + json.count)
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(json)
        return frame
    }

    private func receiveNextFrame(on connection: NWConnection, connId: UUID) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] headerData, _, isComplete, error in
            guard let self, error == nil, let headerData, headerData.count == 4 else {
                if isComplete || error != nil {
                    Task { @MainActor [weak self] in
                        self?.activeConnections.removeValue(forKey: connId)
                        self?.refreshConnectedPeerNames()
                    }
                }
                return
            }

            let length = headerData.withUnsafeBytes { ptr -> UInt32 in
                ptr.load(as: UInt32.self).bigEndian
            }
            guard length > 0, length < 2_000_000 else {
                connection.cancel()
                return
            }

            connection.receive(minimumIncompleteLength: Int(length), maximumLength: Int(length)) { [weak self] bodyData, _, _, bodyErr in
                guard let self, bodyErr == nil, let bodyData else {
                    connection.cancel()
                    return
                }
                if let envelope = try? JSONDecoder().decode(SyncWireEnvelope.self, from: bodyData) {
                    Task { @MainActor [weak self] in
                        self?.handleEnvelope(envelope, from: connection)
                    }
                }
                Task { @MainActor [weak self] in
                    self?.receiveNextFrame(on: connection, connId: connId)
                }
            }
        }
    }

    private func handleEnvelope(_ envelope: SyncWireEnvelope, from connection: NWConnection) {
        switch envelope {
        case .ping(let sentAtUnixMs):
            sendSingle(.pong(originalSentAtUnixMs: sentAtUnixMs), on: connection)
        case .pong(let originalSentAtUnixMs):
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            let rttMs = max(0, min(2000, nowMs - originalSentAtUnixMs))
            estimatedRTTMs = Int(rttMs.rounded())
        case .watchPartySync(let payload):
            let halfTripSeconds = Double(estimatedRTTMs) / 2000.0
            onWatchPartyStateReceived?(payload, halfTripSeconds)
        case .reaction(let emoji, let sender):
            onWatchPartyReactionReceived?(emoji, sender)
        case .handoff(let payload):
            incomingHandoff = payload
        }
    }
}
