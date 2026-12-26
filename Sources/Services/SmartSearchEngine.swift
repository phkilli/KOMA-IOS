import Foundation

enum SearchMatchBadge: Hashable, Sendable {
    case synonym(String)
    case descriptionMatch
    case tagMatch(String)
    case fuzzyMatch

    var displayText: String {
        switch self {
        case .synonym(let alt):
            return "Also known as \(alt)"
        case .descriptionMatch:
            return "Matched in description"
        case .tagMatch(let tag):
            return "Tag: \(tag)"
        case .fuzzyMatch:
            return "Close match"
        }
    }

    var icon: String {
        switch self {
        case .synonym: return "textformat.abc"
        case .descriptionMatch: return "text.alignleft"
        case .tagMatch: return "tag.fill"
        case .fuzzyMatch: return "sparkle.magnifyingglass"
        }
    }
}

struct AnnotatedSearchResult: Identifiable, Hashable, Sendable {
    var id: String { item.id }
    let item: MediaItem
    let badge: SearchMatchBadge?
    let score: Double
}

enum SmartSearchEngine {
    private static let fillerWords: Set<String> = [
        "a", "an", "the", "about", "where", "when", "with", "that", "who", "what",
        "which", "whose", "into", "from", "for", "and", "or", "but", "not", "is",
        "are", "was", "were", "be", "been", "being", "in", "on", "at", "to", "of",
        "by", "as", "it", "its", "his", "her", "their", "they", "he", "she", "him",
        "this", "those", "these", "there", "here", "gets", "get", "got", "goes",
        "anime", "manga", "manhwa", "manhua", "novel", "light", "show", "series",
        "movie", "film", "tv", "story", "plot", "mc", "protagonist", "main",
        "character", "guy", "girl", "boy", "person", "someone", "named", "called",
        "one", "two", "like", "kind", "type"
    ]

    static func normalize(_ text: String) -> String {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let parts = folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }

    static func extractKeywords(_ query: String) -> [String] {
        let norm = normalize(query)
        let tokens = norm.split(separator: " ").map(String.init)
        let filtered = tokens.filter { token in
            token.count >= 2 && !fillerWords.contains(token)
        }
        return filtered.isEmpty ? tokens.filter { !$0.isEmpty } : filtered
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        let n = aChars.count
        let m = bChars.count
        if n == 0 { return m }
        if m == 0 { return n }
        if abs(n - m) > 4 { return abs(n - m) }

        var prev = Array(0...m)
        var curr = Array(repeating: 0, count: m + 1)

        for i in 1...n {
            curr[0] = i
            for j in 1...m {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return prev[m]
    }

    private static func tokenSimilarity(_ queryToken: String, against targetTokens: [String]) -> Double {
        var best = 0.0
        for t in targetTokens {
            if t == queryToken { return 1.0 }
            if t.hasPrefix(queryToken) || queryToken.hasPrefix(t) {
                best = max(best, 0.85)
                continue
            }
            if queryToken.count >= 4 && t.count >= 4 {
                let dist = levenshtein(queryToken, t)
                let maxLen = max(queryToken.count, t.count)
                if dist <= 1 || (maxLen >= 6 && dist <= 2) {
                    best = max(best, 0.72)
                }
            }
        }
        return best
    }

    private static func titleMatchScore(normQuery: String, keywords: [String], candidateTitle: String) -> Double {
        let normTitle = normalize(candidateTitle)
        guard !normTitle.isEmpty, !normQuery.isEmpty else { return 0 }
        if normTitle == normQuery { return 100 }
        if normTitle.hasPrefix(normQuery) { return 88 }
        if normTitle.contains(normQuery) { return 76 }

        let titleTokens = normTitle.split(separator: " ").map(String.init)
        guard !keywords.isEmpty, !titleTokens.isEmpty else { return 0 }

        var totalSim = 0.0
        var matchedCount = 0
        for kw in keywords {
            let sim = tokenSimilarity(kw, against: titleTokens)
            if sim > 0.5 { matchedCount += 1 }
            totalSim += sim
        }
        let ratio = totalSim / Double(keywords.count)
        if matchedCount == keywords.count && ratio >= 0.7 {
            return 68 * ratio
        }
        if ratio >= 0.55 {
            return 52 * ratio
        }
        if keywords.count == 1 && normQuery.count >= 4 && levenshtein(normQuery, normTitle) <= 2 {
            return 56
        }
        return 0
    }

    static func scoreItem(
        _ item: MediaItem,
        rawQuery: String,
        keywords: [String],
        defaultBadge: SearchMatchBadge? = nil
    ) -> (score: Double, badge: SearchMatchBadge?) {
        let normQuery = normalize(rawQuery)
        guard !normQuery.isEmpty else { return (0, nil) }

        let primaryScore = titleMatchScore(normQuery: normQuery, keywords: keywords, candidateTitle: item.title)

        // Alternative titles: romaji, native, synonyms
        var bestAltScore = 0.0
        var bestAltLabel: String?

        var altCandidates: [String] = []
        if let romaji = item.romajiTitle, !romaji.isEmpty { altCandidates.append(romaji) }
        if let native = item.nativeTitle, !native.isEmpty { altCandidates.append(native) }
        if let syns = item.synonyms { altCandidates.append(contentsOf: syns) }

        for alt in altCandidates {
            let s = titleMatchScore(normQuery: normQuery, keywords: keywords, candidateTitle: alt)
            if s > bestAltScore {
                bestAltScore = s
                bestAltLabel = alt
            }
        }

        // Tag & genre hits
        let allTagTokens = (item.genres + (item.tags ?? [])).map { normalize($0) }.filter { !$0.isEmpty }
        var matchedTag: String?
        var tagScore = 0.0
        for rawTag in (item.genres + (item.tags ?? [])) {
            let normTag = normalize(rawTag)
            guard !normTag.isEmpty else { continue }
            for kw in keywords where kw.count >= 3 {
                if normTag == kw || normTag.contains(kw) || (kw.count >= 5 && levenshtein(kw, normTag) <= 1) {
                    tagScore += 22
                    if matchedTag == nil { matchedTag = rawTag }
                    break
                }
            }
        }
        tagScore = min(tagScore, 54)

        // Synopsis / description keyword hits
        let normSynopsis = normalize(item.synopsis)
        let synopsisTokens = normSynopsis.split(separator: " ").map(String.init)
        var synopsisHits = 0
        if !synopsisTokens.isEmpty && !keywords.isEmpty {
            for kw in keywords where kw.count >= 3 {
                if normSynopsis.contains(kw) || tokenSimilarity(kw, against: synopsisTokens) >= 0.85 {
                    synopsisHits += 1
                }
            }
        }
        let descScore: Double
        if !keywords.isEmpty && synopsisHits > 0 {
            let coverage = Double(synopsisHits) / Double(keywords.count)
            descScore = 24.0 + (34.0 * coverage)
        } else {
            descScore = 0
        }

        let bestTitleSide = max(primaryScore, bestAltScore)
        let total = max(bestTitleSide, tagScore, descScore)
            + (descScore > 0 && bestTitleSide > 0 ? 10 : 0)
            + (tagScore > 0 && bestTitleSide > 0 ? 8 : 0)
            + (item.isInLibrary ? 4 : 0)
            + (Double(item.averageScore ?? 0) * 0.05)

        let resolvedBadge: SearchMatchBadge?
        if bestAltScore > primaryScore && bestAltScore >= 50, let alt = bestAltLabel {
            resolvedBadge = .synonym(alt)
        } else if primaryScore >= 65 {
            resolvedBadge = nil
        } else if descScore > max(primaryScore, bestAltScore, tagScore) && descScore >= 28 {
            resolvedBadge = .descriptionMatch
        } else if tagScore >= 22 && tagScore >= bestTitleSide, let tag = matchedTag {
            resolvedBadge = .tagMatch(tag)
        } else if primaryScore >= 35 && primaryScore < 65 {
            resolvedBadge = .fuzzyMatch
        } else if bestTitleSide == 0 && allTagTokens.isEmpty && descScore == 0 {
            resolvedBadge = defaultBadge
        } else {
            resolvedBadge = defaultBadge
        }

        return (total, resolvedBadge)
    }

    static func searchLocal(query: String, items: [MediaItem]) -> [AnnotatedSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let keywords = extractKeywords(trimmed)

        var results: [AnnotatedSearchResult] = []
        var seen = Set<String>()
        for item in items {
            guard seen.insert(item.id).inserted else { continue }
            let scored = scoreItem(item, rawQuery: trimmed, keywords: keywords)
            if scored.score >= 28 {
                results.append(AnnotatedSearchResult(item: item, badge: scored.badge, score: scored.score))
            }
        }
        return results.sorted { $0.score > $1.score }
    }

    static func matchTaxonomy(
        keywords: [String],
        genres: [String],
        tags: [AniListTagOption],
        includeAdult: Bool
    ) -> (genres: [String], tags: [String]) {
        var matchedGenres: [String] = []
        var matchedTags: [String] = []

        let normKeywords = keywords.map { normalize($0) }.filter { $0.count >= 3 }
        guard !normKeywords.isEmpty else { return ([], []) }

        for g in genres {
            if !includeAdult && g.caseInsensitiveCompare("Hentai") == .orderedSame { continue }
            let ng = normalize(g)
            if normKeywords.contains(where: { ng == $0 || ng.contains($0) || (ng.count >= 5 && levenshtein(ng, $0) <= 1) }) {
                matchedGenres.append(g)
            }
        }

        for tag in tags {
            if !includeAdult && tag.isAdult { continue }
            let nt = normalize(tag.name)
            if normKeywords.contains(where: { nt == $0 || nt.contains($0) || (nt.count >= 5 && levenshtein(nt, $0) <= 1) }) {
                matchedTags.append(tag.name)
            }
        }

        return (Array(matchedGenres.prefix(3)), Array(matchedTags.prefix(3)))
    }

    static func cleanScrapedTitle(_ raw: String) -> String {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return "" }

        let formatTokens: Set<String> = [
            "tv", "movie", "ona", "ova", "special", "music", "web", "sub", "dub", "hd", "bd", "raw", "ep", "eps"
        ]

        var didStrip = true
        while didStrip && !working.isEmpty {
            didStrip = false

            // Strip leading bracketed/parenthesized tags like [2024], (TV), [Sub]
            if let range = working.range(of: #"^(\[[^\]]*\]|\([^\)]*\))\s*"#, options: .regularExpression) {
                let candidate = String(working[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    working = candidate
                    didStrip = true
                    continue
                }
            }

            // Strip leading separators
            if let range = working.range(of: #"^[-:|•/]+\s*"#, options: .regularExpression) {
                let candidate = String(working[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    working = candidate
                    didStrip = true
                    continue
                }
            }

            // Strip leading episode patterns like "EP 12 ", "40 EP ", "12 EPS ", "24/24 "
            if let range = working.range(of: #"^(?i)(?:ep(?:isode)?s?\s*\d+|\d+\s*/\s*\d+|\d+\s*eps?)\s+"#, options: .regularExpression) {
                let candidate = String(working[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    working = candidate
                    didStrip = true
                    continue
                }
            }

            // Strip leading single token if it's a format/year/episode-count metadata token
            if let spaceIdx = working.firstIndex(where: { $0.isWhitespace }) {
                let firstToken = String(working[..<spaceIdx])
                let lower = firstToken.lowercased()
                let isYear = firstToken.count == 4 && (firstToken.hasPrefix("19") || firstToken.hasPrefix("20")) && Int(firstToken) != nil
                let isCount = firstToken.count <= 4 && Int(firstToken) != nil
                if formatTokens.contains(lower) || isYear || isCount {
                    let candidate = String(working[working.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty {
                        working = candidate
                        didStrip = true
                        continue
                    }
                }
            }
        }

        return working.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : working
    }

    static func bestDirectMatch(in results: [DirectMediaResult], for titles: [String]) -> DirectMediaResult? {
        guard !results.isEmpty else { return nil }
        let cleanedQueries = titles
            .map { normalize($0) }
            .filter { !$0.isEmpty }
        guard !cleanedQueries.isEmpty else { return results.first }

        var bestResult: DirectMediaResult?
        var bestScore: Double = -1

        for res in results {
            let cleanedTitle = cleanScrapedTitle(res.title)
            let normTitle = normalize(cleanedTitle)
            let rawNorm = normalize(res.title)

            var score = 0.0
            for (idx, nq) in cleanedQueries.enumerated() {
                let queryKeywords = extractKeywords(nq)
                let baseScore = max(
                    titleMatchScore(normQuery: nq, keywords: queryKeywords, candidateTitle: cleanedTitle),
                    titleMatchScore(normQuery: nq, keywords: queryKeywords, candidateTitle: res.title) * 0.9
                )
                let exactBonus = (normTitle == nq || rawNorm == nq) ? 15.0 : 0.0
                let priorityWeight = idx == 0 ? 1.0 : 0.94
                score = max(score, (baseScore + exactBonus) * priorityWeight)
            }

            if score > bestScore {
                bestScore = score
                bestResult = res
            }
        }

        return bestResult ?? results.first
    }

    static func rankCandidates(
        _ items: [MediaItem],
        rawQuery: String,
        keywords: [String],
        defaultBadge: SearchMatchBadge? = nil
    ) -> [AnnotatedSearchResult] {
        var seen = Set<String>()
        var scored: [AnnotatedSearchResult] = []
        for item in items {
            guard seen.insert(item.id).inserted else { continue }
            let res = scoreItem(item, rawQuery: rawQuery, keywords: keywords, defaultBadge: defaultBadge)
            scored.append(AnnotatedSearchResult(item: item, badge: res.badge, score: res.score))
        }
        return scored.sorted { $0.score > $1.score }
    }
}
