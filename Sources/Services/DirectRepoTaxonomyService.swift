import Foundation

// MARK: - Website-Driven Categories, Genres & HTML Catalog Browser for Direct Repos

actor DirectRepoTaxonomyService {
    static let shared = DirectRepoTaxonomyService()

    private static let cacheTTL: TimeInterval = 24 * 60 * 60
    private static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"

    private var memoryCache: [String: DirectRepoTaxonomy] = [:]
    private let cacheDir: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("KomaDirectTaxonomy", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir
    }

    func clearMemoryCache() {
        memoryCache.removeAll()
    }

    // MARK: - Taxonomy Loading (KomaJS first -> Website HTML Discovery fallback)

    func loadTaxonomy(
        for module: DirectSourceModule,
        runtime: JSExtensionRuntime,
        forceRefresh: Bool = false
    ) async -> DirectRepoTaxonomy {
        let key = module.sanitizedFileKey
        if !forceRefresh {
            if let mem = memoryCache[key], Date().timeIntervalSince(mem.fetchedAt) < Self.cacheTTL {
                return mem
            }
            if let disk = readDiskCache(forKey: key), Date().timeIntervalSince(disk.fetchedAt) < Self.cacheTTL {
                memoryCache[key] = disk
                return disk
            }
        }

        // Layer 1: Optional explicit KomaJS exports
        let jsSections = (try? await runtime.getCategories(module: module)) ?? nil
        let jsFilterGroups = (try? await runtime.getFilters(module: module)) ?? nil

        if let jsSections, !jsSections.isEmpty, let jsFilterGroups, !jsFilterGroups.isEmpty {
            let tax = DirectRepoTaxonomy(
                sections: jsSections,
                filterGroups: jsFilterGroups,
                discoveredFromWebsite: false,
                fetchedAt: Date()
            )
            saveCache(tax, forKey: key)
            return tax
        }

        // Layer 2: Automatic website HTML discovery (24h cached)
        var discoveredSections: [DirectRepoCategory] = jsSections ?? []
        var discoveredGroups: [DirectRepoFilterGroup] = jsFilterGroups ?? []
        var usedWebsite = false

        if let siteBase = await resolveSiteBaseURL(for: module),
           let html = await fetchHTML(url: siteBase) {
            let parsed = Self.parseHomepageTaxonomy(html: html, baseURL: siteBase)
            if discoveredSections.isEmpty && !parsed.sections.isEmpty {
                discoveredSections = parsed.sections
                usedWebsite = true
            }
            if discoveredGroups.isEmpty && !parsed.genres.isEmpty {
                let genreOptions = parsed.genres.map { cat in
                    DirectRepoFilterOption(id: cat.id, title: cat.title, value: cat.url, url: cat.url)
                }
                discoveredGroups.append(
                    DirectRepoFilterGroup(
                        id: "genres",
                        title: "Genres",
                        selectionMode: .single,
                        options: genreOptions
                    )
                )
                usedWebsite = true
            }
        }

        let taxonomy = DirectRepoTaxonomy(
            sections: discoveredSections,
            filterGroups: discoveredGroups,
            discoveredFromWebsite: usedWebsite,
            fetchedAt: Date()
        )
        if !taxonomy.isEmpty {
            saveCache(taxonomy, forKey: key)
        }
        return taxonomy
    }

    // MARK: - Browsing Category / Genre / Filters (KomaJS browse() -> HTML Listing Card Parser)

    func browse(
        module: DirectSourceModule,
        category: DirectRepoCategory?,
        selectedFilters: [String: Set<String>],
        page: Int = 1,
        runtime: JSExtensionRuntime
    ) async throws -> DirectRepoBrowsePage {
        let stringFilters: [String: [String]] = selectedFilters.mapValues { Array($0).sorted() }
        let targetIdOrUrl = category?.url ?? category?.id ?? ""

        // Layer 1: Optional explicit KomaJS browse()
        if let jsPage = try? await runtime.browse(
            module: module,
            categoryIdOrUrl: targetIdOrUrl,
            selectedFilters: stringFilters,
            page: page
        ) {
            return jsPage
        }

        // Layer 2: Fetch discovered website URL directly and parse listing cards
        let siteBase = await resolveSiteBaseURL(for: module)
        let selectedGenreURL: String? = {
            for (_, values) in selectedFilters {
                if let urlMatch = values.first(where: { $0.hasPrefix("http://") || $0.hasPrefix("https://") }) {
                    return urlMatch
                }
            }
            return nil
        }()

        let rawTarget: String
        if let selectedGenreURL {
            rawTarget = selectedGenreURL
        } else if let catURL = category?.url, catURL.hasPrefix("http://") || catURL.hasPrefix("https://") {
            rawTarget = catURL
        } else if let siteBase {
            rawTarget = siteBase.absoluteString
        } else {
            return DirectRepoBrowsePage(items: [], hasNextPage: false, discoveredCategories: nil)
        }

        guard let targetURL = Self.paginatedURL(from: rawTarget, page: page),
              let html = await fetchHTML(url: targetURL) else {
            return DirectRepoBrowsePage(items: [], hasNextPage: false, discoveredCategories: nil)
        }

        let origin = siteBase ?? URL(string: "\(targetURL.scheme ?? "https")://\(targetURL.host ?? "")") ?? targetURL
        let items = Self.parseListingCards(html: html, baseURL: origin, module: module)
        let hasNext = Self.detectHasNextPage(html: html, currentPage: page)
        return DirectRepoBrowsePage(items: items, hasNextPage: hasNext, discoveredCategories: nil)
    }

    // MARK: - Item Details & Clickable Genres

    func fetchItemGenres(
        itemURL: String,
        module: DirectSourceModule,
        runtime: JSExtensionRuntime
    ) async -> (synopsis: String?, genres: [DirectRepoCategory]) {
        if let detail = try? await runtime.getDetails(module: module, mediaId: itemURL) {
            if !detail.categoryLinks.isEmpty || !detail.genres.isEmpty {
                var cats = detail.categoryLinks
                if cats.isEmpty {
                    cats = detail.genres.map { g in
                        DirectRepoCategory(id: g.lowercased(), title: g, url: g, kind: .genre)
                    }
                }
                return (detail.description, cats)
            }
        }

        guard itemURL.hasPrefix("http://") || itemURL.hasPrefix("https://"),
              let url = URL(string: itemURL),
              let html = await fetchHTML(url: url) else {
            return (nil, [])
        }

        let base = URL(string: "\(url.scheme ?? "https")://\(url.host ?? "")") ?? url
        let parsedLinks = Self.extractTaxonomyLinks(html: html, baseURL: base, genresOnly: true)
        let desc = Self.extractMetaDescription(html: html)
        return (desc, parsedLinks.genres)
    }

    // MARK: - Base URL Resolution & Network

    private func resolveSiteBaseURL(for module: DirectSourceModule) async -> URL? {
        if let raw = module.baseUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw),
           url.scheme?.hasPrefix("http") == true,
           url.host != nil {
            return url
        }

        guard let script = try? await DirectRepoService.loadOrDownloadScript(for: module) else {
            return nil
        }

        let excludedHosts = ["github.com", "raw.githubusercontent.com", "gist.githubusercontent.com", "cdnjs.cloudflare.com", "fonts.googleapis.com", "www.w3.org", "schema.org"]
        let pattern = #"https?://[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(script.startIndex..., in: script)
        for match in regex.matches(in: script, range: range) {
            guard let r = Range(match.range, in: script) else { continue }
            let candidateStr = String(script[r])
            guard let url = URL(string: candidateStr),
                  let host = url.host?.lowercased(),
                  !excludedHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else {
                continue
            }
            return url
        }
        return nil
    }

    private func fetchHTML(url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 14
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("\(url.scheme ?? "https")://\(url.host ?? "")/", forHTTPHeaderField: "Referer")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                return nil
            }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        } catch {
            return nil
        }
    }

    // MARK: - HTML Parsers (DooPlay / Madara / WordPress / Generic Anime & Manga Sites)

    private static func parseHomepageTaxonomy(html: String, baseURL: URL) -> (sections: [DirectRepoCategory], genres: [DirectRepoCategory]) {
        extractTaxonomyLinks(html: html, baseURL: baseURL, genresOnly: false)
    }

    private static func extractTaxonomyLinks(html: String, baseURL: URL, genresOnly: Bool) -> (sections: [DirectRepoCategory], genres: [DirectRepoCategory]) {
        let baseHost = baseURL.host?.lowercased() ?? ""
        let pattern = #"<a\b[^>]*href=["']([^"'#]+)["'][^>]*>([\s\S]{1,90}?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return ([], [])
        }

        let sectionKeywords = [
            "/series", "/videos", "/movies", "/recent", "/latest",
            "/popular", "/trending", "/top", "/ongoing", "/completed",
            "/uncensored", "/dubbed", "/subbed", "/manga", "/anime", "/tvshows"
        ]
        let genreMarkers = [
            "/genre/", "/genres/", "/category/", "/categories/",
            "/tag/", "/tags/", "/theme/", "/themes/"
        ]
        let noiseWords: Set<String> = [
            "home", "login", "log in", "sign in", "register", "sign up", "dmca",
            "contact", "privacy", "privacy policy", "terms", "discord", "twitter",
            "facebook", "instagram", "patreon", "telegram", "rss", "feed", "search",
            "advertise", "about", "faq", "help", "bookmark", "history", "account"
        ]

        var sections: [DirectRepoCategory] = []
        var genres: [DirectRepoCategory] = []
        var seenSectionKeys = Set<String>()
        var seenGenreKeys = Set<String>()

        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard match.numberOfRanges >= 3,
                  let hrefRange = Range(match.range(at: 1), in: html),
                  let labelRange = Range(match.range(at: 2), in: html) else { continue }

            let rawHref = String(html[hrefRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawHref.isEmpty || rawHref.lowercased().hasPrefix("javascript:") || rawHref.lowercased().hasPrefix("mailto:") {
                continue
            }
            guard let resolved = URL(string: rawHref, relativeTo: baseURL)?.absoluteURL else { continue }
            if let host = resolved.host?.lowercased(), !baseHost.isEmpty, host != baseHost && host != "www.\(baseHost)" && "www.\(host)" != baseHost {
                continue
            }

            let rawLabel = stripTags(String(html[labelRange]))
            let label = decodeHTMLEntities(rawLabel).trimmingCharacters(in: .whitespacesAndNewlines)
            guard label.count >= 2, label.count <= 36 else { continue }
            let lowerLabel = label.lowercased()
            if noiseWords.contains(lowerLabel) { continue }

            let pathLower = resolved.path.lowercased()
            let cleanURL = resolved.absoluteString

            if genreMarkers.contains(where: { pathLower.contains($0) }) {
                let dedupe = pathLower.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard seenGenreKeys.insert(dedupe).inserted else { continue }
                genres.append(DirectRepoCategory(id: cleanURL, title: label, url: cleanURL, kind: .genre))
                continue
            }

            if !genresOnly {
                let segments = pathLower.split(separator: "/").filter { !$0.isEmpty }
                let isShortSection = segments.count >= 1 && segments.count <= 2 && !segments[0].contains("-id-")
                if isShortSection && sectionKeywords.contains(where: { pathLower.hasPrefix($0) }) {
                    let dedupe = "/" + segments.joined(separator: "/")
                    guard seenSectionKeys.insert(dedupe).inserted else { continue }
                    sections.append(DirectRepoCategory(id: cleanURL, title: label, url: cleanURL, kind: .section))
                }
            }
        }

        let sortedGenres = genres.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return (Array(sections.prefix(12)), Array(sortedGenres.prefix(80)))
    }

    private static func parseListingCards(html: String, baseURL: URL, module: DirectSourceModule) -> [DirectMediaResult] {
        var blocks: [String] = matchBlocks(in: html, pattern: #"<article\b[^>]*>[\s\S]*?</article>"#)
        if blocks.isEmpty {
            blocks = matchBlocks(in: html, pattern: #"<div\b[^>]*class=["'][^"']*\b(?:bsx|item|post-item|page-item-detail|utao|card)\b[^"']*["'][^>]*>[\s\S]{30,1800}?</div>\s*</div>"#)
        }

        var results: [DirectMediaResult] = []
        var seenURLs = Set<String>()

        for block in blocks {
            guard let linkStr = firstMatch(in: block, pattern: #"<a\b[^>]*href=["']([^"'#]+)["']"#, group: 1),
                  let resolvedLink = URL(string: linkStr, relativeTo: baseURL)?.absoluteURL else {
                continue
            }
            let itemURL = resolvedLink.absoluteString
            guard seenURLs.insert(itemURL).inserted else { continue }

            // Title priority: <h3>/<h2> inner text -> link title attr -> img alt/title attr
            var title = firstMatch(in: block, pattern: #"<h[234]\b[^>]*>([\s\S]*?)</h[234]>"#, group: 1)
                .map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            if title.isEmpty {
                title = firstMatch(in: block, pattern: #"title=["']([^"']{2,140})["']"#, group: 1)
                    .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            }
            if title.isEmpty {
                title = firstMatch(in: block, pattern: #"alt=["']([^"']{2,140})["']"#, group: 1)
                    .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            }
            guard !title.isEmpty else { continue }

            // Cover image priority: data-src / data-lazy-src / data-original -> src (skip svg placeholders)
            let imgCandidates = [
                firstMatch(in: block, pattern: #"data-src=["']([^"']+)["']"#, group: 1),
                firstMatch(in: block, pattern: #"data-lazy-src=["']([^"']+)["']"#, group: 1),
                firstMatch(in: block, pattern: #"data-original=["']([^"']+)["']"#, group: 1),
                firstMatch(in: block, pattern: #"<img\b[^>]*\bsrc=["']([^"']+)["']"#, group: 1)
            ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }

            var coverURL: String? = nil
            for cand in imgCandidates {
                if cand.isEmpty || cand.lowercased().hasPrefix("data:image/svg") || cand.lowercased().hasPrefix("data:") {
                    continue
                }
                if let resolvedImg = URL(string: cand, relativeTo: baseURL)?.absoluteURL {
                    coverURL = resolvedImg.absoluteString
                    break
                }
            }

            let badgeRaw = firstMatch(in: block, pattern: #"class=["'][^"']*(?:buttoncensured|epx|status|typez|badge)[^"']*["'][^>]*>([\s\S]{1,40}?)<"#, group: 1)
                ?? firstMatch(in: block, pattern: #"class=["'][^"']*(?:buttoncensured|epx|status|typez|badge)[^"']*["'][^>]*>\s*<span[^>]*>([\s\S]{1,30}?)</span>"#, group: 1)
            let badgeClean = badgeRaw.map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }

            results.append(
                DirectMediaResult(
                    id: itemURL,
                    title: title,
                    coverUrl: coverURL,
                    sourceId: module.id,
                    moduleName: module.name,
                    genres: [],
                    tags: [],
                    badge: (badgeClean?.isEmpty == false) ? badgeClean : nil
                )
            )
            if results.count >= 60 { break }
        }
        return results
    }

    private static func paginatedURL(from rawURL: String, page: Int) -> URL? {
        guard page > 1 else { return URL(string: rawURL) }
        guard var comps = URLComponents(string: rawURL) else { return URL(string: rawURL) }
        if let query = comps.query, !query.isEmpty {
            var items = comps.queryItems ?? []
            if let idx = items.firstIndex(where: { $0.name.lowercased() == "page" }) {
                items[idx].value = String(page)
            } else {
                items.append(URLQueryItem(name: "page", value: String(page)))
            }
            comps.queryItems = items
            return comps.url
        }
        var path = comps.path
        if let range = path.range(of: #"/page/\d+/?$"#, options: .regularExpression) {
            path.removeSubrange(range)
        }
        if !path.hasSuffix("/") { path += "/" }
        path += "page/\(page)/"
        comps.path = path
        return comps.url
    }

    private static func detectHasNextPage(html: String, currentPage: Int) -> Bool {
        let nextNum = currentPage + 1
        let lower = html.lowercased()
        if lower.contains("/page/\(nextNum)/") || lower.contains("page=\(nextNum)") {
            return true
        }
        return lower.contains("rel=\"next\"") || lower.contains("next page-numbers")
    }

    private static func extractMetaDescription(html: String) -> String? {
        let raw = firstMatch(in: html, pattern: #"<meta\b[^>]*property=["']og:description["'][^>]*content=["']([^"']{10,500})["']"#, group: 1)
            ?? firstMatch(in: html, pattern: #"<meta\b[^>]*name=["']description["'][^>]*content=["']([^"']{10,500})["']"#, group: 1)
        guard let raw else { return nil }
        let clean = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    private static func matchBlocks(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func firstMatch(in text: String, pattern: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > group,
              let r = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func stripTags(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func decodeHTMLEntities(_ raw: String) -> String {
        var out = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#8217;", with: "’")
            .replacingOccurrences(of: "&#8211;", with: "–")
            .replacingOccurrences(of: "&#8220;", with: "“")
            .replacingOccurrences(of: "&#8221;", with: "”")
        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let ns = out as NSString
            let matches = regex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                guard let numRange = Range(m.range(at: 1), in: out),
                      let fullRange = Range(m.range, in: out),
                      let code = Int(out[numRange]),
                      let scalar = UnicodeScalar(code) else { continue }
                out.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return out
    }

    // MARK: - Disk Cache

    private func diskFileURL(forKey key: String) -> URL {
        cacheDir.appendingPathComponent("\(key).json")
    }

    private func readDiskCache(forKey key: String) -> DirectRepoTaxonomy? {
        let url = diskFileURL(forKey: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(DirectRepoTaxonomy.self, from: data)
    }

    private func saveCache(_ taxonomy: DirectRepoTaxonomy, forKey key: String) {
        memoryCache[key] = taxonomy
        let url = diskFileURL(forKey: key)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(taxonomy) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
