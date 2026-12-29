import CommonCrypto
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

// MARK: - Shared Contract A: Encrypted Koma Cloud Vault (koma-cloud-vault-v2.json)

enum KomaCloudVaultBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case githubGist = "GitHub Secret Gist"
    case anilistWorker = "AniList-Linked Sync Worker"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .githubGist: return "GitHub Secret Gist"
        case .anilistWorker: return "AniList Sync Worker"
        }
    }
}

enum CloudVaultConflictResolution: Sendable {
    case useCloud
    case merge
    case overwriteCloud
}

struct CloudVaultConflict: Identifiable, Sendable {
    let id = UUID()
    let localUpdatedAtMs: Int64
    let remoteUpdatedAtMs: Int64
    let remoteDeviceName: String
    let remotePlatform: String
    let remotePayload: KomaCloudVaultPayload
}

struct KomaCloudVaultEnvelope: Codable, Sendable {
    var schemaVersion: Int = 2
    var updatedAtMs: Int64
    var deviceName: String
    var platform: String
    var anilistUserId: Int
    var saltB64: String
    var nonceB64: String
    var ciphertextB64: String
    var tagB64: String
}

struct VaultTitleRemappingDTO: Codable, Sendable {
    var anilistId: Int
    var anilistTitle: String
    var customSearchTitle: String
    var updatedAtMs: Int64
}

struct VaultCustomShelfDTO: Codable, Sendable {
    var id: String
    var name: String
    var symbolName: String
    var itemIds: [String]
    var createdAtMs: Int64
}

struct VaultWatchRecordDTO: Codable, Sendable {
    var anilistId: Int
    var episodeNumber: Int
    var positionSeconds: Double
    var durationSeconds: Double
    var completed: Bool
    var preferredDub: Bool
    var providerId: String?
    var updatedAtMs: Int64
}

struct VaultScrapbookClipDTO: Codable, Sendable {
    var id: String
    var title: String
    var chapterLabel: String
    var pageNumber: Int
    var imagePath: String
    var createdAtMs: Int64
    var note: String?
}

struct KomaCloudVaultPayload: Codable, Sendable {
    var format: String = "koma_backup_v2"
    var schemaVersion: Int = 2
    var updatedAtMs: Int64
    var deviceName: String
    var platform: String
    var settings: VaultSettingsSnapshot
    var secrets: VaultSecretsSnapshot
    var repos: VaultReposSnapshot
    var titleRemappings: [VaultTitleRemappingDTO]
    var customShelves: [VaultCustomShelfDTO]
    var watchHistory: [Int: VaultWatchRecordDTO]
    var readHistory: [String: VaultReadProgress]
    var scrapbookMetadata: [VaultScrapbookClipDTO]
    var legacyCoreSyncJson: String?
}

struct VaultSettingsSnapshot: Codable, Sendable {
    var player: [String: String]
    var reader: [String: String]
    var privacy: [String: String]
    var radar: [String: String]
    var cache: [String: String]
    var appearance: [String: String]
    var extra: [String: String]
}

struct VaultAIProfileEntry: Codable, Sendable {
    var id: String
    var name: String
    var provider: String
    var baseURL: String
    var modelName: String
    var apiKey: String
}

struct VaultServersSnapshot: Codable, Sendable {
    var homeSeanimeURL: String
    var remoteSeanimeURL: String
    var seanimeAuthToken: String
    var homeSuwayomiURL: String
    var remoteSuwayomiURL: String
    var suwayomiUsername: String
    var suwayomiPassword: String
    var flareSolverrURL: String
    var pcBridgeURL: String
    var pcBridgePIN: String
}

struct VaultSecretsSnapshot: Codable, Sendable {
    var anilistToken: String
    var anilistUserId: Int
    var anilistUsername: String
    var anilistClientId: String
    var traktAccessToken: String
    var traktRefreshToken: String
    var traktClientId: String
    var traktClientSecret: String
    var traktUsername: String
    var tmdbApiKey: String
    var aiProfiles: [VaultAIProfileEntry]
    var primaryAiProfileId: String
    var fallbackAiProfileId: String
    var aiPersona: String
    var strictSpoilerShield: Bool
    var servers: VaultServersSnapshot
}

struct VaultReposSnapshot: Codable, Sendable {
    var komaJsRepoUrls: [String]
    var enabledDirectModuleIds: [String]
    var aniyomiAnimeRepoUrls: [String]
    var tachiyomiMangaRepoUrls: [String]
}

struct VaultReadProgress: Codable, Sendable {
    var mediaId: String
    var title: String
    var chapterNumber: Double
    var pageIndex: Int
    var updatedAtMs: Int64
}

enum KomaVaultCryptoError: LocalizedError {
    case emptyPassphrase
    case keyDerivationFailed
    case invalidBase64
    case invalidNonce
    case encryptionFailed
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .emptyPassphrase: return "Enter your Sync Passphrase first."
        case .keyDerivationFailed: return "PBKDF2 key derivation failed."
        case .invalidBase64: return "Invalid Base64 in encrypted vault envelope."
        case .invalidNonce: return "Invalid AES-GCM nonce length."
        case .encryptionFailed: return "AES-256-GCM encryption failed."
        case .decryptionFailed: return "Decryption failed. Check your sync passphrase."
        }
    }
}

enum KomaVaultCrypto {
    static let pbkdf2Iterations: UInt32 = 100_000
    static let saltLength = 16
    static let keyLength = 32
    static let nonceLength = 12

    static func deriveKey(passphrase: String, salt: Data) throws -> SymmetricKey {
        let clean = passphrase
        guard !clean.isEmpty else { throw KomaVaultCryptoError.emptyPassphrase }
        let passwordData = Array(clean.utf8)
        let saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: keyLength)

        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passwordData.map { Int8(bitPattern: $0) },
            passwordData.count,
            saltBytes,
            saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            pbkdf2Iterations,
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            throw KomaVaultCryptoError.keyDerivationFailed
        }
        return SymmetricKey(data: Data(derived))
    }

    static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    static func encrypt(
        payload: KomaCloudVaultPayload,
        passphrase: String,
        deviceName: String,
        platform: String = "ios",
        anilistUserId: Int
    ) throws -> KomaCloudVaultEnvelope {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(payload)

        let salt = randomBytes(count: saltLength)
        let nonceBytes = randomBytes(count: nonceLength)
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        guard let nonce = try? AES.GCM.Nonce(data: nonceBytes) else {
            throw KomaVaultCryptoError.invalidNonce
        }

        guard let sealed = try? AES.GCM.seal(plaintext, using: key, nonce: nonce) else {
            throw KomaVaultCryptoError.encryptionFailed
        }

        return KomaCloudVaultEnvelope(
            schemaVersion: 2,
            updatedAtMs: payload.updatedAtMs,
            deviceName: deviceName,
            platform: platform,
            anilistUserId: anilistUserId,
            saltB64: salt.base64EncodedString(),
            nonceB64: nonceBytes.base64EncodedString(),
            ciphertextB64: sealed.ciphertext.base64EncodedString(),
            tagB64: sealed.tag.base64EncodedString()
        )
    }

    static func decrypt(envelope: KomaCloudVaultEnvelope, passphrase: String) throws -> KomaCloudVaultPayload {
        guard let salt = Data(base64Encoded: envelope.saltB64),
              let nonceData = Data(base64Encoded: envelope.nonceB64),
              let ciphertext = Data(base64Encoded: envelope.ciphertextB64),
              let tag = Data(base64Encoded: envelope.tagB64) else {
            throw KomaVaultCryptoError.invalidBase64
        }
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        guard let nonce = try? AES.GCM.Nonce(data: nonceData) else {
            throw KomaVaultCryptoError.invalidNonce
        }
        guard let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag),
              let plaintext = try? AES.GCM.open(box, using: key) else {
            throw KomaVaultCryptoError.decryptionFailed
        }
        return try JSONDecoder().decode(KomaCloudVaultPayload.self, from: plaintext)
    }
}

struct GitHubDeviceFlowState: Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: String
    let expiresIn: Int
    let interval: Int
}

@MainActor
@Observable
final class KomaCloudVaultService {
    static let shared = KomaCloudVaultService()
    static let vaultFilename = "koma-cloud-vault-v2.json"

    var backend: KomaCloudVaultBackend {
        didSet { UserDefaults.standard.set(backend.rawValue, forKey: "koma_vault_backend") }
    }
    var githubOAuthClientId: String {
        didSet { UserDefaults.standard.set(githubOAuthClientId, forKey: "koma_vault_gh_client_id") }
    }
    var githubGistId: String {
        didSet { UserDefaults.standard.set(githubGistId, forKey: "koma_vault_gh_gist_id") }
    }
    var workerURL: String {
        didSet { UserDefaults.standard.set(workerURL, forKey: "koma_vault_worker_url") }
    }
    var autoSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSyncEnabled, forKey: "koma_vault_auto_sync") }
    }

    var syncPassphrase: String {
        didSet {
            if syncPassphrase.isEmpty {
                KeychainHelper.delete(for: "koma_cloud_vault_passphrase")
            } else {
                KeychainHelper.save(syncPassphrase, for: "koma_cloud_vault_passphrase")
            }
        }
    }

    var githubToken: String {
        didSet {
            if githubToken.isEmpty {
                KeychainHelper.delete(for: "koma_vault_github_token")
            } else {
                KeychainHelper.save(githubToken, for: "koma_vault_github_token")
            }
        }
    }

    private(set) var isSyncing = false
    private(set) var lastSyncedAtMs: Int64 = 0
    private(set) var lastSyncedDevice: String = ""
    private(set) var lastSyncedPlatform: String = ""
    private(set) var statusMessage: String? = nil
    private(set) var errorMessage: String? = nil
    private(set) var deviceFlowState: GitHubDeviceFlowState? = nil
    var pendingConflict: CloudVaultConflict? = nil

    @ObservationIgnored private var debouncedPushTask: Task<Void, Never>? = nil
    @ObservationIgnored private var devicePollTask: Task<Void, Never>? = nil

    private init() {
        let d = UserDefaults.standard
        let bRaw = d.string(forKey: "koma_vault_backend") ?? KomaCloudVaultBackend.githubGist.rawValue
        self.backend = KomaCloudVaultBackend(rawValue: bRaw) ?? .githubGist
        self.githubOAuthClientId = d.string(forKey: "koma_vault_gh_client_id") ?? ""
        self.githubGistId = d.string(forKey: "koma_vault_gh_gist_id") ?? ""
        self.workerURL = d.string(forKey: "koma_vault_worker_url") ?? ""
        self.autoSyncEnabled = d.object(forKey: "koma_vault_auto_sync") == nil ? true : d.bool(forKey: "koma_vault_auto_sync")
        self.syncPassphrase = KeychainHelper.read(for: "koma_cloud_vault_passphrase") ?? ""
        self.githubToken = KeychainHelper.read(for: "koma_vault_github_token") ?? ""
        self.lastSyncedAtMs = Int64(d.double(forKey: "koma_vault_last_sync_ms"))
        self.lastSyncedDevice = d.string(forKey: "koma_vault_last_device") ?? ""
        self.lastSyncedPlatform = d.string(forKey: "koma_vault_last_platform") ?? ""
    }

    var isConfigured: Bool {
        guard !syncPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch backend {
        case .githubGist:
            return !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .anilistWorker:
            return !workerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var lastSyncedSummary: String {
        guard lastSyncedAtMs > 0 else { return "Never synced" }
        let date = Date(timeIntervalSince1970: Double(lastSyncedAtMs) / 1000.0)
        let rel = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        let dev = lastSyncedDevice.isEmpty ? "Unknown device" : lastSyncedDevice
        return "\(dev) · \(rel)"
    }

    // MARK: - 15s Debounced Auto-Push

    func scheduleDebouncedPush(store: KomaStore) {
        guard autoSyncEnabled, isConfigured else { return }
        debouncedPushTask?.cancel()
        debouncedPushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.pushOnly(store: store)
        }
    }

    func autoHydrateAfterAniListLogin(store: KomaStore) async {
        guard !syncPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backend == .anilistWorker && !workerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await syncNow(store: store, promptOnConflict: true)
        } else if backend == .githubGist && !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await syncNow(store: store, promptOnConflict: true)
        }
    }

    func syncNow(store: KomaStore, promptOnConflict: Bool = true) async {
        guard !isSyncing else { return }
        let pass = syncPassphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pass.isEmpty else {
            errorMessage = "Enter a Sync Passphrase first."
            return
        }

        isSyncing = true
        errorMessage = nil
        statusMessage = "Syncing encrypted vault..."
        defer { isSyncing = false }

        do {
            let localPayload = buildPayload(from: store)
            if let remoteEnvelope = try await fetchRemoteEnvelope(store: store) {
                let remotePayload = try KomaVaultCrypto.decrypt(envelope: remoteEnvelope, passphrase: pass)
                let localMs = Int64(UserDefaults.standard.double(forKey: "koma_vault_local_dirty_ms"))
                let remoteIsNewer = remotePayload.updatedAtMs > lastSyncedAtMs
                let localHasChanges = localMs > lastSyncedAtMs && lastSyncedAtMs > 0

                if promptOnConflict && remoteIsNewer && localHasChanges && remoteEnvelope.deviceName != localDeviceName {
                    pendingConflict = CloudVaultConflict(
                        localUpdatedAtMs: localMs,
                        remoteUpdatedAtMs: remotePayload.updatedAtMs,
                        remoteDeviceName: remoteEnvelope.deviceName,
                        remotePlatform: remoteEnvelope.platform,
                        remotePayload: remotePayload
                    )
                    statusMessage = "Conflict detected. Choose how to resolve."
                    return
                }

                if remotePayload.updatedAtMs > lastSyncedAtMs {
                    await applyPayload(remotePayload, to: store, merge: true)
                }
            }

            let refreshed = buildPayload(from: store)
            try await pushEnvelope(payload: refreshed, store: store)
            recordSyncSuccess(device: refreshed.deviceName, platform: "ios", updatedAtMs: refreshed.updatedAtMs)
            statusMessage = "Synced \(lastSyncedSummary)"
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    func pushOnly(store: KomaStore) async {
        guard !isSyncing, isConfigured else { return }
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }

        do {
            let payload = buildPayload(from: store)
            try await pushEnvelope(payload: payload, store: store)
            recordSyncSuccess(device: payload.deviceName, platform: "ios", updatedAtMs: payload.updatedAtMs)
            statusMessage = "Synced \(lastSyncedSummary)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resolveConflict(_ resolution: CloudVaultConflictResolution, store: KomaStore) async {
        guard let conflict = pendingConflict else { return }
        pendingConflict = nil
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }

        do {
            switch resolution {
            case .useCloud:
                await applyPayload(conflict.remotePayload, to: store, merge: false)
                recordSyncSuccess(
                    device: conflict.remoteDeviceName,
                    platform: conflict.remotePlatform,
                    updatedAtMs: conflict.remoteUpdatedAtMs
                )
                statusMessage = "Restored cloud vault"
            case .merge:
                await applyPayload(conflict.remotePayload, to: store, merge: true)
                let merged = buildPayload(from: store)
                try await pushEnvelope(payload: merged, store: store)
                recordSyncSuccess(device: merged.deviceName, platform: "ios", updatedAtMs: merged.updatedAtMs)
                statusMessage = "Merged & synced"
            case .overwriteCloud:
                let local = buildPayload(from: store)
                try await pushEnvelope(payload: local, store: store)
                recordSyncSuccess(device: local.deviceName, platform: "ios", updatedAtMs: local.updatedAtMs)
                statusMessage = "Cloud vault overwritten"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recordSyncSuccess(device: String, platform: String, updatedAtMs: Int64) {
        lastSyncedAtMs = updatedAtMs
        lastSyncedDevice = device
        lastSyncedPlatform = platform
        let d = UserDefaults.standard
        d.set(Double(updatedAtMs), forKey: "koma_vault_last_sync_ms")
        d.set(device, forKey: "koma_vault_last_device")
        d.set(platform, forKey: "koma_vault_last_platform")
        d.set(Double(updatedAtMs), forKey: "koma_vault_local_dirty_ms")
    }

    private var localDeviceName: String {
        let custom = LocalSyncService.shared.localDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? UIDevice.current.name : custom
    }

    // MARK: - GitHub OAuth Device Flow (gist scope)

    func startGitHubDeviceFlow(clientId: String, store: KomaStore) async {
        let cid = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cid.isEmpty else {
            errorMessage = "Enter a GitHub OAuth App Client ID (or paste a gist Personal Access Token)."
            return
        }
        githubOAuthClientId = cid
        errorMessage = nil

        var req = URLRequest(url: URL(string: "https://github.com/login/device/code")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encodedCid = cid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cid
        req.httpBody = "client_id=\(encodedCid)&scope=gist".data(using: .utf8)

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let deviceCode = json["device_code"] as? String,
                  let userCode = json["user_code"] as? String,
                  let verifyURI = json["verification_uri"] as? String else {
                errorMessage = "GitHub Device Flow initiation failed."
                return
            }
            let expiresIn = (json["expires_in"] as? Int) ?? 900
            let interval = max(5, (json["interval"] as? Int) ?? 5)
            deviceFlowState = GitHubDeviceFlowState(
                deviceCode: deviceCode,
                userCode: userCode,
                verificationURI: verifyURI,
                expiresIn: expiresIn,
                interval: interval
            )
            pollGitHubDeviceFlow(clientId: cid, deviceCode: deviceCode, interval: interval, store: store)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancelGitHubDeviceFlow() {
        devicePollTask?.cancel()
        devicePollTask = nil
        deviceFlowState = nil
    }

    private func pollGitHubDeviceFlow(clientId: String, deviceCode: String, interval: Int, store: KomaStore) {
        devicePollTask?.cancel()
        devicePollTask = Task { @MainActor [weak self] in
            var waitSecs = interval
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: UInt64(waitSecs) * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }

                var req = URLRequest(url: URL(string: "https://github.com/login/oauth/access_token")!)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                let body = "client_id=\(clientId)&device_code=\(deviceCode)&grant_type=urn:ietf:params:oauth:grant-type:device_code"
                req.httpBody = body.data(using: .utf8)

                guard let (data, _) = try? await URLSession.shared.data(for: req),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }

                if let token = json["access_token"] as? String, !token.isEmpty {
                    self.githubToken = token
                    self.deviceFlowState = nil
                    self.statusMessage = "GitHub connected"
                    if !self.syncPassphrase.isEmpty {
                        await self.syncNow(store: store, promptOnConflict: true)
                    }
                    return
                }
                if let err = json["error"] as? String {
                    if err == "slow_down" {
                        waitSecs += 5
                    } else if err == "expired_token" || err == "access_denied" {
                        self.errorMessage = "GitHub Device Flow \(err)."
                        self.deviceFlowState = nil
                        return
                    }
                }
            }
        }
    }

    // MARK: - Remote Transport (GitHub Secret Gist & AniList Worker)

    private func fetchRemoteEnvelope(store: KomaStore) async throws -> KomaCloudVaultEnvelope? {
        switch backend {
        case .githubGist:
            return try await fetchGistEnvelope()
        case .anilistWorker:
            return try await fetchWorkerEnvelope(store: store)
        }
    }

    private func pushEnvelope(payload: KomaCloudVaultPayload, store: KomaStore) async throws {
        let envelope = try KomaVaultCrypto.encrypt(
            payload: payload,
            passphrase: syncPassphrase,
            deviceName: localDeviceName,
            platform: "ios",
            anilistUserId: store.auth.aniListUserId ?? 0
        )
        switch backend {
        case .githubGist:
            try await pushGistEnvelope(envelope)
        case .anilistWorker:
            try await pushWorkerEnvelope(envelope, store: store)
        }
    }

    private func fetchGistEnvelope() async throws -> KomaCloudVaultEnvelope? {
        let token = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw CloudSyncError.missingToken }

        var gid = githubGistId.trimmingCharacters(in: .whitespacesAndNewlines)
        if gid.isEmpty {
            if let found = try await discoverVaultGistId(token: token) {
                gid = found
                githubGistId = found
            } else {
                return nil
            }
        }

        var req = makeGitHubRequest(url: URL(string: "https://api.github.com/gists/\(gid)")!, method: "GET", token: token)
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CloudSyncError.invalidResponse }
        if http.statusCode == 404 {
            githubGistId = ""
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudSyncError.httpError(http.statusCode, nil)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [String: Any],
              let fileObj = files[Self.vaultFilename] as? [String: Any] else {
            return nil
        }

        let contentData: Data
        if (fileObj["truncated"] as? Bool) == true,
           let rawStr = fileObj["raw_url"] as? String,
           let rawURL = URL(string: rawStr) {
            let (rawData, _) = try await URLSession.shared.data(from: rawURL)
            contentData = rawData
        } else if let content = fileObj["content"] as? String, let d = content.data(using: .utf8) {
            contentData = d
        } else {
            return nil
        }

        return try JSONDecoder().decode(KomaCloudVaultEnvelope.self, from: contentData)
    }

    private func discoverVaultGistId(token: String) async throws -> String? {
        let req = makeGitHubRequest(url: URL(string: "https://api.github.com/gists?per_page=100")!, method: "GET", token: token)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let gists = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        for gist in gists {
            if let files = gist["files"] as? [String: Any],
               files[Self.vaultFilename] != nil,
               let id = gist["id"] as? String {
                return id
            }
        }
        return nil
    }

    private func pushGistEnvelope(_ envelope: KomaCloudVaultEnvelope) async throws {
        let token = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw CloudSyncError.missingToken }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try enc.encode(envelope)
        let content = String(data: jsonData, encoding: .utf8) ?? "{}"

        let gid = githubGistId.trimmingCharacters(in: .whitespacesAndNewlines)
        if gid.isEmpty {
            let body: [String: Any] = [
                "description": "Koma Encrypted Cloud Vault v2",
                "public": false,
                "files": [Self.vaultFilename: ["content": content]]
            ]
            var req = makeGitHubRequest(url: URL(string: "https://api.github.com/gists")!, method: "POST", token: token)
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let createdId = json["id"] as? String else {
                throw CloudSyncError.invalidResponse
            }
            githubGistId = createdId
        } else {
            let body: [String: Any] = [
                "files": [Self.vaultFilename: ["content": content]]
            ]
            var req = makeGitHubRequest(url: URL(string: "https://api.github.com/gists/\(gid)")!, method: "PATCH", token: token)
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (_, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw CloudSyncError.invalidResponse
            }
            if http.statusCode == 404 {
                // Gist was removed remotely; clear stale ID and create a fresh private gist.
                githubGistId = ""
                try await pushGistEnvelope(envelope)
                return
            }
            guard (200...299).contains(http.statusCode) else {
                throw CloudSyncError.httpError(http.statusCode, "GitHub Gist update failed (HTTP \(http.statusCode))")
            }
        }
    }

    private func makeGitHubRequest(url: URL, method: String, token: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Koma-iOS/2.0.0", forHTTPHeaderField: "User-Agent")
        if method == "POST" || method == "PATCH" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func fetchWorkerEnvelope(store: KomaStore) async throws -> KomaCloudVaultEnvelope? {
        guard let aniToken = store.auth.aniListToken, !aniToken.isEmpty else {
            throw CloudSyncError.httpError(401, "Sign in to AniList first to use the AniList Sync Worker.")
        }
        let base = workerURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/vault") else { throw CloudSyncError.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("Bearer \(aniToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CloudSyncError.invalidResponse }
        if http.statusCode == 404 { return nil }
        guard (200...299).contains(http.statusCode) else {
            throw CloudSyncError.httpError(http.statusCode, "Sync Worker returned HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(KomaCloudVaultEnvelope.self, from: data)
    }

    private func pushWorkerEnvelope(_ envelope: KomaCloudVaultEnvelope, store: KomaStore) async throws {
        guard let aniToken = store.auth.aniListToken, !aniToken.isEmpty else {
            throw CloudSyncError.httpError(401, "Sign in to AniList first to use the AniList Sync Worker.")
        }
        let base = workerURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/vault") else { throw CloudSyncError.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 15
        req.setValue("Bearer \(aniToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(envelope)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw CloudSyncError.httpError(code, "Sync Worker PUT failed")
        }
    }

    // MARK: - Snapshot & Restore All Settings, Secrets, Repos & History

    func buildPayload(from store: KomaStore) -> KomaCloudVaultPayload {
        let d = UserDefaults.standard
        func strMap(_ keys: [String]) -> [String: String] {
            var out: [String: String] = [:]
            for k in keys {
                if let val = d.object(forKey: k) {
                    out[k] = String(describing: val)
                }
            }
            return out
        }

        let playerKeys = [
            "koma_auto_skip_oped",
            KomaMetalVideoEngine.sharedDefaultsModeKey,
            KomaMetalVideoEngine.sharedDefaultsAmbientKey,
            "koma_seanime_prefer_dub",
            "koma_default_anime_player"
        ]
        let readerKeys = [
            "koma_webtoon_seamless",
            "koma_reader_autoscroll_speed",
            "koma_airpods_reader_mode",
            "koma_manga_shader_mode",
            "koma_manga_auto_trim",
            "koma_manga_tap_zone",
            "koma_manga_gaze_scroll"
        ]
        let privacyKeys = [
            "koma_privacy_app_lock",
            "koma_privacy_switcher_blur",
            "koma_privacy_incognito",
            "koma_privacy_hide_nsfw_vault",
            "koma_show_nsfw_content"
        ]
        let radarKeys = [
            "koma_radar_enabled"
        ]
        let cacheKeys = [
            "koma_cache_engine_cap_mb",
            "koma_cache_manga_prefetch_depth",
            "koma_commute_anime_count",
            "koma_commute_manga_count",
            "koma_cache_autopurge_90"
        ]
        let appearanceKeys = [
            "koma_selected_theme",
            "koma_theme_mode",
            "koma_animated_launch_screen"
        ]
        let extraKeys = [
            "koma_lan_fg_discovery",
            "koma_lan_device_name",
            "koma_lan_auto_accept_handoff",
            "koma_source_mode"
        ]

        let ai = KomaAIEngine.shared
        let aiEntries = ai.profiles.map { p in
            VaultAIProfileEntry(
                id: p.id.uuidString,
                name: p.name,
                provider: p.provider.rawValue,
                baseURL: p.baseURL,
                modelName: p.modelName,
                apiKey: ai.apiKey(for: p)
            )
        }

        let home = store.profileURLSummary(for: .homeWiFi)
        let remote = store.profileURLSummary(for: .remoteTailscale)
        let servers = VaultServersSnapshot(
            homeSeanimeURL: home.seanime,
            remoteSeanimeURL: remote.seanime,
            seanimeAuthToken: store.seanimeAuthToken,
            homeSuwayomiURL: home.suwayomi,
            remoteSuwayomiURL: remote.suwayomi,
            suwayomiUsername: store.suwayomiUsername,
            suwayomiPassword: store.suwayomiPassword,
            flareSolverrURL: d.string(forKey: "koma_flaresolverr_url") ?? "",
            pcBridgeURL: d.string(forKey: "koma_pc_bridge_manual_url") ?? "",
            pcBridgePIN: KeychainHelper.read(for: "koma_pc_bridge_pin") ?? ""
        )

        let secrets = VaultSecretsSnapshot(
            anilistToken: store.auth.aniListToken ?? "",
            anilistUserId: store.auth.aniListUserId ?? 0,
            anilistUsername: store.auth.aniListUsername ?? "",
            anilistClientId: store.aniListClientId,
            traktAccessToken: store.auth.traktToken ?? "",
            traktRefreshToken: KeychainHelper.read(for: "trakt_refresh_token") ?? "",
            traktClientId: store.traktClientId,
            traktClientSecret: store.traktClientSecret,
            traktUsername: store.auth.traktUsername ?? "",
            tmdbApiKey: store.tmdbApiKey,
            aiProfiles: aiEntries,
            primaryAiProfileId: ai.primaryProfileId?.uuidString ?? "",
            fallbackAiProfileId: ai.fallbackProfileId?.uuidString ?? "",
            aiPersona: ai.persona.rawValue,
            strictSpoilerShield: ai.strictSpoilerShield,
            servers: servers
        )

        let repos = VaultReposSnapshot(
            komaJsRepoUrls: store.directRepos.savedRepoURLs(),
            enabledDirectModuleIds: Array(store.directRepos.enabledModuleIds).sorted(),
            aniyomiAnimeRepoUrls: d.stringArray(forKey: "koma_aniyomi_repo_urls") ?? [],
            tachiyomiMangaRepoUrls: d.stringArray(forKey: "koma_tachiyomi_repo_urls") ?? []
        )

        let readHist: [String: VaultReadProgress] = Dictionary(
            uniqueKeysWithValues: store.library
                .filter { $0.category == .manga && $0.progress > 0 }
                .map { item in
                    (
                        item.id,
                        VaultReadProgress(
                            mediaId: item.id,
                            title: item.title,
                            chapterNumber: Double(item.progress),
                            pageIndex: 0,
                            updatedAtMs: Int64(item.updatedAt.timeIntervalSince1970 * 1000)
                        )
                    )
                }
        )

        let watchDTOs: [Int: VaultWatchRecordDTO] = Dictionary(
            uniqueKeysWithValues: store.watchHistory.allRecordsSnapshot().map { (aid, rec) in
                let epCompleted = rec.episodes[rec.lastEpisodeNumber]?.isCompleted ?? false
                return (
                    aid,
                    VaultWatchRecordDTO(
                        anilistId: rec.anilistId,
                        episodeNumber: rec.lastEpisodeNumber,
                        positionSeconds: rec.lastPositionSeconds,
                        durationSeconds: rec.durationSeconds,
                        completed: epCompleted,
                        preferredDub: rec.preferredAudio.lowercased() == "dub",
                        providerId: rec.preferredProvider,
                        updatedAtMs: Int64(rec.lastWatchedAt.timeIntervalSince1970 * 1000)
                    )
                )
            }
        )

        let remapDTOs = KomaUserVaultStore.shared.titleOverrides.values.map {
            VaultTitleRemappingDTO(
                anilistId: $0.anilistId,
                anilistTitle: $0.anilistTitle,
                customSearchTitle: $0.customSearchTitle,
                updatedAtMs: Int64($0.updatedAt.timeIntervalSince1970 * 1000)
            )
        }
        let shelfDTOs = KomaUserVaultStore.shared.shelves.map {
            VaultCustomShelfDTO(
                id: $0.id.uuidString,
                name: $0.name,
                symbolName: $0.symbolName,
                itemIds: $0.itemIds,
                createdAtMs: Int64($0.createdAt.timeIntervalSince1970 * 1000)
            )
        }
        let scrapDTOs = KomaUserVaultStore.shared.scrapbookClips.map {
            VaultScrapbookClipDTO(
                id: $0.id.uuidString,
                title: $0.title,
                chapterLabel: $0.chapterLabel,
                pageNumber: $0.pageNumber,
                imagePath: $0.imageFilename,
                createdAtMs: Int64($0.createdAt.timeIntervalSince1970 * 1000),
                note: $0.note
            )
        }

        return KomaCloudVaultPayload(
            format: "koma_backup_v2",
            schemaVersion: 2,
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            deviceName: localDeviceName,
            platform: "ios",
            settings: VaultSettingsSnapshot(
                player: strMap(playerKeys),
                reader: strMap(readerKeys),
                privacy: strMap(privacyKeys),
                radar: strMap(radarKeys),
                cache: strMap(cacheKeys),
                appearance: strMap(appearanceKeys),
                extra: strMap(extraKeys)
            ),
            secrets: secrets,
            repos: repos,
            titleRemappings: remapDTOs,
            customShelves: shelfDTOs,
            watchHistory: watchDTOs,
            readHistory: readHist,
            scrapbookMetadata: scrapDTOs,
            legacyCoreSyncJson: store.exportSyncJSON()
        )
    }

    func applyPayload(_ payload: KomaCloudVaultPayload, to store: KomaStore, merge: Bool) async {
        let d = UserDefaults.standard
        let allSettings = [
            payload.settings.player,
            payload.settings.reader,
            payload.settings.privacy,
            payload.settings.radar,
            payload.settings.cache,
            payload.settings.appearance,
            payload.settings.extra
        ]
        for group in allSettings {
            for (k, v) in group {
                let lower = v.lowercased()
                if lower == "true" {
                    d.set(true, forKey: k)
                } else if lower == "false" {
                    d.set(false, forKey: k)
                } else if let intVal = Int(v) {
                    d.set(intVal, forKey: k)
                } else if let dblVal = Double(v) {
                    d.set(dblVal, forKey: k)
                } else {
                    d.set(v, forKey: k)
                }
            }
        }

        let s = payload.secrets
        if !s.anilistClientId.isEmpty { store.aniListClientId = s.anilistClientId }
        if !s.anilistToken.isEmpty {
            KeychainHelper.save(s.anilistToken, for: "anilist_token")
            store.auth.aniListToken = s.anilistToken
        }
        if s.anilistUserId > 0 && !s.anilistUsername.isEmpty {
            store.auth.saveAniListUser(id: s.anilistUserId, name: s.anilistUsername)
        }
        if !s.traktClientId.isEmpty { store.traktClientId = s.traktClientId }
        if !s.traktClientSecret.isEmpty { store.traktClientSecret = s.traktClientSecret }
        if !s.traktAccessToken.isEmpty {
            KeychainHelper.save(s.traktAccessToken, for: "trakt_token")
            store.auth.traktToken = s.traktAccessToken
        }
        if !s.traktRefreshToken.isEmpty {
            KeychainHelper.save(s.traktRefreshToken, for: "trakt_refresh_token")
        }
        if !s.traktUsername.isEmpty { store.auth.saveTraktUsername(s.traktUsername) }
        if !s.tmdbApiKey.isEmpty { store.tmdbApiKey = s.tmdbApiKey }

        let ai = KomaAIEngine.shared
        for entry in s.aiProfiles {
            let uuid = UUID(uuidString: entry.id) ?? UUID()
            let provider = KomaAIProviderType(rawValue: entry.provider) ?? .cloudOpenAICompatible
            let profile = KomaAIProfile(
                id: uuid,
                name: entry.name,
                provider: provider,
                baseURL: entry.baseURL,
                modelName: entry.modelName,
                keychainKeyId: "koma_ai_key_\(uuid.uuidString)"
            )
            ai.upsertProfile(profile)
            if !entry.apiKey.isEmpty {
                ai.setAPIKey(entry.apiKey, for: profile)
            }
        }
        if let pId = UUID(uuidString: s.primaryAiProfileId) { ai.primaryProfileId = pId }
        if let fId = UUID(uuidString: s.fallbackAiProfileId) { ai.fallbackProfileId = fId }
        if let persona = KomaAIPersona(rawValue: s.aiPersona) { ai.persona = persona }
        ai.strictSpoilerShield = s.strictSpoilerShield

        let srv = s.servers
        if !srv.homeSeanimeURL.isEmpty {
            KeychainHelper.save(srv.homeSeanimeURL, for: "cfg_seanime_url_home")
        }
        if !srv.remoteSeanimeURL.isEmpty {
            KeychainHelper.save(srv.remoteSeanimeURL, for: "cfg_seanime_url_remote")
        }
        if !srv.seanimeAuthToken.isEmpty { store.seanimeAuthToken = srv.seanimeAuthToken }
        if !srv.homeSuwayomiURL.isEmpty {
            KeychainHelper.save(srv.homeSuwayomiURL, for: "cfg_suwayomi_url_home")
        }
        if !srv.remoteSuwayomiURL.isEmpty {
            KeychainHelper.save(srv.remoteSuwayomiURL, for: "cfg_suwayomi_url_remote")
        }
        store.switchServerProfile(to: store.activeServerProfile)
        if !srv.suwayomiUsername.isEmpty { store.suwayomiUsername = srv.suwayomiUsername }
        if !srv.suwayomiPassword.isEmpty { store.suwayomiPassword = srv.suwayomiPassword }
        if !srv.flareSolverrURL.isEmpty { d.set(srv.flareSolverrURL, forKey: "koma_flaresolverr_url") }
        if !srv.pcBridgeURL.isEmpty { d.set(srv.pcBridgeURL, forKey: "koma_pc_bridge_manual_url") }
        if !srv.pcBridgePIN.isEmpty { KeychainHelper.save(srv.pcBridgePIN, for: "koma_pc_bridge_pin") }

        await store.directRepos.mergeFromCloudSync(
            repoURLs: payload.repos.komaJsRepoUrls,
            enabledIds: payload.repos.enabledDirectModuleIds
        )
        d.set(payload.repos.aniyomiAnimeRepoUrls, forKey: "koma_aniyomi_repo_urls")
        d.set(payload.repos.tachiyomiMangaRepoUrls, forKey: "koma_tachiyomi_repo_urls")

        let vaultStore = KomaUserVaultStore.shared
        for ov in payload.titleRemappings {
            vaultStore.setTitleOverride(
                anilistId: ov.anilistId,
                anilistTitle: ov.anilistTitle,
                customSearchTitle: ov.customSearchTitle
            )
        }
        for shelf in payload.customShelves {
            if !vaultStore.shelves.contains(where: { $0.name.caseInsensitiveCompare(shelf.name) == .orderedSame }) {
                vaultStore.addItems(shelf.itemIds, toShelfNamed: shelf.name, symbolName: shelf.symbolName)
            } else if merge {
                vaultStore.addItems(shelf.itemIds, toShelfNamed: shelf.name, symbolName: shelf.symbolName)
            }
        }

        var convertedWatch: [Int: LocalAnimeWatchRecord] = [:]
        for (aid, dto) in payload.watchHistory {
            let updatedAt = Date(timeIntervalSince1970: Double(dto.updatedAtMs) / 1000.0)
            let epProg = LocalEpisodeProgress(
                positionSeconds: dto.positionSeconds,
                durationSeconds: dto.durationSeconds,
                isCompleted: dto.completed,
                updatedAt: updatedAt
            )
            let rec = LocalAnimeWatchRecord(
                anilistId: aid,
                malId: nil,
                title: store.library.first(where: { $0.anilistId == aid })?.title ?? "Anime #\(aid)",
                coverImageURL: store.library.first(where: { $0.anilistId == aid })?.coverURL,
                bannerImageURL: nil,
                accentHex: nil,
                totalEpisodes: nil,
                lastEpisodeNumber: dto.episodeNumber,
                lastEpisodeTitle: nil,
                lastPositionSeconds: dto.positionSeconds,
                durationSeconds: dto.durationSeconds,
                lastWatchedAt: updatedAt,
                preferredAudio: dto.preferredDub ? "dub" : "sub",
                preferredProvider: dto.providerId,
                episodes: [dto.episodeNumber: epProg]
            )
            convertedWatch[aid] = rec
        }
        if !convertedWatch.isEmpty {
            _ = store.watchHistory.mergeRemoteRecords(convertedWatch)
        }

        if let legacy = payload.legacyCoreSyncJson, !legacy.isEmpty {
            _ = store.importSyncJSON(legacy)
        }
    }
}
