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

struct WatchPartyHostAnnouncement: Codable, Hashable, Identifiable, Sendable {
    var id: String { "\(hostName)-\(roomPIN)" }
    let hostName: String
    let roomPIN: String
    let anilistId: Int?
    let title: String
    let episodeNumber: Int
    let isDub: Bool
    let timestampSeconds: Double
    let streamURL: String?
    let providerId: String?
    let listenPort: UInt16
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

struct LANProfileSyncPayload: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let senderName: String
    let backupDataBase64: String
    let sentAt: Date
}

private enum SyncWireEnvelope: Codable, Sendable {
    case watchPartySync(WatchPartyStatePayload)
    case hostAnnouncement(WatchPartyHostAnnouncement)
    case joinWithPIN(pin: String, guestName: String)
    case reaction(emoji: String, sender: String)
    case ping(sentAtUnixMs: Double)
    case pong(originalSentAtUnixMs: Double)
    case handoff(DeviceHandoffPayload)
    case profileSync(LANProfileSyncPayload)
}

// MARK: - Zero-Server Global LAN Watch Party, Strict-Router PIN Fallback & 1-Tap LAN Profile Sync

@MainActor
@Observable
final class LocalSyncService {
    static let shared = LocalSyncService()
    static let bonjourServiceType = "_komasync._tcp"

    var foregroundDiscoveryEnabled: Bool {
        didSet {
            UserDefaults.standard.set(foregroundDiscoveryEnabled, forKey: "koma_lan_fg_discovery")
            if foregroundDiscoveryEnabled {
                startPassiveListener()
                startBrowsing()
            } else if watchPartyRole == .none {
                stopBrowsing()
            }
        }
    }

    var customDeviceName: String {
        didSet {
            UserDefaults.standard.set(customDeviceName, forKey: "koma_lan_device_name")
        }
    }

    var autoAcceptHandoff: Bool {
        didSet { UserDefaults.standard.set(autoAcceptHandoff, forKey: "koma_lan_auto_accept_handoff") }
    }

    private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    private(set) var connectedPeerNames: [String] = []
    private(set) var watchPartyRole: WatchPartyRole = .none
    private(set) var activeRoomPIN: String = ""
    private(set) var activeListenerPort: UInt16 = 0
    private(set) var estimatedRTTMs: Int = 0
    private(set) var statusBanner: String? = nil

    var incomingHostAnnouncement: WatchPartyHostAnnouncement? = nil
    var incomingHandoff: DeviceHandoffPayload? = nil
    var incomingProfileSync: LANProfileSyncPayload? = nil

    @ObservationIgnored var onWatchPartyStateReceived: ((WatchPartyStatePayload, Double) -> Void)?
    @ObservationIgnored var onWatchPartyReactionReceived: ((String, String) -> Void)?
    @ObservationIgnored private var currentHostedState: WatchPartyStatePayload?

    @ObservationIgnored private let queue = DispatchQueue(label: "com.koma.localsync", qos: .userInitiated)
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var activeConnections: [UUID: (conn: NWConnection, peerName: String)] = [:]
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var localServiceName: String

    private init() {
        let d = UserDefaults.standard
        if d.object(forKey: "koma_lan_fg_discovery") == nil {
            self.foregroundDiscoveryEnabled = true
        } else {
            self.foregroundDiscoveryEnabled = d.bool(forKey: "koma_lan_fg_discovery")
        }
        self.customDeviceName = d.string(forKey: "koma_lan_device_name") ?? ""
        self.autoAcceptHandoff = d.bool(forKey: "koma_lan_auto_accept_handoff")

        let baseName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(UUID().uuidString.prefix(4))
        self.localServiceName = baseName.isEmpty ? "Koma-\(suffix)" : "\(baseName) (\(suffix))"

        startPassiveListener()
        if foregroundDiscoveryEnabled {
            startBrowsing()
        }
    }

    var localDisplayName: String {
        let custom = customDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? UIDevice.current.name : custom
    }

    var localIPv4Address: String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let addr = current.pointee.ifa_addr.pointee
            if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
               addr.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                if name == "en0" || name == "en1" || address == nil {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(current.pointee.ifa_addr, socklen_t(addr.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        address = String(cString: hostname)
                        if name == "en0" { break }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return address
    }

    var hasLiveNearbyHost: Bool {
        incomingHostAnnouncement != nil || !discoveredPeers.isEmpty
    }

    private static func makePeerParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        return params
    }

    // MARK: - Passive Bonjour Listener

    func startPassiveListener() {
        guard listener == nil else { return }
        let params = Self.makePeerParameters()
        guard let nwListener = try? NWListener(using: params) else { return }
        nwListener.service = NWListener.Service(name: localServiceName, type: Self.bonjourServiceType)

        nwListener.stateUpdateHandler = { [weak self, weak nwListener] state in
            switch state {
            case .ready:
                let assignedPort = nwListener?.port?.rawValue ?? 0
                Task { @MainActor [weak self] in
                    self?.activeListenerPort = assignedPort
                }
            case .failed:
                Task { @MainActor [weak self] in
                    self?.listener?.cancel()
                    self?.listener = nil
                    self?.activeListenerPort = 0
                }
            default:
                break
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

    // MARK: - Always-Ready Foreground Peer Discovery

    func startBrowsing() {
        startPassiveListener()
        stopBrowsing()

        let params = Self.makePeerParameters()
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.bonjourServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: params)

        let selfName = localServiceName
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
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

    // MARK: - Watch Party Hosting, Peer Joining & Strict-Router Manual IP + 4-Digit PIN Fallback

    func startHostingWatchParty(initialState: WatchPartyStatePayload? = nil) {
        startPassiveListener()
        startBrowsing()
        watchPartyRole = .host
        activeRoomPIN = String(format: "%04d", Int.random(in: 1000...9999))
        currentHostedState = initialState
        statusBanner = "Hosting Party · PIN \(activeRoomPIN)"
        startPingLoop()

        if let initialState {
            announceHostToDiscoveredPeers(state: initialState)
        }
    }

    func announceHostToDiscoveredPeers(state: WatchPartyStatePayload) {
        currentHostedState = state
        guard watchPartyRole == .host else { return }
        let announcement = WatchPartyHostAnnouncement(
            hostName: localDisplayName,
            roomPIN: activeRoomPIN,
            anilistId: state.anilistId,
            title: state.title,
            episodeNumber: state.episodeNumber,
            isDub: state.isDub,
            timestampSeconds: state.timestampSeconds,
            streamURL: state.streamURL,
            providerId: state.providerId,
            listenPort: activeListenerPort
        )
        sendToAll(.hostAnnouncement(announcement))
        for peer in discoveredPeers {
            sendTransient(.hostAnnouncement(announcement), to: peer.endpoint)
        }
    }

    func joinWatchParty(peer: DiscoveredSyncPeer, pin: String = "") {
        startPassiveListener()
        watchPartyRole = .guest
        statusBanner = "Connecting to \(peer.name)..."
        let conn = NWConnection(to: peer.endpoint, using: Self.makePeerParameters())
        registerConnection(conn, peerName: peer.name, initialPIN: pin)
        startPingLoop()
    }

    /// Fallback for strict dorm / shared Wi-Fi routers that block Bonjour multicast.
    func joinWatchPartyManually(hostIP: String, port: UInt16, pin: String) -> Bool {
        let cleanIP = hostIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIP.isEmpty, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            return false
        }
        startPassiveListener()
        watchPartyRole = .guest
        statusBanner = "Connecting to \(cleanIP):\(port)..."
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(cleanIP), port: nwPort)
        let conn = NWConnection(to: endpoint, using: Self.makePeerParameters())
        registerConnection(conn, peerName: cleanIP, initialPIN: pin)
        startPingLoop()
        return true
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
        activeRoomPIN = ""
        currentHostedState = nil
        estimatedRTTMs = 0
        statusBanner = nil
    }

    func broadcastWatchPartyState(_ payload: WatchPartyStatePayload) {
        currentHostedState = payload
        guard watchPartyRole != .none, !activeConnections.isEmpty else { return }
        sendToAll(.watchPartySync(payload))
    }

    func sendReaction(_ emoji: String) {
        guard !activeConnections.isEmpty else { return }
        sendToAll(.reaction(emoji: emoji, sender: localDisplayName))
    }

    // MARK: - Instant Device Handoff & 1-Tap LAN Profile Sync

    func sendHandoff(_ payload: DeviceHandoffPayload, to peer: DiscoveredSyncPeer) {
        sendTransient(.handoff(payload), to: peer.endpoint)
    }

    func sendProfileSync(backupData: Data, to peer: DiscoveredSyncPeer) {
        let payload = LANProfileSyncPayload(
            id: UUID(),
            senderName: localDisplayName,
            backupDataBase64: backupData.base64EncodedString(),
            sentAt: Date()
        )
        sendTransient(.profileSync(payload), to: peer.endpoint)
    }

    private func sendTransient(_ envelope: SyncWireEnvelope, to endpoint: NWEndpoint) {
        let conn = NWConnection(to: endpoint, using: Self.makePeerParameters())
        let encoded = Self.encodeFrame(envelope)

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
        conn.start(queue: queue)
    }

    // MARK: - Connection Lifecycle & Framing

    private func acceptIncomingConnection(_ connection: NWConnection) {
        registerConnection(connection, peerName: "Nearby Device", initialPIN: nil)
    }

    private func registerConnection(_ connection: NWConnection, peerName: String, initialPIN: String?) {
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
                        if let initialPIN {
                            self.sendSingle(.joinWithPIN(pin: initialPIN, guestName: self.localDisplayName), on: connection)
                        }
                    } else if self.watchPartyRole == .host, let stateNow = self.currentHostedState {
                        self.sendSingle(.watchPartySync(stateNow), on: connection)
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
            guard length > 0, length < 10_000_000 else {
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
                        self?.handleEnvelope(envelope, from: connection, connId: connId)
                    }
                }
                Task { @MainActor [weak self] in
                    self?.receiveNextFrame(on: connection, connId: connId)
                }
            }
        }
    }

    private func handleEnvelope(_ envelope: SyncWireEnvelope, from connection: NWConnection, connId: UUID) {
        switch envelope {
        case .ping(let sentAtUnixMs):
            sendSingle(.pong(originalSentAtUnixMs: sentAtUnixMs), on: connection)
        case .pong(let originalSentAtUnixMs):
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            let rttMs = max(0, min(2000, nowMs - originalSentAtUnixMs))
            estimatedRTTMs = Int(rttMs.rounded())
        case .joinWithPIN(let pin, let guestName):
            if watchPartyRole == .host {
                if !activeRoomPIN.isEmpty && !pin.isEmpty && pin != activeRoomPIN {
                    connection.cancel()
                    return
                }
                activeConnections[connId] = (connection, guestName)
                refreshConnectedPeerNames()
                if let stateNow = currentHostedState {
                    sendSingle(.watchPartySync(stateNow), on: connection)
                }
            }
        case .hostAnnouncement(let announcement):
            if watchPartyRole == .none {
                incomingHostAnnouncement = announcement
            }
        case .watchPartySync(let payload):
            let halfTripSeconds = Double(estimatedRTTMs) / 2000.0
            onWatchPartyStateReceived?(payload, halfTripSeconds)
        case .reaction(let emoji, let sender):
            onWatchPartyReactionReceived?(emoji, sender)
        case .handoff(let payload):
            incomingHandoff = payload
        case .profileSync(let payload):
            incomingProfileSync = payload
        }
    }
}
