import SwiftUI
import UIKit

// MARK: - Prominent "Sign In & Sync Everything" Card

struct KomaSignInAndSyncCard: View {
    @EnvironmentObject var store: KomaStore
    @State private var vault = KomaCloudVaultService.shared
    @State private var showSetupSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: vault.isConfigured ? "checkmark.icloud.fill" : "icloud.and.arrow.up.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign In & Sync Everything")
                        .font(.headline.weight(.bold))
                    Text(vault.isConfigured
                         ? "\(vault.backend.rawValue) · \(vault.lastSyncedSummary)"
                         : "Zero-knowledge AES-256-GCM vault for APIs, repos, shelves & history")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }

            if let err = vault.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Button {
                    showSetupSheet = true
                } label: {
                    Text(vault.isConfigured ? "Configure Vault" : "Set Up Cloud Vault")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                if vault.isConfigured {
                    Button {
                        Task { await vault.syncNow(store: store, promptOnConflict: true) }
                    } label: {
                        HStack(spacing: 6) {
                            if vault.isSyncing {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text("Sync Now")
                        }
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(vault.isSyncing)
                }
            }
        }
        .padding(16)
        .komaLiquidGlass(.elevatedCard, tint: store.selectedTheme.accentColor)
        .sheet(isPresented: $showSetupSheet) {
            KomaCloudVaultSetupSheet().environmentObject(store)
        }
    }
}

// MARK: - Cloud Vault Setup Sheet

struct KomaCloudVaultSetupSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @State private var vault = KomaCloudVaultService.shared
    @State private var patInput = ""
    @State private var passphraseInput = ""
    @State private var ghClientIdInput = ""
    @State private var workerURLInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Vault Backend", selection: $vault.backend) {
                        ForEach(KomaCloudVaultBackend.allCases) { b in
                            Text(b.rawValue).tag(b)
                        }
                    }
                    Toggle("Auto-Sync (15s debounce)", isOn: $vault.autoSyncEnabled)
                }

                Section {
                    SecureField("Sync Passphrase (encrypts vault locally)", text: $passphraseInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Zero-Knowledge Encryption")
                } footer: {
                    Text("Derived via PBKDF2-HMAC-SHA256 (100,000 rounds) + AES-256-GCM. Use the exact same passphrase on iOS, Android, and Windows PC.")
                }

                if vault.backend == .githubGist {
                    Section("GitHub Secret Gist") {
                        SecureField("GitHub PAT (gist scope)", text: $patInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("Or GitHub OAuth Client ID (Device Flow)", text: $ghClientIdInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if let flow = vault.deviceFlowState {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Enter code on GitHub:")
                                    .font(.caption.weight(.semibold))
                                Text(flow.userCode)
                                    .font(.title2.weight(.black).monospaced())
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                HStack(spacing: 10) {
                                    Button("Copy & Open GitHub") {
                                        UIPasteboard.general.string = flow.userCode
                                        if let url = URL(string: flow.verificationURI) {
                                            UIApplication.shared.open(url)
                                        }
                                    }
                                    .font(.caption.weight(.bold))
                                    Button("Cancel", role: .destructive) {
                                        vault.cancelGitHubDeviceFlow()
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 4)
                        } else {
                            Button("Sign In with GitHub Device Flow") {
                                saveDraftFields()
                                Task { await vault.startGitHubDeviceFlow(clientId: ghClientIdInput, store: store) }
                            }
                            .disabled(ghClientIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                } else {
                    Section {
                        TextField("Cloudflare Worker URL (https://...workers.dev)", text: $workerURLInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    } header: {
                        Text("AniList-Linked Sync Worker")
                    } footer: {
                        Text("Automatically restores and pushes your encrypted vault whenever you sign in with AniList.")
                    }
                }

                Section("Status & Actions") {
                    LabeledContent("Last Synced", value: vault.lastSyncedSummary)
                    if let msg = vault.statusMessage {
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                    }
                    if let err = vault.errorMessage {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }

                    Button {
                        saveDraftFields()
                        Task { await vault.syncNow(store: store, promptOnConflict: true) }
                    } label: {
                        HStack {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .fontWeight(.bold)
                            Spacer()
                            if vault.isSyncing { ProgressView() }
                        }
                    }
                    .disabled(vault.isSyncing)

                    Button {
                        saveDraftFields()
                        Task { await vault.pushOnly(store: store) }
                    } label: {
                        Label("Force Push Local Vault to Cloud", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(vault.isSyncing)
                }
            }
            .navigationTitle("Koma Cloud Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveDraftFields()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                passphraseInput = vault.syncPassphrase
                patInput = vault.githubToken
                ghClientIdInput = vault.githubOAuthClientId
                workerURLInput = vault.workerURL
            }
        }
    }

    private func saveDraftFields() {
        vault.syncPassphrase = passphraseInput
        vault.githubToken = patInput
        vault.githubOAuthClientId = ghClientIdInput
        vault.workerURL = workerURLInput
    }
}

// MARK: - Conflict Resolution Prompt

struct CloudVaultConflictSheet: View {
    @EnvironmentObject var store: KomaStore
    let conflict: CloudVaultConflict
    @State private var vault = KomaCloudVaultService.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.icloud.fill")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(store.selectedTheme.accentColor)

                Text("Cloud Vault Conflict")
                    .font(.title2.weight(.black))

                Text("Your cloud vault was updated by \(conflict.remoteDeviceName) (\(conflict.remotePlatform)). Choose how to reconcile local changes:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 12) {
                    Button {
                        Task { await vault.resolveConflict(.merge, store: store) }
                    } label: {
                        Text("Merge Cloud & Local (Recommended)")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await vault.resolveConflict(.useCloud, store: store) }
                    } label: {
                        Text("Use Cloud Vault")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        Task { await vault.resolveConflict(.overwriteCloud, store: store) }
                    } label: {
                        Text("Overwrite Cloud with Local")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
