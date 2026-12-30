import XCTest
@testable import DynamicNotch

final class BrowserMediaTests: XCTestCase {
    @MainActor
    func testBrowserKeepsTransportAndSeekIndependentAndInvalidatesOldTracks() throws {
        let suite = "Notch.BrowserCommands." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "Notch.browserMedia")
        let store = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let instance = UUID()
        let video = playback()
        let packet = BrowserPacket(source: .firefox, report: .init(instance: instance, media: video))
        store.receiveBrowser(packet)
        let revision = store.playbackRevision
        XCTAssertTrue(store.send(.toggle))
        store.seek(to: 22)
        store.seek(to: 49)
        XCTAssertEqual(store.receiveBrowser(packet).command?.action, .toggle)
        XCTAssertEqual(store.receiveBrowser(packet).command, .init(id: video.id, action: .seek, position: 49))
        XCTAssertNil(store.receiveBrowser(packet).command)
        XCTAssertEqual(store.playbackRevision, revision)

        store.seek(to: 10)
        XCTAssertTrue(store.send(.toggle))
        let newVideo = BrowserPacket(source: .firefox, report: .init(instance: instance, media: playback()))
        XCTAssertNil(store.receiveBrowser(newVideo).command)
        XCTAssertNil(store.receiveBrowser(packet).command)
        XCTAssertGreaterThan(store.playbackRevision, revision)
    }

    @MainActor
    func testDesktopTransportTargetsTheSelectedAppleMusicOrSpotifyAdapter() async throws {
        for source: MediaSource in [.music, .spotify] {
            let suite = "Notch.DesktopCommands." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let actions = ["playpause", "set player position to 42.000", "previous track", "next track"]
            let sent = expectation(description: "\(source) transport commands")
            sent.expectedFulfillmentCount = actions.count
            let lock = NSLock()
            var delivered: [String] = []
            let metadata = ["paused", "Fixture", "Artist", "20", "120", "id", "", ""].joined(separator: "\u{1e}")
            let store = MediaStore(defaults: defaults, running: { $0 == source }, run: { script in
                if script.contains("tell application id \"\(source.bundleID)\""),
                   let action = actions.first(where: { script.contains("\n        \($0)\n") }) {
                    lock.withLock { delivered.append(action) }
                    sent.fulfill()
                }
                return (0, metadata)
            }, musicCover: { _ in nil }, polls: false)
            store.refresh()
            for _ in 0..<35 where !store.live { try await Task.sleep(for: .milliseconds(15)) }
            XCTAssertEqual(store.source, source)
            XCTAssertTrue(store.send(.toggle))
            store.seek(to: 42)
            XCTAssertTrue(store.send(.previous))
            XCTAssertTrue(store.send(.next))
            await fulfillment(of: [sent], timeout: 2)
            XCTAssertEqual(lock.withLock { delivered }, actions)
        }
    }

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

    func testBrowserArtworkUsesOnlyBoundedInlineImages() {
        XCTAssertEqual(playback(artwork: "data:image/png;base64,AA==").thumbnailData, Data([0]))
        XCTAssertNil(playback(artwork: "https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg").thumbnailData)
        XCTAssertNil(playback(artwork: "data:image/svg+xml;base64,AA==").thumbnailData)
        XCTAssertNil(playback(artwork: "data:image/jpeg;base64,invalid").thumbnailData)
        XCTAssertNil(playback(artwork: "data:image/webp;base64," + String(repeating: "AAAA", count: 2200)).thumbnailData)
    }

    @MainActor
    func testSequencedBrowserReportsDiscardReplaysAndRejectSeekWithoutLosingPlayback() throws {
        let suite = "Notch.BrowserSequencing." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "Notch.browserMedia")
        let store = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let instance = UUID()
        let media = playback()
        func packet(_ sequence: UInt64, media: BrowserPlayback?, receipt: BrowserReceipt? = nil) -> BrowserPacket {
            BrowserPacket(source: .chrome, report: .init(instance: instance, media: media, sequence: sequence, receipt: receipt))
        }
        store.receiveBrowser(packet(1, media: media))
        store.seek(to: 49)
        let next = try XCTUnwrap(store.receiveBrowser(packet(2, media: media)).command)
        let request = try XCTUnwrap(next.request)
        XCTAssertEqual(next.position, 49)
        XCTAssertNil(store.receiveBrowser(packet(2, media: media)).command)
        let denied = BrowserReceipt(request: request, id: media.id, applied: false)
        store.receiveBrowser(packet(3, media: media, receipt: denied))
        XCTAssertLessThan(store.elapsedPosition(), 20)
        store.receiveBrowser(packet(4, media: nil))
        store.receiveBrowser(packet(2, media: media))
        XCTAssertNil(store.track)
    }

}
