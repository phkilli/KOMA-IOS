import Foundation
import LocalAuthentication
import Observation
import SwiftUI

@MainActor
@Observable
final class PrivacyVaultManager {
    static let shared = PrivacyVaultManager()

    var requireBiometricForApp: Bool {
        didSet { UserDefaults.standard.set(requireBiometricForApp, forKey: "koma_privacy_app_lock") }
    }
    var blurInAppSwitcher: Bool {
        didSet { UserDefaults.standard.set(blurInAppSwitcher, forKey: "koma_privacy_switcher_blur") }
    }
    var incognitoMode: Bool {
        didSet { UserDefaults.standard.set(incognitoMode, forKey: "koma_privacy_incognito") }
    }
    var hideNSFWInPrivateVault: Bool {
        didSet { UserDefaults.standard.set(hideNSFWInPrivateVault, forKey: "koma_privacy_hide_nsfw_vault") }
    }

    private(set) var isAppUnlocked: Bool = true
    private(set) var isVaultUnlocked: Bool = false
    private(set) var vaultedItemIds: Set<String> = []
    private(set) var lastAuthError: String? = nil

    @ObservationIgnored private let vaultedIdsKey = "koma_privacy_vaulted_ids"

    private init() {
        let d = UserDefaults.standard
        self.requireBiometricForApp = d.bool(forKey: "koma_privacy_app_lock")
        if d.object(forKey: "koma_privacy_switcher_blur") == nil {
            self.blurInAppSwitcher = true
        } else {
            self.blurInAppSwitcher = d.bool(forKey: "koma_privacy_switcher_blur")
        }
        self.incognitoMode = d.bool(forKey: "koma_privacy_incognito")
        self.hideNSFWInPrivateVault = d.bool(forKey: "koma_privacy_hide_nsfw_vault")
        self.vaultedItemIds = Set(d.stringArray(forKey: vaultedIdsKey) ?? [])
        self.isAppUnlocked = !requireBiometricForApp
    }

    func isHiddenByVault(_ item: MediaItem) -> Bool {
        guard !isVaultUnlocked else { return false }
        if vaultedItemIds.contains(item.id) { return true }
        if hideNSFWInPrivateVault && item.isNSFW { return true }
        return false
    }

    func isInPrivateVault(_ itemId: String) -> Bool {
        vaultedItemIds.contains(itemId)
    }

    func togglePrivateVault(for itemId: String) {
        if vaultedItemIds.contains(itemId) {
            vaultedItemIds.remove(itemId)
        } else {
            vaultedItemIds.insert(itemId)
        }
        UserDefaults.standard.set(Array(vaultedItemIds), forKey: vaultedIdsKey)
    }

    func lockAllOnBackground() {
        isVaultUnlocked = false
        if requireBiometricForApp {
            isAppUnlocked = false
        }
    }

    func unlockApp() async -> Bool {
        let ok = await authenticate(reason: "Unlock Koma")
        if ok {
            isAppUnlocked = true
        }
        return ok
    }

    func unlockVault() async -> Bool {
        let ok = await authenticate(reason: "Unlock Koma Private Vault")
        if ok {
            isVaultUnlocked = true
        }
        return ok
    }

    func lockVault() {
        isVaultUnlocked = false
    }

    private func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var err: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            lastAuthError = err?.localizedDescription ?? "Biometric or passcode authentication unavailable."
            return true
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            lastAuthError = nil
            return success
        } catch {
            lastAuthError = error.localizedDescription
            return false
        }
    }
}
