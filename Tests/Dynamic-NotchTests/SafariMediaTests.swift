import XCTest
@testable import DynamicNotch

final class SafariMediaTests: XCTestCase {
    private let separator = "\u{1e}"

    func testReportsPermissionAndReadFailuresSeparatelyFromIdle() {
        XCTAssertEqual(SafariMedia.decode((1, "Not authorized to send Apple events. (-1743)")).status, .automation)
        XCTAssertEqual(SafariMedia.decode((1, "AppleEvent would require consent. (-1744)")).status, .automationConsentRequired)
        XCTAssertEqual(SafariMedia.decode((0, "javaScriptDisabled")).status, .javaScriptDisabled)
        XCTAssertEqual(SafariMedia.decode((1, "AppleEvent timed out. (-1712)")).status, .browserTimeout)
        XCTAssertEqual(SafariMedia.decode((0, "noYouTubeTab")).status, .noYouTubeTab)
        XCTAssertEqual(SafariMedia.decode((0, "connected" + separator + #"{"status":"idle"}"#)).status, .idle)
        XCTAssertEqual(SafariMedia.decode((0, "connected" + separator + #"{"status":"unsupportedPage"}"#)).status, .unsupportedPage)
        XCTAssertEqual(SafariMedia.decode((0, "connected" + separator + "pageError")).status, .scriptFailed)
        XCTAssertEqual(SafariMedia.decode((0, "connected" + separator + "scanLimited")).status, .scanLimited)
    }

    func testChoosesPlayingSafariTabAndPrefersCurrentAmongPlayingTabs() throws {
        let paused = track("Paused", playing: false)
        let first = track("First", playing: true)
        let preferred = track("Preferred", playing: true)
        struct Reply: Encodable { let status = "ready"; let media: BrowserPlayback }
        let records = try [paused, first, preferred].map {
            String(decoding: try JSONEncoder().encode(Reply(media: $0)), as: UTF8.self)
        }
        let response: (Int32, String) = (0, (["connected", "pageError"] + records).joined(separator: separator))
        XCTAssertEqual(SafariMedia.decode(response, preferred: paused.id).media?.id, first.id)
        XCTAssertEqual(SafariMedia.decode(response, preferred: preferred.id).media?.id, preferred.id)
    }

    func testDiagnosticsIncludeCodesAndCountsWithoutPageMetadata() throws {
        let media = track("Private title", playing: true)
        struct Reply: Encodable { let status = "ready"; let media: BrowserPlayback }
        let data = try JSONEncoder().encode(Reply(media: media))
        let response = ["connected", "pageError:-1728", String(decoding: data, as: UTF8.self)].joined(separator: separator)
        let result = SafariMedia.decode((0, response))
        XCTAssertEqual(result.media, media)
        XCTAssertEqual(result.appleEventCode, -1728)
        XCTAssertEqual(result.tabsChecked, 2)
        XCTAssertEqual(result.tabFailures, 1)
        XCTAssertFalse(result.diagnostic.contains(media.title))
        XCTAssertFalse(result.diagnostic.contains(media.id.uuidString))
        XCTAssertEqual(SafariMedia.decode((124, "")).status, .browserTimeout)
        XCTAssertEqual(SafariMedia.decode((0, "javaScriptDisabled:-10000")).appleEventCode, -10000)
        XCTAssertEqual(SafariMedia.decode((0, "connected" + separator + #"{"status":"ready"}"#)).status, .scriptFailed)
    }

    @MainActor func testSafariOptInFeedsUnifiedPlayerAndReplacesPausedMusic() async throws {
        let suite = "DynamicNotch.SafariTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let safari = track("Safari test playback", playing: true)
        let music = ["paused", "Paused Music", "Artist", "40", "190", "music", "", ""].joined(separator: separator)
        let store = MediaStore(defaults: defaults, running: { [.music, .safari].contains($0) },
                               run: { _ in (0, music) }, musicCover: { _ in nil }, polls: false,
                               safariProbe: { _, _ in .init(status: .ready, media: safari) })
        store.refresh()
        for _ in 0..<30 where store.track == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.track?.title, "Paused Music")
        defaults.set(true, forKey: "Notch.safariMedia")
        store.reloadConfiguration()
        for _ in 0..<30 where store.source != .safari { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.source, .safari)
        XCTAssertEqual(store.track?.title, safari.title)
        XCTAssertTrue(store.canSeek)
        XCTAssertTrue(store.supports(.toggle))
        defaults.set(false, forKey: "Notch.safariMedia")
        store.reloadConfiguration()
        XCTAssertEqual(store.source, .music)
    }

    @MainActor func testSafariTransientFailureKeepsPlaybackAndClosingTabRestoresPausedMusic() async throws {
        let suite = "DynamicNotch.SafariLifecycle." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = track("First video", playing: true)
        let next = track("Next video", playing: true)
        let replies: [SafariMedia.Result] = [.init(status: .ready, media: first), .init(status: .browserTimeout),
                                           .init(status: .ready, media: next), .init(status: .noYouTubeTab)]
        var remaining = ArraySlice(replies)
        let music = ["paused", "Paused Music", "Artist", "40", "190", "music", "", ""].joined(separator: separator)
        defaults.set(true, forKey: "Notch.safariMedia")
        let store = MediaStore(defaults: defaults, running: { [.music, .safari].contains($0) },
                               run: { _ in (0, music) }, musicCover: { _ in nil }, polls: false,
                               safariProbe: { _, _ in remaining.popFirst() ?? .init(status: .noYouTubeTab) })
        for reply in replies {
            store.refresh()
            for _ in 0..<40 where store.safariDiagnostic != reply.diagnostic ||
                (reply.media != nil && store.track?.title != reply.media?.title) {
                try await Task.sleep(for: .milliseconds(15))
            }
            switch reply.status {
            case .browserTimeout: XCTAssertEqual(store.track?.title, first.title)
            case .noYouTubeTab: XCTAssertEqual(store.track?.title, "Paused Music")
            default: XCTAssertEqual(store.track?.title, reply.media?.title)
            }
        }
    }

    private func track(_ title: String, playing: Bool) -> BrowserPlayback {
        BrowserPlayback(id: UUID(), title: title, artist: "Creator", album: "", artwork: nil,
                        playing: playing, position: 20, duration: 100, rate: 1, seek: true)
    }
}
