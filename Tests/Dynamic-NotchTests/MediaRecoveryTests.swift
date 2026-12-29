import XCTest
@testable import DynamicNotch

final class MediaRecoveryTests: XCTestCase {
    @MainActor
    func testTransientFailureFreezesSessionAndDisablesCommandsUntilRecovery() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        fixture.reply = Self.sample(1)
        store.refresh()
        try await wait { store.track?.id == "track-1" }
        fixture.reply = (0, "STOPPED")
        store.refresh()
        try await wait { store.isReconnecting }
        XCTAssertEqual(store.track?.id, "track-1")
        XCTAssertFalse(store.track?.playing ?? true)
        XCTAssertFalse(store.send(.next))
        XCTAssertFalse(store.canSeek)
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
                store.refresh()
                try await wait { store.isReconnecting }
                XCTAssertEqual(store.track?.id, "track-\(step - 1)")
                fixture.reply = Self.sample(step - 1)
                store.refresh()
                try await wait { store.live }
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
