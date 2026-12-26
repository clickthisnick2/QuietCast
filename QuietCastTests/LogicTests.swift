import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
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
        let server = try FixtureHTTPServer(body: Data(sampleFeed.utf8))
        defer { server.stop() }
        let feed = try await FeedService.load(feedURL: server.url)
        XCTAssertEqual(feed.episodes.count, 3)
        XCTAssertFalse(feed.parseFailed)
        XCTAssertEqual(feed.episodes.map(\.duration), ["3661", "45:30", "1:02:03"])
    }

    func testFeedRequestDoesNotForceIdentityEncoding() async throws {
        let server = try FixtureHTTPServer(body: Data(sampleFeed.utf8))
        defer { server.stop() }
        _ = try await FeedService.load(feedURL: server.url)
        let request = server.lastRequest.lowercased()
        XCTAssertFalse(request.contains("accept-encoding: identity"))
        XCTAssertTrue(request.contains("user-agent: mozilla/5.0"))
    }

    func testLoadsGzipCompressedFixtureOverHTTP() async throws {
        let server = try FixtureHTTPServer(
            body: Data(gzippedSampleFeed),
            contentEncoding: "gzip"
        )
        defer { server.stop() }
        let feed = try await FeedService.load(feedURL: server.url)
        XCTAssertEqual(feed.episodes.count, 3)
        XCTAssertFalse(feed.parseFailed)
        XCTAssertEqual(feed.episodes.map(\.guid), ["sec-1", "mmss-1", "hh-1"])
        let request = server.lastRequest.lowercased()
        XCTAssertFalse(request.contains("accept-encoding: identity"))
    }

    func testHTTPError() async throws {
        let server = try FixtureHTTPServer(body: Data("nope".utf8), status: 500)
        defer { server.stop() }
        do {
            _ = try await FeedService.load(feedURL: server.url)
            XCTFail("expected an HTTP error")
        } catch FeedError.httpStatus(500) {
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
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

/// gzip of `sampleFeed`, used to confirm URLSession inflates compressed feeds.
private let gzippedSampleFeed: [UInt8] = [
    31, 139, 8, 0, 0, 0, 0, 0, 2, 3, 157, 146, 65, 79, 196, 32, 16, 133, 239, 253, 21, 132, 171, 182, 208, 86, 55, 134, 208, 238, 197, 24, 47, 198, 195, 106, 60, 179, 48, 217, 146, 20, 104, 10, 216, 245, 223, 203, 238, 106, 170, 141, 49, 186, 132, 195, 228, 241, 24, 190, 71, 134, 175, 247, 166, 71, 175, 48, 122, 237, 108, 131, 203, 130, 98, 4, 86, 58, 165, 237, 174, 193, 207, 79, 119, 249, 13, 94, 183, 25, 31, 189, 159, 93, 213, 193, 149, 238, 89, 207, 116, 136, 22, 124, 131, 187, 16, 6, 70, 200, 52, 77, 197, 73, 42, 164, 51, 68, 5, 229, 201, 224, 148, 20, 62, 228, 169, 119, 145, 4, 156, 186, 201, 78, 88, 11, 125, 170, 130, 14, 61, 180, 27, 97, 134, 30, 208, 166, 115, 19, 39, 39, 41, 227, 58, 128, 153, 29, 32, 157, 85, 126, 62, 221, 69, 173, 90, 15, 50, 47, 57, 57, 214, 25, 31, 226, 246, 86, 4, 104, 95, 64, 93, 34, 90, 161, 71, 25, 80, 69, 83, 81, 214, 140, 210, 180, 209, 5, 77, 139, 147, 79, 227, 225, 141, 3, 43, 83, 113, 20, 33, 69, 107, 235, 213, 42, 245, 91, 170, 25, 79, 95, 210, 59, 31, 71, 64, 113, 236, 79, 105, 125, 138, 11, 251, 35, 248, 49, 171, 40, 204, 80, 99, 20, 222, 6, 104, 176, 136, 74, 59, 98, 6, 216, 97, 146, 174, 147, 143, 44, 223, 34, 61, 104, 27, 3, 44, 35, 25, 227, 253, 15, 153, 172, 11, 185, 200, 85, 42, 127, 195, 191, 186, 102, 53, 61, 147, 127, 251, 95, 254, 123, 23, 199, 37, 125, 215, 125, 97, 95, 98, 148, 140, 86, 140, 214, 103, 242, 201, 63, 240, 145, 121, 176, 72, 154, 216, 54, 123, 7, 139, 197, 102, 137, 223, 2, 0, 0
]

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

/// Tiny HTTP server so FeedService can be tested without the network.
private final class FixtureHTTPServer {
    let url: String
    private let server: Server

    var lastRequest: String { server.lastRequest }

    init(body: Data, status: Int = 200, contentEncoding: String? = nil) throws {
        let socket = Server()
        socket.start(body: body, status: status, contentEncoding: contentEncoding)
        server = socket
        url = "http://127.0.0.1:\(socket.port)/feed.xml"
    }

    func stop() {
        server.stop()
    }
}

private final class Server {
    private var fd: Int32 = -1
    private var client: Int32 = -1
    private(set) var port: UInt16 = 0
    private var running = true
    private(set) var lastRequest = ""

    func start(body: Data, status: Int, contentEncoding: String? = nil) {
        fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        var option: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &option, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                _ = bind(fd, raw, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        _ = listen(fd, 1)
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                _ = getsockname(fd, raw, &length)
            }
        }
        port = UInt16(bigEndian: bound.sin_port)

        let encodingHeader = contentEncoding.map { "Content-Encoding: \($0)\r\n" } ?? ""
        let header = """
        HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r
        Content-Type: application/rss+xml\r
        \(encodingHeader)Content-Length: \(body.count)\r
        Connection: close\r
        \r

        """
        let payload = Data(header.utf8) + body
        let listenFD = fd
        Thread.detachNewThread {
            var clientAddress = sockaddr_in()
            var clientLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let accepted = withUnsafeMutablePointer(to: &clientAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                    accept(listenFD, raw, &clientLength)
                }
            }
            self.client = accepted
            guard accepted >= 0 else { return }
            var buffer = [UInt8](repeating: 0, count: 2048)
            let bytesRead = read(accepted, &buffer, buffer.count)
            if bytesRead > 0 {
                self.lastRequest = String(decoding: buffer.prefix(bytesRead), as: UTF8.self)
            }
            payload.withUnsafeBytes { raw in
                _ = write(accepted, raw.baseAddress, raw.count)
            }
            close(accepted)
        }
        Thread.sleep(forTimeInterval: 0.05)
    }

    func stop() {
        running = false
        if client >= 0 { close(client) }
        if fd >= 0 { close(fd) }
    }
}
