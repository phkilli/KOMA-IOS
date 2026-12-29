import AVFoundation
import Foundation
import Observation
import UIKit

// MARK: - 1. Pause-Screen "Who's That VA?" Service

struct VoiceActorCharacterEntry: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let characterName: String
    let characterImageURL: String?
    let role: String
    let vaId: Int
    let vaName: String
    let vaLanguage: String
    let vaImageURL: String?
    let otherRoles: [VoiceActorOtherRole]
}

struct VoiceActorOtherRole: Codable, Hashable, Identifiable, Sendable {
    var id: String { "\(mediaId)-\(characterName)" }
    let mediaId: Int
    let mediaTitle: String
    let characterName: String
}

actor VoiceActorCatalogService {
    static let shared = VoiceActorCatalogService()
    private var cache: [Int: [VoiceActorCharacterEntry]] = [:]

    func fetchCast(anilistId: Int) async -> [VoiceActorCharacterEntry] {
        if let cached = cache[anilistId] {
            return cached
        }
        guard anilistId > 0, let url = URL(string: "https://graphql.anilist.co") else { return [] }

        let query = """
        query ($id: Int) {
          Media(id: $id, type: ANIME) {
            characters(sort: [ROLE, RELEVANCE], perPage: 16) {
              edges {
                role
                node {
                  id
                  name { full }
                  image { medium }
                }
                voiceActors {
                  id
                  languageV2
                  name { full }
                  image { medium }
                  characterMedia(sort: POPULARITY_DESC, perPage: 10) {
                    edges {
                      characters { name { full } }
                      node { id title { english romaji } }
                    }
                  }
                }
              }
            }
          }
        }
        """

        let body: [String: Any] = ["query": query, "variables": ["id": anilistId]]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let media = dataObj["Media"] as? [String: Any],
              let chars = media["characters"] as? [String: Any],
              let edges = chars["edges"] as? [[String: Any]] else {
            return []
        }

        var entries: [VoiceActorCharacterEntry] = []
        for edge in edges {
            let role = (edge["role"] as? String) ?? "SUPPORTING"
            let node = edge["node"] as? [String: Any]
            let charId = (node?["id"] as? Int) ?? 0
            let charName = ((node?["name"] as? [String: Any])?["full"] as? String) ?? "Character"
            let charImg = (node?["image"] as? [String: Any])?["medium"] as? String
            let actors = (edge["voiceActors"] as? [[String: Any]]) ?? []

            for actor in actors {
                let langRaw = ((actor["languageV2"] as? String) ?? "").uppercased()
                guard langRaw == "JAPANESE" || langRaw == "ENGLISH" else { continue }
                let vaId = (actor["id"] as? Int) ?? 0
                let vaName = ((actor["name"] as? [String: Any])?["full"] as? String) ?? "Unknown VA"
                let vaImg = (actor["image"] as? [String: Any])?["medium"] as? String

                var others: [VoiceActorOtherRole] = []
                if let cm = actor["characterMedia"] as? [String: Any],
                   let cmEdges = cm["edges"] as? [[String: Any]] {
                    for cmEdge in cmEdges {
                        guard let mNode = cmEdge["node"] as? [String: Any],
                              let mId = mNode["id"] as? Int, mId != anilistId else { continue }
                        let tDict = mNode["title"] as? [String: Any]
                        let mTitle = (tDict?["english"] as? String) ?? (tDict?["romaji"] as? String) ?? ""
                        let cArr = cmEdge["characters"] as? [[String: Any]]
                        let cName = ((cArr?.first?["name"] as? [String: Any])?["full"] as? String) ?? ""
                        if !mTitle.isEmpty {
                            others.append(VoiceActorOtherRole(mediaId: mId, mediaTitle: mTitle, characterName: cName))
                        }
                    }
                }

                entries.append(VoiceActorCharacterEntry(
                    id: "\(charId)-\(vaId)-\(langRaw)",
                    characterName: charName,
                    characterImageURL: charImg,
                    role: role,
                    vaId: vaId,
                    vaName: vaName,
                    vaLanguage: langRaw,
                    vaImageURL: vaImg,
                    otherRoles: others
                ))
            }
        }

        cache[anilistId] = entries
        return entries
    }
}

// MARK: - 2. trace.moe 1-Tap Scene & Clip Finder

struct TraceMoeMatch: Identifiable, Hashable, Sendable {
    let id = UUID()
    let anilistId: Int
    let title: String
    let episode: Int
    let timestampSeconds: Double
    let similarity: Double
    let previewVideoURL: String?
    let previewImageURL: String?
}

enum TraceMoeService {
    static func search(imageData: Data) async throws -> [TraceMoeMatch] {
        guard let url = URL(string: "https://api.trace.moe/search?anilistInfo&cutBorders") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.httpBody = imageData

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["result"] as? [[String: Any]] else {
            return []
        }

        return list.prefix(6).compactMap { item in
            let sim = (item["similarity"] as? Double) ?? 0
            let fromSec = (item["from"] as? Double) ?? 0
            let epVal: Int
            if let eInt = item["episode"] as? Int {
                epVal = eInt
            } else if let eStr = item["episode"] as? String, let parsed = Int(eStr) {
                epVal = parsed
            } else {
                epVal = 1
            }

            let alObj = item["anilist"] as? [String: Any]
            let alId = (alObj?["id"] as? Int) ?? (item["anilist"] as? Int) ?? 0
            let titles = alObj?["title"] as? [String: Any]
            let title = (titles?["english"] as? String)
                ?? (titles?["romaji"] as? String)
                ?? (item["filename"] as? String)
                ?? "Matched Anime"

            return TraceMoeMatch(
                anilistId: alId,
                title: title,
                episode: max(1, epVal),
                timestampSeconds: max(0, fromSec),
                similarity: sim,
                previewVideoURL: item["video"] as? String,
                previewImageURL: item["image"] as? String
            )
        }
    }
}

// MARK: - 3. OP/ED Song Finder (AnimeThemes) + Filler Episode Tagger

struct AnimeThemeSong: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String // "OP1", "ED1", etc.
    let title: String
    let artist: String

    var appleMusicSearchURL: URL? {
        let q = "\(title) \(artist)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://music.apple.com/search?term=\(q)")
    }

    var spotifySearchURL: URL? {
        let q = "\(title) \(artist)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://open.spotify.com/search/\(q)")
    }
}

enum EpisodeCanonTag: String, Codable, Sendable {
    case canon = "Canon"
    case mixed = "Mixed"
    case filler = "Filler"
}

actor AnimeThemesAndFillerService {
    static let shared = AnimeThemesAndFillerService()
    private var themesCache: [String: [AnimeThemeSong]] = [:]

    func fetchThemeSongs(animeTitle: String) async -> [AnimeThemeSong] {
        let key = animeTitle.lowercased()
        if let cached = themesCache[key] { return cached }
        guard let encoded = animeTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.animethemes.moe/anime?filter[name]=\(encoded)&include=animethemes.song.artists&page[size]=1") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let animeArr = root["anime"] as? [[String: Any]],
              let first = animeArr.first,
              let themes = first["animethemes"] as? [[String: Any]] else {
            return []
        }

        let mapped: [AnimeThemeSong] = themes.compactMap { t in
            let slug = (t["slug"] as? String) ?? "Theme"
            let song = t["song"] as? [String: Any]
            let title = (song?["title"] as? String) ?? ""
            guard !title.isEmpty else { return nil }
            let artists = (song?["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            return AnimeThemeSong(
                id: "\(slug)-\(title)",
                kind: slug,
                title: title,
                artist: artists.isEmpty ? animeTitle : artists.joined(separator: ", ")
            )
        }
        themesCache[key] = mapped
        return mapped
    }

    nonisolated static func classifyEpisode(title: String?) -> EpisodeCanonTag {
        guard let t = title?.lowercased(), !t.isEmpty else { return .canon }
        if t.contains("recap") || t.contains("special") || t.contains("summary") || t.contains("filler") || t.contains("digest") {
            return .filler
        }
        if t.contains("ova") || t.contains("interlude") || t.contains("extra") {
            return .mixed
        }
        return .canon
    }
}

// MARK: - 4. Audio EQ Presets, Custom Intro Skip Memory & Per-Show Preferences

enum KomaAudioEQPreset: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard"
    case nightDialogue = "Night Mode Dialogue"
    case ostAcoustic = "OST / Acoustic"
    case bassBoost = "Bass Boost"

    var id: String { rawValue }

    var default10BandGains: [Float] {
        switch self {
        case .standard: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .nightDialogue: return [-4, -3, -1, 2, 4, 5, 4, 2, -1, -2]
        case .ostAcoustic: return [1, 2, 1, 0, 1, 2, 3, 3, 2, 2]
        case .bassBoost: return [6, 5, 4, 2, 0, 0, 0, 1, 1, 1]
        }
    }
}

enum KomaSleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case min15 = 15
    case min30 = 30
    case min45 = 45
    case endOfEpisode = -1

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .min15: return "15 min"
        case .min30: return "30 min"
        case .min45: return "45 min"
        case .endOfEpisode: return "End of Episode"
        }
    }
}

@MainActor
@Observable
final class PlayerPreferencesEngine {
    static let shared = PlayerPreferencesEngine()

    var audioEQPreset: KomaAudioEQPreset {
        didSet {
            UserDefaults.standard.set(audioEQPreset.rawValue, forKey: "koma_audio_eq_preset")
            eqBands = audioEQPreset.default10BandGains
        }
    }
    var eqBands: [Float] = Array(repeating: 0, count: 10)
    var warnOnFiller: Bool {
        didSet { UserDefaults.standard.set(warnOnFiller, forKey: "koma_warn_on_filler") }
    }
    var upNextCountdownSeconds: Int {
        didSet { UserDefaults.standard.set(min(max(upNextCountdownSeconds, 3), 20), forKey: "koma_upnext_seconds") }
    }
    var subtitleOffsetSeconds: Double = 0.0

    @ObservationIgnored private var customIntroOffsets: [String: Double] = [:]
    @ObservationIgnored private var perShowPreferredQuality: [String: String] = [:]

    private init() {
        let d = UserDefaults.standard
        let eqRaw = d.string(forKey: "koma_audio_eq_preset") ?? KomaAudioEQPreset.standard.rawValue
        let parsedEQ = KomaAudioEQPreset(rawValue: eqRaw) ?? .standard
        self.audioEQPreset = parsedEQ
        self.eqBands = parsedEQ.default10BandGains
        self.warnOnFiller = d.bool(forKey: "koma_warn_on_filler")
        let savedUpNext = d.integer(forKey: "koma_upnext_seconds")
        self.upNextCountdownSeconds = savedUpNext > 0 ? savedUpNext : 10
        self.customIntroOffsets = (d.dictionary(forKey: "koma_custom_intro_skips") as? [String: Double]) ?? [:]
        self.perShowPreferredQuality = (d.dictionary(forKey: "koma_show_pref_quality") as? [String: String]) ?? [:]
    }

    func customSkipSeconds(for anilistId: Int?) -> Double {
        guard let anilistId else { return 85 }
        return customIntroOffsets[String(anilistId)] ?? 85
    }

    func saveCustomSkipSeconds(_ seconds: Double, for anilistId: Int?) {
        guard let anilistId else { return }
        customIntroOffsets[String(anilistId)] = min(max(seconds, 15), 180)
        UserDefaults.standard.set(customIntroOffsets, forKey: "koma_custom_intro_skips")
    }

    func preferredQuality(for anilistId: Int?) -> String? {
        guard let anilistId else { return nil }
        return perShowPreferredQuality[String(anilistId)]
    }

    func setPreferredQuality(_ quality: String, for anilistId: Int?) {
        guard let anilistId else { return }
        perShowPreferredQuality[String(anilistId)] = quality
        UserDefaults.standard.set(perShowPreferredQuality, forKey: "koma_show_pref_quality")
    }
}
