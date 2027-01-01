import Foundation
import Network
import Observation
import UIKit

// MARK: - Shared Contract B: Unified Koma Mesh (_komasync._tcp.)

enum KomaDevicePlatform: String, Codable, Sendable {
    case ios
    case android
    case windows

    var displayLabel: String {
        switch self {
        case .ios: return "iOS"
        case .android: return "Android"
        case .windows: return "Windows PC"
        }
    }

    var systemImage: String {
        switch self {
        case .ios: return "ipad.and.iphone"
        case .android: return "smartphone"
        case .windows: return "desktopcomputer"
        }
    }
}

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
    let peerId: String
    let name: String
    let platform: KomaDevicePlatform
    let version: String
    let bridgePort: UInt16?
    let bridgeHost: String?
    let bridgeCaps: [String]
    let partyActive: Bool
    let partyTitle: String?
    let partyEp: Int?
    let endpoint: NWEndpoint

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: DiscoveredSyncPeer, rhs: DiscoveredSyncPeer) -> Bool {
        lhs.id == rhs.id
            && lhs.bridgePort == rhs.bridgePort
            && lhs.bridgeHost == rhs.bridgeHost
            && lhs.bridgeCaps == rhs.bridgeCaps
            && lhs.partyActive == rhs.partyActive
            && lhs.partyEp == rhs.partyEp
            && lhs.name == rhs.name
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
    var id: String { "\(hostName)-\(roomPIN)-\(title)-\(episodeNumber)" }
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

// MARK: - Contract B Flat JSON Wire Frame

private enum MeshJSONValue: Codable, Sendable {
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int64.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        case .null: return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .int(let i): return Int(i)
        case .double(let d): return Int(d)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .string(let s): return s == "true" || s == "1"
        default: return nil
        }
    }
}

private struct KomaMeshWireFrame: Codable, Sendable {
    let type: String
    let senderId: String
    let senderName: String
    let senderPlatform: String
    let timestampMs: Int64
    let payload: [String: MeshJSONValue]
}

// MARK: - Zero-Server Global LAN Watch Party, Strict-Router PIN Fallback & Cross-Platform Mesh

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
            updateAdvertisedTXTRecord()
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
    @ObservationIgnored private let localPeerId: String

    private init() {
        let d = UserDefaults.standard
        if d.object(forKey: "koma_lan_fg_discovery") == nil {
            self.foregroundDiscoveryEnabled = true
        } else {
            self.foregroundDiscoveryEnabled = d.bool(forKey: "koma_lan_fg_discovery")
        }
        self.customDeviceName = d.string(forKey: "koma_lan_device_name") ?? ""
        self.autoAcceptHandoff = d.bool(forKey: "koma_lan_auto_accept_handoff")

        if let savedPeerId = d.string(forKey: "koma_mesh_peer_id"), !savedPeerId.isEmpty {
            self.localPeerId = savedPeerId
        } else {
            let created = String(UUID().uuidString.prefix(12)).lowercased()
            d.set(created, forKey: "koma_mesh_peer_id")
            self.localPeerId = created
        }

        let baseName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(localPeerId.prefix(4))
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
        incomingHostAnnouncement != nil || discoveredPeers.contains(where: { $0.partyActive }) || !discoveredPeers.isEmpty
    }

    private static func makePeerParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        return params
    }

    private func buildTXTRecord() -> NWTXTRecord {
        var txt = NWTXTRecord()
        txt["id"] = localPeerId
        txt["name"] = localDisplayName
        txt["platform"] = KomaDevicePlatform.ios.rawValue
        txt["version"] = "2.0.0"
        txt["bridgePort"] = ""
        txt["partyActive"] = watchPartyRole == .host ? "1" : "0"
        txt["partyTitle"] = currentHostedState?.title ?? ""
        txt["partyEp"] = currentHostedState.map { String($0.episodeNumber) } ?? ""
        return txt
    }

    private func updateAdvertisedTXTRecord() {
        listener?.service = NWListener.Service(
            name: localServiceName,
            type: Self.bonjourServiceType,
            txtRecord: buildTXTRecord()
        )
    }

    // MARK: - Passive Bonjour Listener

    func startPassiveListener() {
        guard listener == nil else { return }
        let params = Self.makePeerParameters()
        guard let nwListener = try? NWListener(using: params) else { return }
        nwListener.service = NWListener.Service(
            name: localServiceName,
            type: Self.bonjourServiceType,
            txtRecord: buildTXTRecord()
        )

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

    func ensureDiscoveryActive() {
        startPassiveListener()
        if foregroundDiscoveryEnabled && browser == nil {
            startBrowsing()
        }
    }

    func startBrowsing() {
        startPassiveListener()
        stopBrowsing()

        let params = Self.makePeerParameters()
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: Self.bonjourServiceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: params)

        let selfName = localServiceName
        let selfId = localPeerId
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            let mapped: [DiscoveredSyncPeer] = results.compactMap { result in
                guard case .service(let serviceName, _, _, _) = result.endpoint else { return nil }
                var txtId = serviceName
                var displayName = serviceName
                var platform: KomaDevicePlatform = .ios
                var version = "2.0.0"
                var bridgePort: UInt16? = nil
                var bridgeHost: String? = nil
                var bridgeCaps: [String] = []
                var partyActive = false
                var partyTitle: String? = nil
                var partyEp: Int? = nil

                if case .bonjour(let txt) = result.metadata {
                    if let id = txt["id"], !id.isEmpty { txtId = id }
                    if let n = txt["name"], !n.isEmpty { displayName = n }
                    if let p = txt["platform"], let parsed = KomaDevicePlatform(rawValue: p.lowercased()) {
                        platform = parsed
                    }
                    if let v = txt["version"], !v.isEmpty { version = v }
                    if let bp = txt["bridgePort"], let portVal = UInt16(bp), portVal > 0 {
                        bridgePort = portVal
                    }
                    if let bh = txt["bridgeHost"]?.trimmingCharacters(in: .whitespacesAndNewlines), !bh.isEmpty {
                        bridgeHost = bh
                    }
                    if let bc = txt["bridgeCaps"], !bc.isEmpty {
                        bridgeCaps = bc
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                            .filter { !$0.isEmpty }
                    }
                    partyActive = (txt["partyActive"] == "1")
                    if let pt = txt["partyTitle"], !pt.isEmpty { partyTitle = pt }
                    if let pe = txt["partyEp"], let epInt = Int(pe) { partyEp = epInt }
                }

                guard serviceName != selfName && txtId != selfId else { return nil }
                return DiscoveredSyncPeer(
                    id: serviceName,
                    peerId: txtId,
                    name: displayName,
                    platform: platform,
                    version: version,
                    bridgePort: bridgePort,
                    bridgeHost: bridgeHost,
                    bridgeCaps: bridgeCaps,
                    partyActive: partyActive,
                    partyTitle: partyTitle,
                    partyEp: partyEp,
                    endpoint: result.endpoint
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.discoveredPeers = mapped
                KomaPCBridgeService.shared.handleDiscoveredBridgePeers(mapped)

                if self.watchPartyRole == .none,
                   self.incomingHostAnnouncement == nil,
                   let partyPeer = mapped.first(where: { $0.partyActive }),
                   let partyTitle = partyPeer.partyTitle {
                    self.incomingHostAnnouncement = WatchPartyHostAnnouncement(
                        hostName: partyPeer.name,
                        roomPIN: "",
                        anilistId: nil,
                        title: partyTitle,
                        episodeNumber: partyPeer.partyEp ?? 1,
                        isDub: false,
                        timestampSeconds: 0,
                        streamURL: nil,
                        providerId: nil,
                        listenPort: 0
                    )
                }
            }
        }

        self.browser = nwBrowser
        nwBrowser.start(queue: queue)
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
    }

    func pauseForBackground() {
        stopBrowsing()
        if watchPartyRole == .none {
            listener?.cancel()
            listener = nil
            activeListenerPort = 0
        }
    }

    // MARK: - Watch Party Hosting, Peer Joining & Strict-Router Manual IP + 4-Digit PIN Fallback

    func startHostingWatchParty(initialState: WatchPartyStatePayload? = nil) {
        startPassiveListener()
        startBrowsing()
        watchPartyRole = .host
        activeRoomPIN = String(format: "%04d", Int.random(in: 1000...9999))
        currentHostedState = initialState
        statusBanner = "Hosting Party · PIN \(activeRoomPIN)"
        updateAdvertisedTXTRecord()
        startPingLoop()

        if let initialState {
            announceHostToDiscoveredPeers(state: initialState)
        }
    }

    func announceHostToDiscoveredPeers(state: WatchPartyStatePayload) {
        currentHostedState = state
        updateAdvertisedTXTRecord()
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
        let frame = makeHostAnnouncementFrame(announcement)
        sendFrameToAll(frame)
        for peer in discoveredPeers {
            sendTransientFrame(frame, to: peer.endpoint)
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
        updateAdvertisedTXTRecord()
    }

    func broadcastWatchPartyState(_ payload: WatchPartyStatePayload) {
        currentHostedState = payload
        updateAdvertisedTXTRecord()
        guard watchPartyRole != .none, !activeConnections.isEmpty else { return }
        sendFrameToAll(makeWatchPartyStateFrame(payload))
    }

    func sendReaction(_ emoji: String) {
        guard !activeConnections.isEmpty else { return }
        let frame = makeFrame(type: "reaction", payload: [
            "emoji": .string(emoji),
            "sender": .string(localDisplayName)
        ])
        sendFrameToAll(frame)
    }

    // MARK: - Instant Device Handoff & 1-Tap LAN Profile Sync

    func sendHandoff(_ payload: DeviceHandoffPayload, to peer: DiscoveredSyncPeer) {
        var map: [String: MeshJSONValue] = [
            "id": .string(payload.id.uuidString),
            "kind": .string(payload.kind.rawValue),
            "senderName": .string(payload.senderName),
            "title": .string(payload.title),
            "isDub": .bool(payload.isDub)
        ]
        if let aid = payload.anilistId { map["anilistId"] = .int(Int64(aid)) }
        if let cover = payload.coverURL { map["coverURL"] = .string(cover) }
        if let ep = payload.episodeNumber { map["episodeNumber"] = .int(Int64(ep)) }
        if let ch = payload.chapterNumber { map["chapterNumber"] = .double(ch) }
        if let ts = payload.timestampSeconds { map["timestampSeconds"] = .double(ts) }
        if let pg = payload.pageIndex { map["pageIndex"] = .int(Int64(pg)) }
        if let src = payload.sourceURL { map["sourceURL"] = .string(src) }
        if let pid = payload.providerId { map["providerId"] = .string(pid) }
        sendTransientFrame(makeFrame(type: "handoff", payload: map), to: peer.endpoint)
    }

    func sendProfileSync(backupData: Data, to peer: DiscoveredSyncPeer) {
        let frame = makeFrame(type: "profileSync", payload: [
            "id": .string(UUID().uuidString),
            "senderName": .string(localDisplayName),
            "backupDataBase64": .string(backupData.base64EncodedString()),
            "sentAtMs": .int(Int64(Date().timeIntervalSince1970 * 1000))
        ])
        sendTransientFrame(frame, to: peer.endpoint)
    }

    // MARK: - Wire Frame Builders (Shared Contract B)

    private func makeFrame(type: String, payload: [String: MeshJSONValue]) -> KomaMeshWireFrame {
        KomaMeshWireFrame(
            type: type,
            senderId: localPeerId,
            senderName: localDisplayName,
            senderPlatform: KomaDevicePlatform.ios.rawValue,
            timestampMs: Int64(Date().timeIntervalSince1970 * 1000),
            payload: payload
        )
    }

    private func makeWatchPartyStateFrame(_ state: WatchPartyStatePayload) -> KomaMeshWireFrame {
        var map: [String: MeshJSONValue] = [
            "title": .string(state.title),
            "episodeNumber": .int(Int64(state.episodeNumber)),
            "isDub": .bool(state.isDub),
            "isPlaying": .bool(state.isPlaying),
            "timestampSeconds": .double(state.timestampSeconds),
            "playbackRate": .double(Double(state.playbackRate)),
            "sentAtUnixMs": .double(state.sentAtUnixMs)
        ]
        if let aid = state.anilistId { map["anilistId"] = .int(Int64(aid)) }
        if let url = state.streamURL { map["streamURL"] = .string(url) }
        if let pid = state.providerId { map["providerId"] = .string(pid) }
        return makeFrame(type: "watchPartyState", payload: map)
    }

    private func makeHostAnnouncementFrame(_ ann: WatchPartyHostAnnouncement) -> KomaMeshWireFrame {
        var map: [String: MeshJSONValue] = [
            "hostName": .string(ann.hostName),
            "roomPIN": .string(ann.roomPIN),
            "title": .string(ann.title),
            "episodeNumber": .int(Int64(ann.episodeNumber)),
            "isDub": .bool(ann.isDub),
            "timestampSeconds": .double(ann.timestampSeconds),
            "listenPort": .int(Int64(ann.listenPort))
        ]
        if let aid = ann.anilistId { map["anilistId"] = .int(Int64(aid)) }
        if let url = ann.streamURL { map["streamURL"] = .string(url) }
        if let pid = ann.providerId { map["providerId"] = .string(pid) }
        return makeFrame(type: "hostAnnouncement", payload: map)
    }

    private func sendTransientFrame(_ frame: KomaMeshWireFrame, to endpoint: NWEndpoint) {
        let conn = NWConnection(to: endpoint, using: Self.makePeerParameters())
        let encoded = Self.encodeWireFrame(frame)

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

    // MARK: - Connection Lifecycle & 4-Byte Framing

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
                            let pinFrame = self.makeFrame(type: "joinWithPIN", payload: [
                                "pin": .string(initialPIN),
                                "guestName": .string(self.localDisplayName)
                            ])
                            self.sendSingleFrame(pinFrame, on: connection)
                        }
                    } else if self.watchPartyRole == .host, let stateNow = self.currentHostedState {
                        self.sendSingleFrame(self.makeWatchPartyStateFrame(stateNow), on: connection)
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
                let pingFrame = self.makeFrame(type: "ping", payload: ["sentAtUnixMs": .double(nowMs)])
                self.sendFrameToAll(pingFrame)
            }
        }
    }

    private func sendFrameToAll(_ frame: KomaMeshWireFrame) {
        guard let encoded = Self.encodeWireFrame(frame) else { return }
        for (_, entry) in activeConnections {
            entry.conn.send(content: encoded, completion: .contentProcessed { _ in })
        }
    }

    private func sendSingleFrame(_ frame: KomaMeshWireFrame, on connection: NWConnection) {
        guard let encoded = Self.encodeWireFrame(frame) else { return }
        connection.send(content: encoded, completion: .contentProcessed { _ in })
    }

    private static func encodeWireFrame(_ frame: KomaMeshWireFrame) -> Data? {
        guard let json = try? JSONEncoder().encode(frame) else { return nil }
        var length = UInt32(json.count).bigEndian
        var out = Data(capacity: 4 + json.count)
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(json)
        return out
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
                UInt32(bigEndian: ptr.loadUnaligned(as: UInt32.self))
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
                if let frame = try? JSONDecoder().decode(KomaMeshWireFrame.self, from: bodyData) {
                    Task { @MainActor [weak self] in
                        self?.handleWireFrame(frame, from: connection, connId: connId)
                    }
                }
                Task { @MainActor [weak self] in
                    self?.receiveNextFrame(on: connection, connId: connId)
                }
            }
        }
    }

    private func handleWireFrame(_ frame: KomaMeshWireFrame, from connection: NWConnection, connId: UUID) {
        let p = frame.payload
        switch frame.type {
        case "ping":
            let sent = p["sentAtUnixMs"]?.doubleValue ?? Double(frame.timestampMs)
            sendSingleFrame(makeFrame(type: "pong", payload: ["originalSentAtUnixMs": .double(sent)]), on: connection)
        case "pong":
            let orig = p["originalSentAtUnixMs"]?.doubleValue ?? Double(frame.timestampMs)
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            let rttMs = max(0, min(2000, nowMs - orig))
            estimatedRTTMs = Int(rttMs.rounded())
        case "joinWithPIN":
            let pin = p["pin"]?.stringValue ?? ""
            let guestName = p["guestName"]?.stringValue ?? frame.senderName
            if watchPartyRole == .host {
                if !activeRoomPIN.isEmpty && !pin.isEmpty && pin != activeRoomPIN {
                    connection.cancel()
                    return
                }
                activeConnections[connId] = (connection, guestName)
                refreshConnectedPeerNames()
                if let stateNow = currentHostedState {
                    sendSingleFrame(makeWatchPartyStateFrame(stateNow), on: connection)
                }
            }
        case "hostAnnouncement":
            if watchPartyRole == .none {
                incomingHostAnnouncement = WatchPartyHostAnnouncement(
                    hostName: p["hostName"]?.stringValue ?? frame.senderName,
                    roomPIN: p["roomPIN"]?.stringValue ?? "",
                    anilistId: p["anilistId"]?.intValue,
                    title: p["title"]?.stringValue ?? "Watch Party",
                    episodeNumber: p["episodeNumber"]?.intValue ?? 1,
                    isDub: p["isDub"]?.boolValue ?? false,
                    timestampSeconds: p["timestampSeconds"]?.doubleValue ?? 0,
                    streamURL: p["streamURL"]?.stringValue,
                    providerId: p["providerId"]?.stringValue,
                    listenPort: UInt16(p["listenPort"]?.intValue ?? 0)
                )
            }
        case "watchPartyState":
            let payload = WatchPartyStatePayload(
                anilistId: p["anilistId"]?.intValue,
                title: p["title"]?.stringValue ?? "Watch Party",
                episodeNumber: p["episodeNumber"]?.intValue ?? 1,
                isDub: p["isDub"]?.boolValue ?? false,
                isPlaying: p["isPlaying"]?.boolValue ?? true,
                timestampSeconds: p["timestampSeconds"]?.doubleValue ?? 0,
                playbackRate: Float(p["playbackRate"]?.doubleValue ?? 1.0),
                sentAtUnixMs: p["sentAtUnixMs"]?.doubleValue ?? Double(frame.timestampMs),
                streamURL: p["streamURL"]?.stringValue,
                providerId: p["providerId"]?.stringValue
            )
            let halfTripSeconds = Double(estimatedRTTMs) / 2000.0
            onWatchPartyStateReceived?(payload, halfTripSeconds)
        case "reaction":
            let emoji = p["emoji"]?.stringValue ?? "🔥"
            let sender = p["sender"]?.stringValue ?? frame.senderName
            onWatchPartyReactionReceived?(emoji, sender)
        case "handoff":
            let kind = SyncMediaKind(rawValue: p["kind"]?.stringValue ?? "anime") ?? .anime
            let handoff = DeviceHandoffPayload(
                id: p["id"]?.stringValue.flatMap(UUID.init) ?? UUID(),
                kind: kind,
                senderName: p["senderName"]?.stringValue ?? frame.senderName,
                anilistId: p["anilistId"]?.intValue,
                title: p["title"]?.stringValue ?? "Koma",
                coverURL: p["coverURL"]?.stringValue,
                episodeNumber: p["episodeNumber"]?.intValue,
                chapterNumber: p["chapterNumber"]?.doubleValue,
                timestampSeconds: p["timestampSeconds"]?.doubleValue,
                pageIndex: p["pageIndex"]?.intValue,
                isDub: p["isDub"]?.boolValue ?? false,
                sourceURL: p["sourceURL"]?.stringValue,
                providerId: p["providerId"]?.stringValue
            )
            incomingHandoff = handoff
        case "profileSync":
            let sync = LANProfileSyncPayload(
                id: p["id"]?.stringValue.flatMap(UUID.init) ?? UUID(),
                senderName: p["senderName"]?.stringValue ?? frame.senderName,
                backupDataBase64: p["backupDataBase64"]?.stringValue ?? "",
                sentAt: Date()
            )
            incomingProfileSync = sync
        default:
            break
        }
    }
}
