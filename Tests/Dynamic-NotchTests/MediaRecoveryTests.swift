import XCTest
@testable import DynamicNotch

final class MediaRecoveryTests: XCTestCase {
    @MainActor
    func testTransientFailureKeepsVerifiedTrackAndControlsAvailable() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        fixture.reply = Self.sample(1)
        store.refresh()
        try await wait { store.track?.id == "track-1" }
        fixture.reply = (0, "")
        store.refresh()
        try await wait { store.isReconnecting }
        XCTAssertEqual(store.track?.id, "track-1")
        XCTAssertTrue(store.track?.playing == true)
        XCTAssertTrue(store.supports(.next))
        XCTAssertTrue(store.canSeek)
        XCTAssertNil(store.connectionIssue)
        let frozen = store.elapsedPosition()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(store.elapsedPosition(), frozen)
        fixture.reply = Self.sample(2)
        store.refresh()
        try await wait { store.track?.id == "track-2" && store.live }
        XCTAssertEqual(store.track?.duration, 102)
        XCTAssertEqual(store.track?.artist, "Artist 2")
        XCTAssertTrue(store.supports(.next))
    }

    @MainActor
    func testRecoveryExpiresAndClosedSourceClearsWithoutGrace() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        fixture.reply = Self.sample(3)
        store.refresh()
        try await wait { store.live }
        fixture.reply = (124, "")
        store.refresh()
        try await wait { store.isReconnecting }
        fixture.now += 7
        store.refresh()
        XCTAssertNil(store.track)

        fixture.reply = Self.sample(4)
        try await wait {
            if !store.live { store.refresh() }
            return store.live
        }
        fixture.running = false
        store.refresh()
        XCTAssertNil(store.track)
        XCTAssertEqual(store.connectionIssue, "Music closed.")
    }

    @MainActor
    func testSixtySkipsRemainCoherentAcrossSkippedSamples() async throws {
        let fixture = try Fixture()
        fixture.reply = Self.sample(0)
        let store = fixture.store
        store.refresh()
        try await wait { store.live }

        for step in 1...60 {
            if step.isMultiple(of: 5) {
                fixture.reply = (0, "RETRY")
                try await wait {
                    if !store.isReconnecting { store.refresh() }
                    return store.isReconnecting
                }
                XCTAssertEqual(store.track?.id, "track-\(step - 1)")
                fixture.reply = Self.sample(step - 1)
                try await wait {
                    if store.isReconnecting { store.refresh() }
                    return !store.isReconnecting && store.live
                }
            }
            fixture.reply = Self.sample(step)
            XCTAssertTrue(store.send(.next))
            try await wait { store.live && store.track?.id == "track-\(step)" }
            XCTAssertEqual(store.track?.title, "Title \(step)")
            XCTAssertEqual(store.track?.artist, "Artist \(step)")
            XCTAssertEqual(store.track?.album, "Album \(step)")
            XCTAssertEqual(store.track?.duration, Double(100 + step))
        }
    }

    @MainActor
    func testDesktopAutomationAsksOnlyOnExplicitRetry() async throws {
        let fixture = try Fixture()
        let lock = NSLock()
        var checks: [Bool] = []
        let store = MediaStore(defaults: fixture.defaults, running: { $0 == .music },
                               run: { _ in Self.sample(1) }, musicCover: { _ in nil }, polls: false,
                               authorization: { _, ask in
                                   lock.withLock { checks.append(ask) }
                                   return ask ? 0 : -1744
                               })
        store.refresh()
        try await wait { store.error != nil }
        XCTAssertEqual(lock.withLock { checks }, [false])
        XCTAssertNil(store.track)
        store.refresh()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(lock.withLock { checks }, [false])
        store.retryAutomation()
        try await wait { store.live }
        XCTAssertEqual(lock.withLock { checks }, [false, true])
    }

    @MainActor
    func testRapidCommandsOvertakeSlowProbeAndIgnoreItsStaleTrack() async throws {
        let fixture = try Fixture()
        let lock = NSLock()
        let staleProbe = DispatchSemaphore(value: 0)
        var reads = 0
        var commands: [String] = []
        let media = MediaStore(defaults: fixture.defaults, running: { $0 == .music }, run: { script in
            let isCommand = script.contains("return \"ACK\"")
            if isCommand {
                lock.withLock {
                    if script.contains("next track") { commands.append("next") }
                    else if script.contains("previous track") { commands.append("previous") }
                    else if script.contains("playpause") { commands.append("toggle") }
                }
                return (0, "ACK")
            }
            let snapshot = lock.withLock { () -> (Int, Int) in
                reads += 1
                return (reads, commands.count)
            }
            if snapshot.0 == 2 {
                _ = staleProbe.wait(timeout: .now() + 5)
                return Self.sample(999)
            }
            return Self.sample(snapshot.1)
        }, musicCover: { _ in nil }, polls: false)
        defer { staleProbe.signal() }

        media.refresh()
        try await wait { media.track?.id == "track-0" }
        media.refresh()
        try await wait { lock.withLock { reads == 2 } }
        for _ in 0..<10 { XCTAssertTrue(media.send(.next)) }
        XCTAssertTrue(media.send(.previous))
        XCTAssertTrue(media.send(.toggle))
        try await wait { media.track?.id == "track-12" }
        XCTAssertEqual(lock.withLock { commands }, Array(repeating: "next", count: 10) + ["previous", "toggle"])
        staleProbe.signal()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(media.track?.id, "track-12")
        XCTAssertTrue(media.live)
    }

    @MainActor
    func testPermissionWarningRequiresAnActualDenialFromTheRelevantSource() async throws {
        let fixture = try Fixture()
        let lock = NSLock()
        var permission: Int32 = 0
        var spuriousError = false
        let valid = Self.sample(1)
        let media = MediaStore(defaults: fixture.defaults, running: { [.music, .vlc].contains($0) }, run: { _ in
            if lock.withLock({ spuriousError }) { return (1, "Transient helper error (-1743)") }
            return (valid.0, valid.1.replacingOccurrences(of: "Title 1", with: "Title (-1743)"))
        }, musicCover: { _ in nil }, polls: false, authorization: { source, _ in
            source == .vlc ? -1743 : lock.withLock { permission }
        }, clock: { fixture.now })
        media.refresh()
        try await wait { media.track?.title == "Title (-1743)" }
        XCTAssertEqual(media.source, .music)
        lock.withLock { spuriousError = true }
        media.refresh()
        try await wait { media.isReconnecting }
        XCTAssertNil(media.connectionIssue)
        XCTAssertTrue(media.supports(.next))

        fixture.now += 7
        media.refresh()
        XCTAssertEqual(media.connectionIssue, "Music playback unavailable.")
        lock.withLock { spuriousError = false }
        try await wait {
            if !media.live { media.refresh() }
            return media.live
        }
        lock.withLock { permission = -1743 }
        media.refresh()
        try await wait { media.connectionIssue == "Music access unavailable. See Media Settings." }
        XCTAssertNil(media.track)
    }

    @MainActor
    func testMusicRelaunchCannotRestoreSnapshotFromTerminatedProcess() async throws {
        let fixture = try Fixture()
        let lock = NSLock()
        let oldReply = DispatchSemaphore(value: 0)
        var reads = 0
        let media = MediaStore(defaults: fixture.defaults, running: { $0 == .music && fixture.running }, run: { _ in
            let sample = lock.withLock { reads += 1; return reads }
            if sample == 2 { _ = oldReply.wait(timeout: .now() + 5) }
            return Self.sample(sample)
        }, musicCover: { _ in nil }, polls: false)
        defer { oldReply.signal() }

        media.refresh()
        try await wait { media.track?.id == "track-1" }
        media.refresh()
        try await wait { lock.withLock { reads == 2 } }
        fixture.running = false
        media.providerLifecycleChanged(.music)
        XCTAssertNil(media.track)
        fixture.running = true
        media.providerLifecycleChanged(.music)
        try await wait { media.track?.id == "track-3" }
        oldReply.signal()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(media.track?.id, "track-3")
    }

    @MainActor
    func testNativeMusicProbeKeepsVerifiedFieldsWhenOptionalReadsTimeOut() async throws {
        let fixture = try Fixture()
        let media = MediaStore(defaults: fixture.defaults, running: { $0 == .music }, run: { _ in
            XCTFail("Music metadata should use the native probe when available")
            return (0, "RETRY")
        }, musicCover: { _ in nil }, polls: false, musicProbe: { fixture.reply })

        fixture.reply = (0, ["paused", "First", "Artist", "25", "180", "first", "", "Album",
                             "true", "all", "true"].joined(separator: "\u{1e}"))
        media.refresh()
        try await wait { media.track?.id == "first" }
        let partial = ["playing", "First", "missing value", "missing value", "missing value", "first", "", "missing value"]
        fixture.reply = (0, partial.joined(separator: "\u{1e}"))
        media.refresh()
        try await wait { media.track?.playing == true }
        XCTAssertFalse(media.isReconnecting)
        XCTAssertEqual(media.track?.elapsed, 25)
        XCTAssertEqual(media.track?.duration, 180)
        XCTAssertEqual(media.track?.artist, "Artist")
        XCTAssertEqual(media.track?.album, "Album")
        XCTAssertEqual(media.musicOptions?.favorite, true)
        XCTAssertTrue(media.canSeek)

        var next = partial
        next[1] = "Second"
        next[5] = "second"
        fixture.reply = (0, next.joined(separator: "\u{1e}"))
        media.refresh()
        try await wait { media.track?.id == "second" }
        XCTAssertEqual(media.track?.elapsed, 0)
        XCTAssertEqual(media.track?.artist, "")
        XCTAssertNil(media.track?.album)
        XCTAssertNil(media.musicOptions)
    }

    private static func sample(_ index: Int) -> (Int32, String) {
        (0, ["playing", "Title \(index)", "Artist \(index)", "0", "\(100 + index)",
             "track-\(index)", "", "Album \(index)"].joined(separator: "\u{1E}"))
    }

    @MainActor
    private func wait(file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async throws {
        for _ in 0..<140 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(8))
        }
        XCTFail("Media condition timed out", file: file, line: line)
        throw CocoaError(.coderInvalidValue)
    }

    private final class Fixture {
        let suite = "DynamicNotch.MediaRecovery." + UUID().uuidString
        let defaults: UserDefaults
        let lock = NSLock()
        private var savedReply: (Int32, String) = (0, "STOPPED")
        var reply: (Int32, String) {
            get { lock.withLock { savedReply } }
            set { lock.withLock { savedReply = newValue } }
        }
        var running = true
        var now = Date.now
        lazy var store = MediaStore(defaults: defaults, running: { [weak self] in $0 == .music && self?.running == true },
                                    run: { [weak self] _ in self?.reply ?? (0, "STOPPED") },
                                    musicCover: { _ in nil }, polls: false, clock: { [weak self] in self?.now ?? .now })

        init() throws { defaults = try XCTUnwrap(UserDefaults(suiteName: suite)) }
        deinit { defaults.removePersistentDomain(forName: suite) }
    }
}
