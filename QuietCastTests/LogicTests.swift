import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import QuietCastLogic

final class HTMLCleanerTests: XCTestCase {
    func testAmpIsDecodedAfterOtherNamedEntities() {
        XCTAssertEqual(HTMLCleaner.clean("&amp;lt;"), "&lt;")
        XCTAssertEqual(HTMLCleaner.clean("&lt;"), "<")
        XCTAssertEqual(HTMLCleaner.clean("&amp;"), "&")
        XCTAssertEqual(HTMLCleaner.clean("&gt;"), ">")
        XCTAssertEqual(HTMLCleaner.clean("&quot;"), "\"")
    }

    func testNbspAndNumericSpaceBecomeSpaces() {
        XCTAssertEqual(HTMLCleaner.clean("a&nbsp;b"), "a b")
        XCTAssertEqual(HTMLCleaner.clean("a&#160;b"), "a b")
        XCTAssertEqual(HTMLCleaner.clean("&#8217;"), "\u{2019}")
    }

    func testTagsAndURLsAreStripped() {
        XCTAssertEqual(HTMLCleaner.clean("<p>Hello</p>"), "Hello")
        XCTAssertEqual(HTMLCleaner.clean("See https://example.com/a now"), "See now")
    }
}

final class DurationFormatTests: XCTestCase {
    func testHoursAndMinutes() {
        XCTAssertEqual(AppSettings.hoursMinutes(3723), "1h 2m")
        XCTAssertEqual(AppSettings.hoursMinutes(3600), "1h 0m")
        XCTAssertEqual(AppSettings.hoursMinutes(90), "1m")
        XCTAssertEqual(AppSettings.hoursMinutes(59), "0m")
        XCTAssertEqual(AppSettings.hoursMinutes(0), "0m")
        XCTAssertEqual(AppSettings.hoursMinutes(.nan), "0m")
    }

    func testProgressSpanUsesLessThanOneMinute() {
        XCTAssertEqual(AppSettings.progressSpan(0), "<1m")
        XCTAssertEqual(AppSettings.progressSpan(59.9), "<1m")
        XCTAssertEqual(AppSettings.progressSpan(60), "1m")
        XCTAssertEqual(AppSettings.progressSpan(3723), "1h 2m")
        XCTAssertEqual(AppSettings.progressSpan(.nan), "<1m")
        XCTAssertEqual(AppSettings.progressSpan(-5), "<1m")
    }
}

final class TimeGateTests: XCTestCase {
    func testSearchWindowAndNightHours() {
        XCTAssertTrue(TimeGate.searchAllowed(at: date(hour: 8)))
        XCTAssertTrue(TimeGate.searchAllowed(at: date(hour: 19, minute: 59)))
        XCTAssertFalse(TimeGate.searchAllowed(at: date(hour: 7, minute: 59)))
        XCTAssertFalse(TimeGate.searchAllowed(at: date(hour: 20)))
        XCTAssertFalse(TimeGate.searchAllowed(at: date(hour: 0)))

        let night = date(hour: 21)
        XCTAssertTrue(TimeGate.isNighttime(at: night))
        XCTAssertFalse(TimeGate.isNighttime(at: date(hour: 12)))
        XCTAssertEqual(TimeGate.searchHoursText, "8 AM – 8 PM")
        XCTAssertEqual(TimeGate.nightHoursText, "8 PM – 8 AM")
        XCTAssertEqual(TimeGate.searchHoursSentence, "8 AM and 8 PM")
    }

    private func date(hour: Int, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 6
        components.day = 15
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)!
    }
}

final class VolumePolicyTests: XCTestCase {
    private let cap: Float = 0.14
    private let floor: Float = 0.09

    func testRetryWindowMatchesTheButtonPressLoop() {
        XCTAssertEqual(VolumePolicy.retryCount, 60)
        XCTAssertEqual(VolumePolicy.retryIntervalNanoseconds, 50_000_000)
        let seconds = Double(VolumePolicy.retryCount) * Double(VolumePolicy.retryIntervalNanoseconds) / 1_000_000_000
        XCTAssertEqual(seconds, 3, accuracy: 0.001)
    }

    func testMaxedVolumeOnOpenKeepsApplyingTheCapUntilTheReadingFalls() {
        // A maxed system volume that only reports the real level after a stale sample.
        let readings: [Float] = [1, 1, cap, cap]
        var applied: [Float] = []
        for reading in readings {
            switch VolumePolicy.step(
                current: reading,
                cap: cap,
                floor: floor,
                shouldEnforce: true,
                capEnabled: true,
                cancelled: false
            ) {
            case .stop:
                XCTFail("in-range or still-high readings should keep the retry loop running")
                return
            case .unchanged:
                break
            case .apply(let volume):
                applied.append(volume)
            }
        }
        XCTAssertEqual(applied, [cap, cap])
    }

    func testVolumeBelowTheFloorAppliesTheFloor() {
        expect(.apply(floor), current: floor - 0.01)
        expect(.unchanged, current: floor)
        expect(.unchanged, current: cap)
        expect(.apply(cap), current: cap + 0.01)
    }

    func testInRangeReadingDoesNotStopTheLoop() {
        expect(.unchanged, current: (cap + floor) / 2)
        expect(.unchanged, current: .nan)
    }

    func testEnforcementOffOrCancelledDoesNotWrite() {
        expect(.stop, current: 1, shouldEnforce: false, capEnabled: true)
        expect(.stop, current: 0, shouldEnforce: true, capEnabled: false)
        expect(.stop, current: 1, shouldEnforce: false, capEnabled: false)
        expect(.stop, current: 1, shouldEnforce: true, capEnabled: true, cancelled: true)
    }

    func testCapIsChosenBeforeTheFloor() {
        // Same order as the previous loop: a reading above the cap is pulled to the cap
        // even when the floor and cap have been set in the wrong order.
        expect(.apply(0.10), current: 0.50, cap: 0.10, floor: 0.40)
        expect(.apply(0.40), current: 0.05, cap: 0.10, floor: 0.40)
    }

    private func expect(
        _ expected: VolumePolicy.Step,
        current: Float,
        cap: Float? = nil,
        floor: Float? = nil,
        shouldEnforce: Bool = true,
        capEnabled: Bool = true,
        cancelled: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let step = VolumePolicy.step(
            current: current,
            cap: cap ?? self.cap,
            floor: floor ?? self.floor,
            shouldEnforce: shouldEnforce,
            capEnabled: capEnabled,
            cancelled: cancelled
        )
        switch (step, expected) {
        case (.stop, .stop), (.unchanged, .unchanged):
            break
        case (.apply(let actual), .apply(let want)):
            XCTAssertEqual(actual, want, file: file, line: line)
        default:
            XCTFail("expected \(String(describing: expected)), got \(String(describing: step))", file: file, line: line)
        }
    }
}

final class EpisodeAgeFilterTests: XCTestCase {
    func testOlderThanIncludesUndatedAndExcludesYoungEpisodes() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = makeEpisode(
            guid: "old",
            pubDateTimestamp: now.addingTimeInterval(-90 * 24 * 60 * 60).timeIntervalSince1970
        )
        let young = makeEpisode(
            guid: "young",
            pubDateTimestamp: now.addingTimeInterval(-2 * 24 * 60 * 60).timeIntervalSince1970
        )
        let undated = makeEpisode(guid: "undated", pubDateTimestamp: nil)

        let picked = [old, young, undated].olderThan(days: 60, now: now).map(\.guid)
        XCTAssertEqual(picked, ["old", "undated"])
    }
}

final class RSSParserTests: XCTestCase {
    func testDurationsAndDates() {
        let parser = RSSParser(feedURL: "https://feeds.example.com/show")
        let episodes = parser.parse(data: Data(sampleFeed.utf8))
        XCTAssertFalse(parser.parseFailed)
        XCTAssertEqual(episodes.map(\.duration), ["3661", "45:30", "1:02:03"])
        XCTAssertEqual(episodes.map(\.guid), ["sec-1", "mmss-1", "hh-1"])
        XCTAssertEqual(episodes.map(\.podcastTitle), ["Sample Show", "Sample Show", "Sample Show"])

        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 2002
        components.month = 10
        components.day = 2
        components.hour = 13
        let expected = components.date!.timeIntervalSince1970
        XCTAssertEqual(episodes[0].pubDateTimestamp ?? -1, expected, accuracy: 1)
        XCTAssertFalse(episodes[0].pubDate.isEmpty)
        XCTAssertNotEqual(episodes[0].pubDate, "Wed, 02 Oct 2002 13:00:00 +0000")

        XCTAssertNil(episodes[1].pubDateTimestamp)
        XCTAssertEqual(episodes[1].pubDate, "not-a-date")
        XCTAssertNil(episodes[2].pubDateTimestamp)
    }

    func testEmptyFeed() {
        let parser = RSSParser(feedURL: "https://feeds.example.com/empty")
        let episodes = parser.parse(data: Data(emptyFeed.utf8))
        XCTAssertFalse(parser.parseFailed)
        XCTAssertTrue(episodes.isEmpty)
    }

    func testInvalidFeed() {
        let parser = RSSParser(feedURL: "https://feeds.example.com/bad")
        let episodes = parser.parse(data: Data("this is not xml <<<".utf8))
        XCTAssertTrue(parser.parseFailed)
        XCTAssertTrue(episodes.isEmpty)
    }

    func testBlankTitleFallsBackToHostThenUnknown() {
        let parser = RSSParser(feedURL: "https://feeds.example.com/blank")
        let episodes = parser.parse(data: Data(blankTitleFeed.utf8))
        XCTAssertEqual(episodes.first?.podcastTitle, "")
        let hostURL = URL(string: "https://feeds.example.com/blank")!
        XCTAssertEqual(FeedService.podcastTitle(from: episodes, feedURL: hostURL), "feeds.example.com")

        let titled = RSSParser(feedURL: "https://feeds.example.com/show").parse(data: Data(sampleFeed.utf8))
        XCTAssertEqual(FeedService.podcastTitle(from: titled, feedURL: hostURL), "Sample Show")

        let noHost = URL(string: "feed:show")!
        XCTAssertEqual(FeedService.podcastTitle(from: episodes, feedURL: noHost), "Unknown Podcast")
    }
}

final class FeedServiceTests: XCTestCase {
    private let feedURL = "https://feeds.example.test/feed.xml"

    override func setUp() {
        super.setUp()
        _ = URLProtocol.registerClass(FeedServiceURLProtocol.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(FeedServiceURLProtocol.self)
        FeedServiceURLProtocol.stub = nil
        FeedServiceURLProtocol.lastRequest = nil
        super.tearDown()
    }

    func testInvalidURL() async {
        do {
            _ = try await FeedService.load(feedURL: "not a url")
            XCTFail("expected an invalid URL")
        } catch FeedError.invalidURL {
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testLoadsFixtureOverHTTP() async throws {
        FeedServiceURLProtocol.stub = .init(body: Data(sampleFeed.utf8))
        let feed = try await FeedService.load(feedURL: feedURL)
        XCTAssertEqual(feed.episodes.count, 3)
        XCTAssertFalse(feed.parseFailed)
        XCTAssertEqual(feed.episodes.map(\.duration), ["3661", "45:30", "1:02:03"])
    }

    func testFeedRequestDoesNotForceIdentityEncoding() async throws {
        FeedServiceURLProtocol.stub = .init(body: Data(sampleFeed.utf8))
        _ = try await FeedService.load(feedURL: feedURL)
        let request = FeedServiceURLProtocol.lastRequest
        let acceptEncoding = request?.value(forHTTPHeaderField: "Accept-Encoding")?.lowercased() ?? ""
        XCTAssertFalse(acceptEncoding.contains("identity"))
        XCTAssertEqual(request?.value(forHTTPHeaderField: "User-Agent"), "Mozilla/5.0")
    }

    func testLoadsGzipCompressedFixtureOverHTTP() async throws {
        // URLProtocol bypasses URLSession's transport decoder, so the stub returns
        // the already-inflated feed. The request still must not force identity encoding.
        FeedServiceURLProtocol.stub = .init(
            body: Data(sampleFeed.utf8),
            headers: [
                "Content-Type": "application/rss+xml",
                "Content-Encoding": "gzip",
            ]
        )
        let feed = try await FeedService.load(feedURL: feedURL)
        XCTAssertEqual(feed.episodes.count, 3)
        XCTAssertFalse(feed.parseFailed)
        XCTAssertEqual(feed.episodes.map(\.guid), ["sec-1", "mmss-1", "hh-1"])
        let acceptEncoding = FeedServiceURLProtocol.lastRequest?.value(forHTTPHeaderField: "Accept-Encoding")?.lowercased() ?? ""
        XCTAssertFalse(acceptEncoding.contains("identity"))
    }

    func testHTTPError() async throws {
        FeedServiceURLProtocol.stub = .init(status: 500, body: Data("nope".utf8))
        do {
            _ = try await FeedService.load(feedURL: feedURL)
            XCTFail("expected an HTTP error")
        } catch FeedError.httpStatus(500) {
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}

private final class FeedServiceURLProtocol: URLProtocol {
    struct Stub {
        var status: Int = 200
        var body: Data
        var headers: [String: String] = ["Content-Type": "application/rss+xml"]
    }

    static var stub: Stub?
    static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "feeds.example.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lastRequest = request
        guard let stub = Self.stub, let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: stub.status,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class LibraryDataTests: XCTestCase {
    func testExtraAuthorKeyAndMissingKeysStillDecode() throws {
        let old = """
        {"podcasts":[{"title":"Show","author":"Ada","artworkURL":"https://example.com/a.png","feedURL":"https://feeds.example.com/show"}],"downloadedEpisodeGUIDs":["ep-1"]}
        """
        let library = try JSONDecoder().decode(LibraryData.self, from: Data(old.utf8))
        XCTAssertEqual(library.podcasts.map(\.title), ["Show"])
        XCTAssertEqual(library.podcasts.map(\.feedURL), ["https://feeds.example.com/show"])
        XCTAssertEqual(library.downloadedEpisodeGUIDs, ["ep-1"])
        XCTAssertTrue(library.playbackPositions.isEmpty)
        XCTAssertTrue(library.playedEpisodeGUIDs.isEmpty)
        XCTAssertNil(library.lastPlayedEpisodeGUID)
        XCTAssertNil(library.lastPlayedFeedURL)
        XCTAssertTrue(library.crownPodcastRotation.isEmpty)
        XCTAssertTrue(library.podcastSkipSeconds.isEmpty)

        let sparse = try JSONDecoder().decode(LibraryData.self, from: Data("{}".utf8))
        XCTAssertTrue(sparse.podcasts.isEmpty)
        XCTAssertTrue(sparse.downloadedEpisodeGUIDs.isEmpty)
    }

    func testCorruptFileIsMovedAsideAndALaterSaveCanReplaceIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietcast-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let libraryURL = directory.appendingPathComponent("library.json")
        try Data("{\"podcasts\":\"nope\"}".utf8).write(to: libraryURL)

        let persistence = PersistenceManager()
        persistence.storageDirectoryOverride = directory
        let loaded = persistence.loadLibrary()
        XCTAssertTrue(loaded.podcasts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: libraryURL.path))

        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("library.json.corrupt-") }
        XCTAssertEqual(backups.count, 1)

        persistence.update(flushImmediately: true) { library in
            library.podcasts = [
                Podcast(title: "Recovered", artworkURL: "", feedURL: "https://feeds.example.com/recovered"),
            ]
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: libraryURL.path))
        let restored = try JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: libraryURL))
        XCTAssertEqual(restored.podcasts.map(\.title), ["Recovered"])
        let backupsAfterSave = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("library.json.corrupt-") }
        XCTAssertEqual(backupsAfterSave.count, 1)
    }
}

final class PersistenceSaveTests: XCTestCase {
    func testPeriodicPlaybackProgressSaveIsDebounced() throws {
        let (persistence, directory) = try makePersistence()
        defer { try? FileManager.default.removeItem(at: directory) }

        persistence.savePlaybackProgress(
            seconds: 42,
            guid: "ep-1",
            feedURL: "https://feeds.example.com/show"
        )

        XCTAssertEqual(persistence.playbackPosition(for: "ep-1"), 42)
        XCTAssertNil(libraryOnDisk(in: directory)?.playbackPositions["ep-1"])

        waitForDebouncedSave()

        let saved = try XCTUnwrap(libraryOnDisk(in: directory))
        XCTAssertEqual(saved.playbackPositions["ep-1"], 42)
        XCTAssertEqual(saved.lastPlayedEpisodeGUID, "ep-1")
        XCTAssertEqual(saved.lastPlayedFeedURL, "https://feeds.example.com/show")
    }

    func testImmediatePlaybackProgressFlushWritesNow() throws {
        let (persistence, directory) = try makePersistence()
        defer { try? FileManager.default.removeItem(at: directory) }

        persistence.savePlaybackProgress(
            seconds: 18,
            guid: "ep-2",
            feedURL: "https://feeds.example.com/show",
            flushImmediately: true
        )

        let saved = try XCTUnwrap(libraryOnDisk(in: directory))
        XCTAssertEqual(saved.playbackPositions["ep-2"], 18)
        XCTAssertEqual(saved.lastPlayedEpisodeGUID, "ep-2")
    }

    func testFlushToDiskWritesPendingPlaybackProgress() throws {
        let (persistence, directory) = try makePersistence()
        defer { try? FileManager.default.removeItem(at: directory) }

        persistence.savePlaybackProgress(
            seconds: 27,
            guid: "ep-3",
            feedURL: "https://feeds.example.com/show"
        )
        XCTAssertNil(libraryOnDisk(in: directory)?.playbackPositions["ep-3"])

        persistence.flushToDisk()

        let saved = try XCTUnwrap(libraryOnDisk(in: directory))
        XCTAssertEqual(saved.playbackPositions["ep-3"], 27)
        XCTAssertEqual(saved.lastPlayedEpisodeGUID, "ep-3")
    }

    func testResettingPlaybackPositionStillFlushesImmediately() throws {
        let (persistence, directory) = try makePersistence()
        defer { try? FileManager.default.removeItem(at: directory) }

        persistence.savePlaybackPosition(0, for: "ep-4")

        let saved = try XCTUnwrap(libraryOnDisk(in: directory))
        XCTAssertEqual(saved.playbackPositions["ep-4"], 0)
    }

    private func makePersistence() throws -> (PersistenceManager, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietcast-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let persistence = PersistenceManager()
        persistence.storageDirectoryOverride = directory
        return (persistence, directory)
    }

    private func libraryOnDisk(in directory: URL) -> LibraryData? {
        let url = directory.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LibraryData.self, from: data)
    }

    private func waitForDebouncedSave() {
        Thread.sleep(forTimeInterval: 0.8)
    }
}

final class AppSettingsDefaultTests: XCTestCase {
    func testMissingKeysUseAppSettingsDefaultsAndWritesRoundTrip() {
        let name = "quietcast-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.autoPlayNext)
        XCTAssertEqual(settings.maxVolume, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settings.autoPauseMinutes, 120)
        XCTAssertFalse(settings.noiseCancellationOn)
        XCTAssertEqual(settings.systemVolumeCapNC, 0.20, accuracy: 0.0001)
        XCTAssertEqual(settings.systemVolumeFloorNC, 0.10, accuracy: 0.0001)
        XCTAssertEqual(settings.systemVolumeCapNoNC, 0.14, accuracy: 0.0001)
        XCTAssertEqual(settings.systemVolumeFloorNoNC, 0.09, accuracy: 0.0001)
        XCTAssertEqual(settings.systemVolumeCap, 0.14, accuracy: 0.0001)
        XCTAssertEqual(settings.systemVolumeFloor, 0.09, accuracy: 0.0001)
        XCTAssertTrue(settings.systemVolumeCapEnabled)
        XCTAssertTrue(settings.volumeRangeAlwaysOn)
        XCTAssertEqual(settings.volumeRangeAutoReenableMinutes, 120)
        XCTAssertNil(settings.volumeRangeReenableAt)
        XCTAssertEqual(settings.randomEpisodeAgeDays, 60)
        XCTAssertEqual(settings.randomExcludedFeedURLs, [])
        XCTAssertEqual(settings.playbackRate, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settings.defaultSkipIntroSeconds, 0)

        settings.maxVolume = 0.5
        settings.noiseCancellationOn = true
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.maxVolume, 0.5, accuracy: 0.0001)
        XCTAssertTrue(reloaded.noiseCancellationOn)
        XCTAssertEqual(reloaded.systemVolumeCap, 0.20, accuracy: 0.0001)
    }
}

private let sampleFeed = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
<title>Sample Show</title>
<item>
<title>Seconds</title>
<guid>sec-1</guid>
<pubDate>Wed, 02 Oct 2002 13:00:00 +0000</pubDate>
<itunes:duration>3661</itunes:duration>
<enclosure url="https://example.com/a.mp3" type="audio/mpeg"/>
</item>
<item>
<title>Minutes</title>
<guid>mmss-1</guid>
<pubDate>not-a-date</pubDate>
<itunes:duration>45:30</itunes:duration>
<enclosure url="https://example.com/b.mp3" type="audio/mpeg"/>
</item>
<item>
<title>Hours</title>
<guid>hh-1</guid>
<itunes:duration>1:02:03</itunes:duration>
<enclosure url="https://example.com/c.mp3" type="audio/mpeg"/>
</item>
</channel>
</rss>
"""

private let emptyFeed = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Empty</title></channel></rss>
"""

private let blankTitleFeed = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
<title>   </title>
<item>
<title>Episode</title>
<guid>blank-1</guid>
<enclosure url="https://example.com/e.mp3" type="audio/mpeg"/>
</item>
</channel>
</rss>
"""

private func makeEpisode(guid: String, pubDateTimestamp: Double?) -> Episode {
    Episode(
        guid: guid,
        title: guid,
        descriptionText: "",
        pubDate: "",
        pubDateTimestamp: pubDateTimestamp,
        duration: "",
        audioURL: "https://example.com/\(guid).mp3",
        podcastTitle: "Show",
        artworkURL: ""
    )
}
