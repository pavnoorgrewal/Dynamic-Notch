import AppKit
import XCTest
@testable import DynamicNotch

final class MediaArtworkTests: XCTestCase {
    @MainActor
    func testOutgoingCoverDuringLoadingAndLateArtworkIsIgnored() async throws {
        let suite = "DynamicNotch.Artwork." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = NSLock()
        var selection = "first"
        var requests: [String] = []
        let delayedCover = DispatchSemaphore(value: 0)
        defer { delayedCover.signal() }
        let warm = try XCTUnwrap(makeCover(red: 0.95, blue: 0.12))
        let cool = try XCTUnwrap(makeCover(red: 0.12, blue: 0.95))
        let media = MediaStore(defaults: defaults, running: { $0 == .music }, run: { _ in
            let current = lock.withLock { selection }
            return (0, ["playing", current, "Artist", "0", "180", current, "", "Album"].joined(separator: "\u{1e}"))
        }, musicCover: { track in
            lock.withLock { requests.append(track) }
            if track == "slow" {
                _ = delayedCover.wait(timeout: .now() + 4)
                return warm
            }
            switch track {
            case "first": return warm
            case "replacement": return cool
            default: return nil
            }
        }, polls: false)

        media.refresh()
        await waitUntil { media.artwork != nil }
        let first = try XCTUnwrap(media.artwork)
        let firstAccent = try XCTUnwrap(media.artworkAccent)

        lock.withLock { selection = "slow" }
        media.refresh()
        await waitUntil { lock.withLock { requests.contains("slow") } }
        XCTAssertEqual(media.track?.id, "slow")
        XCTAssertNil(media.artwork)
        XCTAssertNil(media.artworkAccent)
        XCTAssertTrue(media.artworkIsLoading)
        XCTAssertTrue(media.outgoingArtwork === first)

        lock.withLock { selection = "replacement" }
        media.refresh()
        await waitUntil { media.track?.id == "replacement" }
        XCTAssertTrue(media.outgoingArtwork === first)
        await waitUntil { media.artwork != nil && media.artwork !== first }
        let replacement = try XCTUnwrap(media.artwork)
        XCTAssertFalse(replacement === first)
        XCTAssertNotEqual(media.artworkAccent, firstAccent)
        XCTAssertFalse(media.artworkIsLoading)

        delayedCover.signal()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(media.artwork === replacement)

        lock.withLock { selection = "missing" }
        media.refresh()
        await waitUntil { media.track?.id == "missing" && !media.artworkIsLoading }
        XCTAssertNil(media.artwork)
        XCTAssertNil(media.artworkPresentation)

        lock.withLock { selection = "also-missing" }
        media.refresh()
        await waitUntil { media.track?.id == "also-missing" }
        XCTAssertNil(media.outgoingArtwork)
    }

    @MainActor
    func testArtworkDirectionStartsAtSkipAndTracksLatestIntent() async throws {
        let suite = "DynamicNotch.ArtworkDirection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = NSLock()
        let firstSkip = DispatchSemaphore(value: 0)
        defer { firstSkip.signal() }
        var index = 1
        let cover = try XCTUnwrap(makeCover(red: 0.82, blue: 0.31))
        let store = MediaStore(defaults: defaults, running: { $0 == .music }, run: { script in
            if script.contains("return \"ACK\"") {
                if script.contains("next track") {
                    _ = firstSkip.wait(timeout: .now() + 3)
                    lock.withLock { index += 1 }
                } else if script.contains("previous track") {
                    lock.withLock { index = max(1, index - 1) }
                }
                return (0, "ACK")
            }
            let track = lock.withLock { index }
            return (0, ["playing", "Track \(track)", "Artist", "0", "180", "\(track)", "", ""]
                .joined(separator: "\u{1e}"))
        }, musicCover: { _ in cover }, polls: false)

        store.refresh()
        await waitUntil { store.artwork != nil }
        let initial = try XCTUnwrap(store.artwork)
        XCTAssertTrue(store.send(.next))
        XCTAssertEqual(store.artworkDirection, .next)
        XCTAssertTrue(store.artworkIsTurning)
        XCTAssertEqual(store.track?.id, "1")
        XCTAssertTrue(store.displayedArtwork?.image === initial)
        firstSkip.signal()

        await waitUntil { store.track?.id == "2" && store.artwork != nil }
        XCTAssertEqual(store.track?.id, "2")
        XCTAssertEqual(store.artworkDirection, .next)
        XCTAssertFalse(store.artworkIsTurning)
        XCTAssertTrue(store.send(.previous))
        XCTAssertEqual(store.artworkDirection, .previous)
        XCTAssertTrue(store.artworkIsTurning)
        await waitUntil { store.track?.id == "1" && store.artwork != nil }
        XCTAssertEqual(store.track?.id, "1")
        XCTAssertEqual(store.artworkDirection, .previous)
        XCTAssertFalse(store.artworkIsTurning)

        firstSkip.signal()
        XCTAssertTrue(store.send(.next))
        XCTAssertTrue(store.send(.previous))
        XCTAssertEqual(store.artworkPreviewDirection, .previous)
        await waitUntil { !store.artworkIsTurning }
        XCTAssertEqual(store.track?.id, "1")
        XCTAssertFalse(store.artworkIsTurning)
        XCTAssertNotNil(store.displayedArtwork)
    }

    func testRepeatCyclesThroughSupportedModes() {
        XCTAssertEqual(MusicRepeat.off.next, .all)
        XCTAssertEqual(MusicRepeat.all.next, .one)
        XCTAssertEqual(MusicRepeat.one.next, .off)
    }

    @MainActor
    func testNowPlayingPrefersLargeCoverOverSavedThumbnailAndFallsBackToHistory() async throws {
        let suite = "DynamicNotch.Artwork." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let full = try XCTUnwrap(makeCover(red: 0.2, blue: 0.8, size: 640))
        let old = try XCTUnwrap(makeCover(red: 0.8, blue: 0.2))
        let oldData = try XCTUnwrap(NSBitmapImageRep(cgImage: old).representation(using: .png, properties: [:]))
        let track = MediaTrack(id: "track", title: "Track", artist: "Artist", playing: true, elapsed: 0, duration: 120)
        defaults.set(try JSONEncoder().encode([RecentTrack(source: .music, track: track, artwork: oldData)]),
                     forKey: "Media.history")
        let output = ["playing", "Track", "Artist", "0", "120", "track", "", ""].joined(separator: "\u{1e}")
        let media = MediaStore(defaults: defaults, running: { $0 == .music }, run: { _ in (0, output) },
                               musicCover: { _ in full }, polls: false)
        media.refresh()
        await waitUntil { media.artwork != nil }
        XCTAssertEqual(media.artwork?.size.width, 640)
        let stored = try XCTUnwrap(media.history.first?.artwork)
        let thumbnail = try XCTUnwrap(NSBitmapImageRep(data: stored))
        XCTAssertEqual(thumbnail.pixelsWide, 192)

        media.flushHistory()
        let offline = MediaStore(defaults: defaults, running: { $0 == .music }, run: { _ in (0, output) },
                                 musicCover: { _ in nil }, polls: false)
        offline.refresh()
        await waitUntil { offline.artwork != nil }
        XCTAssertEqual(offline.artwork?.size.width, 192)
    }

    private func makeCover(red: CGFloat, blue: CGFloat, size: Int = 32) -> CGImage? {
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(red: red, green: 0.18, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return context.makeImage()
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0..<100 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
