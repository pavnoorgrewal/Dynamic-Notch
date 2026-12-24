import XCTest
@testable import DynamicNotch

final class BrowserMediaTests: XCTestCase {
    private func playback(id: UUID = UUID(), playing: Bool = true, seek: Bool = true, duration: Double? = 220,
                          artwork: String? = nil) -> BrowserPlayback {
        BrowserPlayback(id: id, title: "Video title", artist: "Creator", album: "", artwork: artwork,
                        playing: playing, position: 16, duration: duration, rate: 1.5, seek: seek)
    }

    @MainActor
    func testBrowserWinsOverPausedMusicAndDoesNotWriteBrowserHistory() async throws {
        let suite = "Notch.BrowserTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "Notch.browserMedia")
        let music = ["paused", "Music title", "", "0", "120", "song", "", ""].joined(separator: "\u{1e}")
        let media = MediaStore(defaults: defaults, running: { $0 == .music }, run: { _ in (0, music) },
                               musicCover: { _ in nil }, polls: false)
        media.refresh()
        let deadline = Date.now.addingTimeInterval(2)
        while media.track == nil && Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(media.track?.title, "Music title")

        let instance = UUID()
        let browser = playback()
        let report = BrowserPacket(source: .chrome, report: BrowserExchange(instance: instance, media: browser))
        media.receiveBrowser(report)
        XCTAssertEqual(media.source, .chrome)
        XCTAssertEqual(media.navigationSource, .chrome)
        XCTAssertEqual(media.track?.artist, "Creator")
        XCTAssertEqual(media.track?.rate, 1.5)
        XCTAssertTrue(media.supports(.toggle))
        XCTAssertFalse(media.supports(.next))
        XCTAssertTrue(media.canSeek)
        XCTAssertNil(media.artwork)
        XCTAssertEqual(media.history.map(\.track.title), ["Music title"])

        media.seek(to: 44.5)
        XCTAssertEqual(media.receiveBrowser(report).command, BrowserInstruction(id: browser.id, action: .seek, position: 44.5))
        XCTAssertNil(media.receiveBrowser(report).command)
        media.send(.next)
        XCTAssertNil(media.receiveBrowser(report).command)
        media.send(.toggle)
        let next = playback()
        XCTAssertNil(media.receiveBrowser(BrowserPacket(source: .chrome, report: BrowserExchange(instance: instance, media: next))).command)
        XCTAssertEqual(media.track?.id, next.id.uuidString)
        media.receiveBrowser(BrowserPacket(source: .chrome, report: BrowserExchange(instance: instance, media: nil)))
        XCTAssertEqual(media.source, .music)
        XCTAssertEqual(media.track?.title, "Music title")
    }

    @MainActor
    func testBrowserRequiresOptInAndCompetingHeartbeatsDoNotStealFocus() throws {
        let suite = "Notch.BrowserTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        let a = playback(seek: false, duration: nil)
        let b = playback()
        let date = Date.now
        let first = BrowserPacket(source: .chrome, report: BrowserExchange(instance: UUID(), media: a))
        let second = BrowserPacket(source: .firefox, report: BrowserExchange(instance: UUID(), media: b))
        media.receiveBrowser(first, at: date)
        XCTAssertNil(media.track)
        defaults.set(true, forKey: "Notch.browserMedia")
        media.receiveBrowser(first, at: date)
        XCTAssertFalse(media.canSeek)
        media.receiveBrowser(second, at: date.addingTimeInterval(1))
        XCTAssertEqual(media.source, .firefox)
        media.receiveBrowser(first, at: date.addingTimeInterval(2))
        XCTAssertEqual(media.source, .firefox)
        defaults.set(false, forKey: "Notch.browserMedia")
        media.refresh()
        XCTAssertNil(media.track)
    }

    func testArtworkRestrictsBrowserRequestsToExpectedImageHosts() {
        XCTAssertNotNil(playback(artwork: "https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg").thumbnail)
        XCTAssertNil(playback(artwork: "http://127.0.0.1/image.jpg").thumbnail)
        XCTAssertNil(playback(artwork: "https://i.ytimg.com@localhost/vi/hq.jpg").thumbnail)
        XCTAssertNil(playback(artwork: "https://i.ytimg.com/vi/test.jpg?user=someone").thumbnail)
    }
}
