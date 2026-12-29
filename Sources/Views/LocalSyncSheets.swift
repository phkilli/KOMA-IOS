import SwiftUI

struct WatchPartySheet: View {
    @Environment(\.dismiss) private var dismiss

    let mediaTitle: String
    let episodeNumber: Int
    let accentColor: Color
    let onBroadcastNow: () -> Void
    let onSendReaction: (String) -> Void

    @State private var syncService = LocalSyncService.shared
    @State private var manualHostIP = ""
    @State private var manualPortText = ""
    @State private var manualPIN = ""
    @State private var manualJoinError: String? = nil
    private let quickEmojis = ["🔥", "😱", "😂", "😭", "❤️", "👏"]

    var body: some View {
        NavigationStack {
            List {
                Section("Session Status") {
                    HStack {
                        Label(roleLabel, systemImage: roleIcon)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if syncService.estimatedRTTMs > 0 {
                            Text("\(syncService.estimatedRTTMs) ms RTT")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("\(mediaTitle) · Episode \(episodeNumber)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if syncService.watchPartyRole == .none {
                        Button {
                            syncService.startHostingWatchParty()
                            onBroadcastNow()
                        } label: {
                            Label("Host LAN Watch Party", systemImage: "antenna.radiowaves.left.and.right")
                                .fontWeight(.semibold)
                                .foregroundStyle(accentColor)
                        }
                    } else {
                        if syncService.watchPartyRole == .host {
                            if let ip = syncService.localIPv4Address, syncService.activeListenerPort > 0 {
                                LabeledContent("Manual IP : Port", value: "\(ip):\(syncService.activeListenerPort)")
                                    .font(.caption.monospaced())
                            }
                            if !syncService.activeRoomPIN.isEmpty {
                                LabeledContent("4-Digit Room PIN", value: syncService.activeRoomPIN)
                                    .font(.caption.weight(.bold).monospacedDigit())
                            }
                            Button {
                                onBroadcastNow()
                            } label: {
                                Label("Sync Playback Now", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }

                        Button(role: .destructive) {
                            syncService.leaveWatchParty()
                        } label: {
                            Label("Leave Watch Party", systemImage: "xmark.circle")
                        }
                    }
                }

                if syncService.watchPartyRole != .none {
                    Section("Quick Reactions") {
                        HStack(spacing: 12) {
                            ForEach(quickEmojis, id: \.self) { emoji in
                                Button {
                                    syncService.sendReaction(emoji)
                                    onSendReaction(emoji)
                                } label: {
                                    Text(emoji)
                                        .font(.title2)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !syncService.connectedPeerNames.isEmpty {
                        Section("Connected Peers (\(syncService.connectedPeerNames.count))") {
                            ForEach(syncService.connectedPeerNames, id: \.self) { name in
                                Label(name, systemImage: "person.wave.2.fill")
                            }
                        }
                    }
                }

                Section {
                    if syncService.discoveredPeers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching for nearby Koma devices on Wi-Fi or peer-to-peer...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(syncService.discoveredPeers) { peer in
                            Button {
                                syncService.joinWatchParty(peer: peer)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: peer.platform.systemImage)
                                        .foregroundStyle(accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peer.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        HStack(spacing: 6) {
                                            Text(peer.platform.displayLabel)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            if peer.bridgePort != nil {
                                                Text("PC BRIDGE")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.green.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(.green)
                                            }
                                            if peer.partyActive {
                                                Text("LIVE PARTY")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(accentColor.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(accentColor)
                                            }
                                        }
                                    }
                                    Spacer()
                                    Text("Join")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(accentColor.opacity(0.2), in: Capsule())
                                        .foregroundStyle(accentColor)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Nearby Koma Devices")
                } footer: {
                    Text("Zero-server local sync over Bonjour (_komasync._tcp) with RTT drift compensation.")
                }

                Section {
                    TextField("Host LAN IP (e.g. 192.168.1.42)", text: $manualHostIP)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                    TextField("Port (shown on Host)", text: $manualPortText)
                        .keyboardType(.numberPad)
                    TextField("4-Digit Room PIN", text: $manualPIN)
                        .keyboardType(.numberPad)

                    Button {
                        let port = UInt16(manualPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                        if syncService.joinWatchPartyManually(hostIP: manualHostIP, port: port, pin: manualPIN) {
                            manualJoinError = nil
                        } else {
                            manualJoinError = "Enter a valid IPv4 address and port."
                        }
                    } label: {
                        Label("Join by IP + PIN", systemImage: "network")
                            .fontWeight(.semibold)
                            .foregroundStyle(accentColor)
                    }

                    if let manualJoinError {
                        Text(manualJoinError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Strict-Router Manual Fallback")
                } footer: {
                    Text("Use this if your dorm or shared Wi-Fi blocks Bonjour multicast discovery.")
                }
            }
            .navigationTitle("LAN Watch Party")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                syncService.startBrowsing()
            }
            .onDisappear {
                if syncService.watchPartyRole == .none {
                    syncService.stopBrowsing()
                }
            }
        }
    }

    private var roleLabel: String {
        switch syncService.watchPartyRole {
        case .none: return "Not Connected"
        case .host: return "Hosting Party"
        case .guest: return "Joined Party"
        }
    }

    private var roleIcon: String {
        switch syncService.watchPartyRole {
        case .none: return "wifi.slash"
        case .host: return "crown.fill"
        case .guest: return "person.2.fill"
        }
    }
}

struct SendToNearbyDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss

    let payload: DeviceHandoffPayload
    let accentColor: Color
    let onSent: (String) -> Void

    @State private var syncService = LocalSyncService.shared

    var body: some View {
        NavigationStack {
            List {
                Section("Ready to Beam") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(payload.title)
                            .font(.subheadline.weight(.bold))
                        if payload.kind == .anime, let ep = payload.episodeNumber {
                            let ts = Int((payload.timestampSeconds ?? 0).rounded())
                            Text(String(format: "Episode %d · %02d:%02d (%@)", ep, ts / 60, ts % 60, payload.isDub ? "Dub" : "Sub"))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else if let ch = payload.chapterNumber {
                            let pg = (payload.pageIndex ?? 0) + 1
                            Text(String(format: "Chapter %.1f · Page %d", ch, pg))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    if syncService.discoveredPeers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Looking for your nearby iPhone or iPad with Koma open...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(syncService.discoveredPeers) { peer in
                            Button {
                                syncService.sendHandoff(payload, to: peer)
                                onSent("Sent to \(peer.name)")
                                dismiss()
                            } label: {
                                HStack {
                                    Label(peer.name, systemImage: "iphone.and.arrow.forward")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("Send")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(accentColor, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Nearby Devices")
                } footer: {
                    Text("Uses local Wi-Fi or peer-to-peer Wi-Fi/Bluetooth via _komasync._tcp with no server required.")
                }
            }
            .navigationTitle("Send to Nearby Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                syncService.startBrowsing()
            }
            .onDisappear {
                if syncService.watchPartyRole == .none {
                    syncService.stopBrowsing()
                }
            }
        }
    }
}

struct FloatingWatchPartyReaction: Identifiable, Equatable {
    let id = UUID()
    let emoji: String
    let sender: String
    let xFraction: CGFloat
}
