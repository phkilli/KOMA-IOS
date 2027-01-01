import XCTest
@testable import Koma

final class KomaCoreTests: XCTestCase {
    func testSanitizeStreamURL() {
        let dirty = "  https:\\/\\/example.com\\/video.mp4?token=abc&amp;exp=123&#038;sig=xyz  "
        XCTAssertEqual(
            JSExtensionRuntime.sanitizeStreamURL(dirty),
            "https://example.com/video.mp4?token=abc&exp=123&sig=xyz"
        )

        let protoRelative = "//cdn.example.com/playlist.m3u8"
        XCTAssertEqual(
            JSExtensionRuntime.sanitizeStreamURL(protoRelative),
            "https://cdn.example.com/playlist.m3u8"
        )

        XCTAssertNil(JSExtensionRuntime.sanitizeStreamURL(""))
        XCTAssertNil(JSExtensionRuntime.sanitizeStreamURL("javascript:alert(1)"))
    }

    func testFormattedEpisodeTitleAvoidsDuplicateNumbers() {
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 1, rawTitle: nil), "Episode 1")
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 1, rawTitle: "1"), "Episode 1")
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 1, rawTitle: "01"), "Episode 1")
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 1, rawTitle: "Episode 1"), "Episode 1")
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 1, rawTitle: "Watch Now"), "Episode 1")
        XCTAssertEqual(SeanimeService.formattedEpisodeTitle(number: 2, rawTitle: "The Awakening"), "The Awakening")
    }

    func testStreamFailoverAdvancesPastFailedMirror() {
        let s1 = SeanimeVideoSource(server: "A", url: "https://cdn.test/dead_1080p.mp4", quality: "1080p", type: "mp4", headers: nil, subtitles: nil)
        let s2 = SeanimeVideoSource(server: "B", url: "https://cdn.test/live_720p.mp4", quality: "720p", type: "mp4", headers: nil, subtitles: nil)
        let s3 = SeanimeVideoSource(server: "C", url: "https://cdn.test/live_480p.mp4", quality: "480p", type: "mp4", headers: nil, subtitles: nil)

        XCTAssertEqual(AnimeStreamFailoverHelper.nextCandidate(from: [s1, s2, s3], excluding: [])?.url, s1.url)
        XCTAssertEqual(AnimeStreamFailoverHelper.nextCandidate(from: [s1, s2, s3], excluding: [s1.url])?.url, s2.url)
        XCTAssertEqual(AnimeStreamFailoverHelper.nextCandidate(from: [s1, s2, s3], excluding: [s1.url, s2.url])?.url, s3.url)
        XCTAssertNil(AnimeStreamFailoverHelper.nextCandidate(from: [s1, s2, s3], excluding: [s1.url, s2.url, s3.url]))
    }

    func testHTMLTaxonomyAndListingCardParser() {
        let baseURL = URL(string: "https://watchhentai.net/")!
        let fixture = """
        <nav>
          <a href="https://watchhentai.net/series/">All Series</a>
          <a href="https://watchhentai.net/videos/">Recent Episodes</a>
          <a href="https://watchhentai.net/genre/harem/">Harem</a>
          <a href="https://watchhentai.net/genre/uncensored/">Uncensored</a>
          <a href="https://watchhentai.net/contact/">Contact</a>
          <a href="https://watchhentai.net/dmca/">DMCA</a>
        </nav>
        <article id="post-101" class="item tvshows">
          <div class="poster">
            <div class="buttoncensured"><span>UNCEN</span></div>
            <img src="data:image/svg+xml;base64,AAAA" data-src="https://watchhentai.net/uploads/sample/poster.jpg" alt="Sample Show">
            <a href="https://watchhentai.net/series/sample-show/"></a>
          </div>
          <div class="data"><h3><a href="https://watchhentai.net/series/sample-show/">Sample Show</a></h3></div>
        </article>
        """
        let tax = DirectRepoTaxonomyService.parseHomepageTaxonomy(html: fixture, baseURL: baseURL)
        XCTAssertTrue(tax.sections.contains { $0.title == "All Series" })
        XCTAssertTrue(tax.sections.contains { $0.title == "Recent Episodes" })
        XCTAssertEqual(tax.genres.map(\.title), ["Harem", "Uncensored"])

        let mod = DirectSourceModule(
            id: "test-wh",
            name: "Watchhentai",
            mediaType: .anime,
            version: "1.1.0",
            lang: "en",
            isNsfw: true,
            audioModes: ["sub"],
            scriptPath: "modules/watchhentai.js",
            baseUrl: "https://watchhentai.net",
            repoURL: "https://example.com/index.json",
            scriptURL: "https://example.com/watchhentai.js"
        )
        let cards = DirectRepoTaxonomyService.parseListingCards(html: fixture, baseURL: baseURL, module: mod)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].title, "Sample Show")
        XCTAssertEqual(cards[0].coverUrl, "https://watchhentai.net/uploads/sample/poster.jpg")
        XCTAssertEqual(cards[0].badge, "UNCEN")
    }

    func testDiagnosticsLoggerAndRuntimeSmoke() {
        let log = KomaDiagnosticsLog.shared
        log.clear()
        log.record("TEST", "Smoke entry")
        log.incrementJSInvocation()
        let report = log.exportReport(activeHLSSockets: 0)
        XCTAssertTrue(report.contains("Koma Diagnostics Report"))
        XCTAssertTrue(report.contains("JS Invocations:"))
    }
}
