import AVFoundation
import Combine
import EventKit
import XCTest
@testable import Cove

final class UpgradeTests: XCTestCase {
    func testSessionSelectionPrefersPlayingAndRetainsPausedSession() throws {
        func session(_ state: String, source: MediaSource, time: TimeInterval, duration: String = "210") throws -> MediaStore.Session {
            let output = [state, "Title", "Artist", "19", duration, "track", "", "Record"].joined(separator: "\u{1E}")
            return try XCTUnwrap(MediaStore.Session(output: output, source: source,
                                                     updatedAt: Date(timeIntervalSince1970: time)))
        }
        let music = try session("playing", source: .music, time: 1)
        let newer = try session("playing", source: .spotify, time: 2)
        let paused = try session("paused", source: .spotify, time: 3, duration: "0")
        XCTAssertEqual(MediaStore.Session.preferred(in: [.music: music, .spotify: paused], current: MediaSource.spotify), .music)
        XCTAssertEqual(MediaStore.Session.preferred(in: [.music: music, .spotify: newer], current: MediaSource.music), .spotify)
        XCTAssertEqual(MediaStore.Session.preferred(in: [.spotify: paused], current: MediaSource.spotify), .spotify)
        XCTAssertNil(MediaStore.Session.preferred(in: [:], current: MediaSource.spotify))
        XCTAssertFalse(paused.canSeek)
        XCTAssertEqual(music.track.album, "Record")
    }

    @MainActor
    func testAutomaticDiscoveryRetainsPauseAndAdoptsNextPlayingSession() async throws {
        let suite = "Notch.media.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Spotify", forKey: "Media.source")
        let fixture = PlaybackFixture()
        let media = MediaStore(defaults: defaults, running: fixture.running,
                               run: fixture.run, musicCover: { _ in nil }, polls: false)

        func waitFor(_ matches: () -> Bool) async throws {
            let deadline = Date.now.addingTimeInterval(2)
            while !matches(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(matches())
        }

        media.refresh()
        try await waitFor { media.track?.title == "Music fixture" && media.source == .music }
        XCTAssertNil(defaults.string(forKey: "Media.source"))
        fixture.set(music: "paused", spotify: "paused")
        media.refresh()
        try await waitFor { media.track?.playing == false }
        XCTAssertEqual(media.source, .music)
        fixture.set(music: "paused", spotify: "playing")
        media.refresh()
        try await waitFor { media.track?.playing == true && media.source == .spotify }
        fixture.set(music: "paused", spotify: nil)
        media.refresh()
        try await waitFor { media.source == .music }
        fixture.set(music: nil, spotify: nil)
        media.refresh()
        XCTAssertNil(media.track)
        XCTAssertFalse(media.live)
        XCTAssertFalse(media.history.isEmpty)
    }

    @MainActor
    func testAdvancedSettingsRoundTripAndRejectInvalidValues() throws {
        let name = "Notch.advanced.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let prefs = AdvancedPreferences(defaults: defaults)
        prefs.options.polling = .lowPower
        prefs.options.shortcut = .optionCommandD
        prefs.options.displays["external"] = DisplayProfile(widthScale: 1.25, heightScale: 1.2,
                                                            virtualOffset: -0.2, fullscreen: false)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try prefs.exportFile(url)
        let restored = AdvancedPreferences(defaults: defaults)
        XCTAssertFalse(restored.profile("external").fullscreen)
        XCTAssertEqual(restored.profile("other").widthScale, 1)
        XCTAssertEqual(restored.options, prefs.options)
        restored.options = NotchConfiguration()
        try restored.importFile(url)
        XCTAssertEqual(restored.options.polling, .lowPower)
        XCTAssertEqual(restored.options.shortcut, .optionCommandD)
        XCTAssertEqual(restored.profile("external").widthScale, 1.25)

        var badConfig = prefs.options
        badConfig.motion = 100
        try JSONEncoder().encode(badConfig).write(to: url)
        XCTAssertThrowsError(try restored.importFile(url))
        XCTAssertEqual(restored.options, prefs.options)
    }

    @MainActor
    func testRemindersPermissionCreateCompleteAndFilter() async throws {
        let backend = TestReminderBackend()
        let store = RemindersStore(backend: backend)
        store.setVisible(true)
        await store.refresh()
        XCTAssertEqual(store.access, .notDetermined)
        XCTAssertEqual(backend.fetches, 0)
        await store.connect()
        await store.refresh()
        XCTAssertEqual(store.access, .fullAccess)
        XCTAssertTrue(store.create(title: "  Test task  ", listID: "list-a", due: backend.due))
        XCTAssertFalse(store.create(title: " ", listID: "list-a", due: nil))
        await store.refresh()
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.title, "Test task")
        XCTAssertEqual(entry.due, backend.due)
        XCTAssertEqual(entry.list.id, "list-a")
        store.toggle(entry)
        await store.refresh()
        XCTAssertTrue(store.entries.isEmpty)
        store.includeCompleted = true
        await store.refresh()
        XCTAssertEqual(store.entries.first?.completed, true)
        store.toggle(try XCTUnwrap(store.entries.first))
        await store.refresh()
        XCTAssertEqual(store.entries.first?.completed, false)
        backend.access = .denied
        await store.refresh()
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(store.lists.isEmpty)
        store.setVisible(false)
    }

    @MainActor
    func testLocalQueueReordersWithoutInterruptingAndPlaysThatOrder() async throws {
        let name = "Notch.queue.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["First", "Second", "Third"].map { title -> URL in
            let url = folder.appendingPathComponent(title + ".wav")
            try writeTone(url)
            return url
        }

        let player = AVPlayer()
        player.isMuted = true
        let queue = LocalPlaybackQueue(defaults: defaults, player: player)
        await queue.enqueue(files)
        XCTAssertEqual(queue.order.upcoming.map(\.title), ["First", "Second", "Third"])
        queue.toggle()
        let currentItem = try XCTUnwrap(player.currentItem)
        let second = try XCTUnwrap(queue.order.upcoming.first)
        let third = try XCTUnwrap(queue.order.upcoming.last)
        XCTAssertTrue(queue.move(third.id, before: second.id))
        XCTAssertTrue(currentItem === player.currentItem)
        XCTAssertEqual(queue.current?.title, "First")
        XCTAssertEqual(queue.order.upcoming.map(\.title), ["Third", "Second"])
        let until = Date.now.addingTimeInterval(6)
        while queue.current?.title == "First", Date.now < until { try await Task.sleep(for: .milliseconds(40)) }
        XCTAssertEqual(queue.current?.title, "Third")
        if queue.playing { queue.toggle() }
        let restored = LocalPlaybackQueue(defaults: defaults)
        XCTAssertEqual(restored.current?.title, "Third")
        XCTAssertFalse(restored.playing)
        XCTAssertEqual(restored.order.upcoming.map(\.title), ["Second"])
    }

    @MainActor
    func testClipboardRetentionPreservesStarsAndManualClips() throws {
        let suite = "Notch.clips.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let date = Date.now.addingTimeInterval(-8 * 86_400)
        let history = [
            WorkspaceClip(text: "Expired", captured: true, date: date),
            WorkspaceClip(text: "Favorite", captured: true, date: date, favorite: true),
            WorkspaceClip(text: "Manual", captured: false, date: date)
        ]
        defaults.set(try JSONEncoder().encode(history), forKey: "Cove.clips")
        let store = WorkspaceStore(defaults: defaults)
        store.retentionDays = 7
        XCTAssertEqual(store.clips.map(\.text), ["Favorite", "Manual"])
    }

    func testShelfOnlyAcceptsFileAndWebURLs() {
        XCTAssertTrue(CoveState.isShelfURL(URL(fileURLWithPath: "/tmp/document")))
        XCTAssertTrue(CoveState.isShelfURL(URL(string: "https://example.com/path")!))
        XCTAssertFalse(CoveState.isShelfURL(URL(string: "javascript:example")!))
        XCTAssertFalse(CoveState.isShelfURL(URL(string: "https://name:secret@example.com")!))
    }

    private func writeTone(_ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let count: AVAudioFrameCount = 38_000
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(count) { samples[index] = 0.01 * sin(Float(index) * 2 * .pi * 440 / 44_100) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}

@MainActor
private final class TestReminderBackend: ReminderBackend {
    var access: EKAuthorizationStatus = .notDetermined
    let changes = Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
    let lists = [ReminderList(id: "list-a", name: "Fixture list", writable: true)]
    let due = Date(timeIntervalSince1970: 1_900_000_000)
    var rows: [ReminderEntry] = []
    var fetches = 0

    func authorize() async throws -> Bool {
        access = .fullAccess
        return true
    }

    func fetch(includeCompleted: Bool) async throws -> [ReminderEntry] {
        fetches += 1
        return rows.filter { includeCompleted || !$0.completed }
    }

    func create(title: String, listID: String?, due: Date?) throws {
        let list = try XCTUnwrap(lists.first { $0.id == listID })
        rows.append(ReminderEntry(id: UUID().uuidString, title: title, list: list, due: due, completed: false))
    }

    func setCompleted(_ completed: Bool, id: String) throws {
        let index = try XCTUnwrap(rows.firstIndex { $0.id == id })
        let entry = rows[index]
        rows[index] = ReminderEntry(id: entry.id, title: entry.title, list: entry.list, due: entry.due, completed: completed)
    }
}


private final class PlaybackFixture {
    private let lock = NSLock()
    private var playback: [MediaSource: String] = [.music: "playing", .spotify: "paused"]

    func set(music: String?, spotify: String?) {
        lock.withLock {
            playback[.music] = music
            playback[.spotify] = spotify
        }
    }

    func running(_ source: MediaSource) -> Bool {
        lock.withLock { playback[source] != nil }
    }

    func run(_ script: String) -> (Int32, String) {
        guard let source = MediaSource.allCases.first(where: { script.contains($0.bundleID) }), let state = lock.withLock({ playback[source] }) else { return (0, "STOPPED") }
        let fields = [state, "\(source.rawValue) fixture", "", "12", "180", "fixture", "", ""]
        return (0, fields.joined(separator: "\u{1E}"))
    }
}
