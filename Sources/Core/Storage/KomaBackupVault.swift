import Foundation
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Custom Smart Shelves

struct KomaCustomShelf: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var symbolName: String
    var itemIds: [String]
    var createdAt: Date
}

// MARK: - Cross-Source Title Override

struct CrossSourceTitleOverride: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(anilistId)" }
    let anilistId: Int
    let anilistTitle: String
    var customSearchTitle: String
    var updatedAt: Date
}

// MARK: - Panel Scrapbook Clip

struct ScrapbookClipItem: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let chapterLabel: String
    let pageNumber: Int
    let imageFilename: String
    let createdAt: Date
    var note: String?
}

// MARK: - .komabackup Zero-Server Vault Schema

struct KomaBackupBundle: Codable, Sendable {
    var schemaVersion: Int = 2
    var exportedAt: Date
    var appVersion: String
    var coreSyncJSON: String?
    var titleOverrides: [CrossSourceTitleOverride]
    var customShelves: [KomaCustomShelf]
    var scrapbookClips: [ScrapbookClipItem]
    var settingsSnapshot: [String: String]
    var optionalAPIKeys: [String: String]?
}

extension UTType {
    static let komaBackup = UTType(exportedAs: "com.koma.backup", conformingTo: .json)
}

struct KomaBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .komaBackup] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Unified Vault Store (Shelves + Remapper + Scrapbook + .komabackup)

@MainActor
@Observable
final class KomaUserVaultStore {
    static let shared = KomaUserVaultStore()

    private(set) var shelves: [KomaCustomShelf] = []
    private(set) var titleOverrides: [Int: CrossSourceTitleOverride] = [:]
    private(set) var scrapbookClips: [ScrapbookClipItem] = []

    @ObservationIgnored private let shelvesURL: URL
    @ObservationIgnored private let overridesURL: URL
    @ObservationIgnored private let scrapbookDir: URL
    @ObservationIgnored private let scrapbookManifestURL: URL

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory

        self.shelvesURL = appSupport.appendingPathComponent("KomaCustomShelves.json")
        self.overridesURL = appSupport.appendingPathComponent("KomaTitleOverrides.json")
        self.scrapbookDir = docs.appendingPathComponent("KomaPanelScrapbook", isDirectory: true)
        self.scrapbookManifestURL = scrapbookDir.appendingPathComponent("manifest.json")

        try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try? fm.createDirectory(at: scrapbookDir, withIntermediateDirectories: true)

        loadAll()
    }

    // MARK: - Custom Shelves

    func createShelf(name: String, symbolName: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let shelf = KomaCustomShelf(
            id: UUID(),
            name: clean,
            symbolName: symbolName.isEmpty ? "folder.fill" : symbolName,
            itemIds: [],
            createdAt: Date()
        )
        shelves.append(shelf)
        saveShelves()
    }

    func deleteShelf(id: UUID) {
        shelves.removeAll { $0.id == id }
        saveShelves()
    }

    func toggleItem(_ itemId: String, inShelf shelfId: UUID) {
        guard let idx = shelves.firstIndex(where: { $0.id == shelfId }) else { return }
        if shelves[idx].itemIds.contains(itemId) {
            shelves[idx].itemIds.removeAll { $0 == itemId }
        } else {
            shelves[idx].itemIds.append(itemId)
        }
        saveShelves()
    }

    func addItems(_ itemIds: [String], toShelfNamed name: String, symbolName: String = "sparkles") {
        if let idx = shelves.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            for id in itemIds where !shelves[idx].itemIds.contains(id) {
                shelves[idx].itemIds.append(id)
            }
        } else {
            shelves.append(KomaCustomShelf(
                id: UUID(),
                name: name,
                symbolName: symbolName,
                itemIds: Array(Set(itemIds)),
                createdAt: Date()
            ))
        }
        saveShelves()
    }

    func shelvesContaining(_ itemId: String) -> [KomaCustomShelf] {
        shelves.filter { $0.itemIds.contains(itemId) }
    }

    // MARK: - Cross-Source Title Remapper

    func customTitle(for anilistId: Int?) -> String? {
        guard let anilistId else { return nil }
        return titleOverrides[anilistId]?.customSearchTitle
    }

    func setTitleOverride(anilistId: Int, anilistTitle: String, customSearchTitle: String) {
        let clean = customSearchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            titleOverrides.removeValue(forKey: anilistId)
        } else {
            titleOverrides[anilistId] = CrossSourceTitleOverride(
                anilistId: anilistId,
                anilistTitle: anilistTitle,
                customSearchTitle: clean,
                updatedAt: Date()
            )
        }
        saveOverrides()
    }

    func removeTitleOverride(anilistId: Int) {
        titleOverrides.removeValue(forKey: anilistId)
        saveOverrides()
    }

    // MARK: - Panel Scrapbook (Local Documents Directory)

    var scrapbookTotalBytes: Int64 {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: scrapbookDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return items.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    @discardableResult
    func saveClip(image: UIImage, title: String, chapterLabel: String, pageNumber: Int, note: String? = nil) -> ScrapbookClipItem? {
        guard let pngData = image.jpegData(compressionQuality: 0.92) else { return nil }
        let id = UUID()
        let filename = "\(id.uuidString).jpg"
        let fileURL = scrapbookDir.appendingPathComponent(filename)
        do {
            try pngData.write(to: fileURL, options: [.atomic])
            let clip = ScrapbookClipItem(
                id: id,
                title: title,
                chapterLabel: chapterLabel,
                pageNumber: pageNumber,
                imageFilename: filename,
                createdAt: Date(),
                note: note
            )
            scrapbookClips.insert(clip, at: 0)
            saveScrapbookManifest()
            return clip
        } catch {
            return nil
        }
    }

    func replaceClipImage(clipId: UUID, newImage: UIImage) {
        guard let clip = scrapbookClips.first(where: { $0.id == clipId }),
              let data = newImage.jpegData(compressionQuality: 0.92) else { return }
        let fileURL = scrapbookDir.appendingPathComponent(clip.imageFilename)
        try? data.write(to: fileURL, options: [.atomic])
    }

    func loadClipImage(for clip: ScrapbookClipItem) -> UIImage? {
        let fileURL = scrapbookDir.appendingPathComponent(clip.imageFilename)
        return UIImage(contentsOfFile: fileURL.path)
    }

    func deleteClip(id: UUID) {
        guard let idx = scrapbookClips.firstIndex(where: { $0.id == id }) else { return }
        let clip = scrapbookClips.remove(at: idx)
        let fileURL = scrapbookDir.appendingPathComponent(clip.imageFilename)
        try? FileManager.default.removeItem(at: fileURL)
        saveScrapbookManifest()
    }

    func clearAllScrapbook() {
        for clip in scrapbookClips {
            try? FileManager.default.removeItem(at: scrapbookDir.appendingPathComponent(clip.imageFilename))
        }
        scrapbookClips.removeAll()
        saveScrapbookManifest()
    }

    // MARK: - .komabackup Export & Import

    func exportBackupData(store: KomaStore, includeAPIKeys: Bool) throws -> Data {
        let d = UserDefaults.standard
        let settingsKeys = [
            "koma_auto_skip_oped",
            KomaMetalVideoEngine.sharedDefaultsModeKey,
            KomaMetalVideoEngine.sharedDefaultsAmbientKey,
            "koma_webtoon_seamless",
            "koma_reader_autoscroll_speed",
            "koma_airpods_reader_mode",
            "koma_privacy_app_lock",
            "koma_privacy_switcher_blur",
            "koma_privacy_hide_nsfw_vault"
        ]
        var settingsMap: [String: String] = [:]
        for k in settingsKeys {
            if let v = d.object(forKey: k) {
                settingsMap[k] = String(describing: v)
            }
        }

        var optionalKeys: [String: String]? = nil
        if includeAPIKeys {
            var map: [String: String] = [:]
            if !store.tmdbApiKey.isEmpty { map["tmdb"] = store.tmdbApiKey }
            if !store.geminiApiKey.isEmpty { map["gemini"] = store.geminiApiKey }
            optionalKeys = map
        }

        let bundle = KomaBackupBundle(
            exportedAt: Date(),
            appVersion: KomaAppVersionInfo.fullBadge,
            coreSyncJSON: store.exportSyncJSON(),
            titleOverrides: Array(titleOverrides.values),
            customShelves: shelves,
            scrapbookClips: scrapbookClips,
            settingsSnapshot: settingsMap,
            optionalAPIKeys: optionalKeys
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(bundle)
    }

    func importBackupData(_ data: Data, into store: KomaStore) async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(KomaBackupBundle.self, from: data)

        if let syncJSON = bundle.coreSyncJSON, !syncJSON.isEmpty {
            _ = store.importSyncJSON(syncJSON)
        }

        for ov in bundle.titleOverrides {
            titleOverrides[ov.anilistId] = ov
        }
        saveOverrides()

        for shelf in bundle.customShelves {
            if !shelves.contains(where: { $0.id == shelf.id }) {
                shelves.append(shelf)
            }
        }
        saveShelves()

        if let keys = bundle.optionalAPIKeys {
            if let tmdb = keys["tmdb"], !tmdb.isEmpty { store.tmdbApiKey = tmdb }
            if let gem = keys["gemini"], !gem.isEmpty { store.geminiApiKey = gem }
        }
    }

    // MARK: - Persistence

    private func loadAll() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: shelvesURL),
           let decoded = try? dec.decode([KomaCustomShelf].self, from: data) {
            shelves = decoded
        }
        if let data = try? Data(contentsOf: overridesURL),
           let decoded = try? dec.decode([CrossSourceTitleOverride].self, from: data) {
            titleOverrides = Dictionary(uniqueKeysWithValues: decoded.map { ($0.anilistId, $0) })
        }
        if let data = try? Data(contentsOf: scrapbookManifestURL),
           let decoded = try? dec.decode([ScrapbookClipItem].self, from: data) {
            scrapbookClips = decoded
        }
    }

    private func saveShelves() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(shelves) {
            try? data.write(to: shelvesURL, options: [.atomic])
        }
    }

    private func saveOverrides() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(Array(titleOverrides.values)) {
            try? data.write(to: overridesURL, options: [.atomic])
        }
    }

    private func saveScrapbookManifest() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(scrapbookClips) {
            try? data.write(to: scrapbookManifestURL, options: [.atomic])
        }
    }
}
