import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

enum KeychainHelper {
    private static let service = "com.koma.tracker.keychain"

    static func save(_ value: String, for key: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)

        var newItem = query
        newItem[kSecValueData as String] = data
        SecItemAdd(newItem as CFDictionary, nil)
    }

    static func read(for key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }

    static func delete(for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class AuthManager: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var aniListToken: String?
    @Published var traktToken: String?
    @Published var aniListUserId: Int?
    @Published var aniListUsername: String?
    @Published var traktUsername: String?
    @Published var authError: String?

    private var activeSession: ASWebAuthenticationSession?

    override init() {
        super.init()
        aniListToken = KeychainHelper.read(for: "anilist_token")
        traktToken = KeychainHelper.read(for: "trakt_token")
        aniListUsername = UserDefaults.standard.string(forKey: "anilist_username")
        traktUsername = UserDefaults.standard.string(forKey: "trakt_username")
        let savedId = UserDefaults.standard.integer(forKey: "anilist_userid")
        aniListUserId = savedId > 0 ? savedId : nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }

    func loginAniList(clientId: String) async -> Bool {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            authError = "Enter your AniList Client ID in Settings first."
            return false
        }

        let urlString = "https://anilist.co/api/v2/oauth/authorize?client_id=\(trimmed)&response_type=token"
        guard let url = URL(string: urlString) else { return false }

        do {
            let callbackURL = try await startWebAuth(url: url)
            guard let fragment = callbackURL.fragment else {
                authError = "AniList did not return an access token."
                return false
            }
            let params = parseParams(fragment)
            guard let token = params["access_token"], !token.isEmpty else {
                authError = "Could not parse AniList token."
                return false
            }
            KeychainHelper.save(token, for: "anilist_token")
            aniListToken = token
            authError = nil
            return true
        } catch {
            if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                authError = "AniList login failed: \(error.localizedDescription)"
            }
            return false
        }
    }

    func loginTrakt(clientId: String, clientSecret: String = "") async -> Bool {
        let id = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            authError = "Enter your Trakt Client ID in Settings first."
            return false
        }

        let codeVerifier = generateCodeVerifier()
        let codeChallenge = generateCodeChallenge(from: codeVerifier)

        var components = URLComponents(string: "https://auth.trakt.tv/oauth/authorize")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "redirect_uri", value: AppConfig.traktRedirectURI),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components?.url else { return false }

        do {
            let callbackURL = try await startWebAuth(url: url)
            guard let callbackComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                  let code = callbackComponents.queryItems?.first(where: { $0.name == "code" })?.value else {
                authError = "Trakt did not return an authorization code."
                return false
            }

            let token = try await exchangeTraktCode(
                code: code,
                clientId: id,
                clientSecret: secret,
                codeVerifier: codeVerifier
            )
            KeychainHelper.save(token, for: "trakt_token")
            traktToken = token
            authError = nil
            return true
        } catch {
            if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                authError = "Trakt login failed: \(error.localizedDescription)"
            }
            return false
        }
    }

    func logoutAniList() {
        KeychainHelper.delete(for: "anilist_token")
        UserDefaults.standard.removeObject(forKey: "anilist_username")
        UserDefaults.standard.removeObject(forKey: "anilist_userid")
        aniListToken = nil
        aniListUsername = nil
        aniListUserId = nil
    }

    func logoutTrakt() {
        KeychainHelper.delete(for: "trakt_token")
        UserDefaults.standard.removeObject(forKey: "trakt_username")
        traktToken = nil
        traktUsername = nil
