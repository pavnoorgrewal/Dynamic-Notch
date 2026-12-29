import Combine
import EventKit
import XCTest
@testable import DynamicNotch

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
        defaults.set(Data([0]), forKey: "Media.localQueue")
        defaults.set(Data([0]), forKey: "Media.timedLyrics")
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
        XCTAssertEqual(media.navigationSource, .music)
        XCTAssertEqual(defaults.data(forKey: "Media.localQueue"), Data([0]))
        XCTAssertEqual(defaults.data(forKey: "Media.timedLyrics"), Data([0]))
        XCTAssertEqual(defaults.string(forKey: "Media.source"), "Spotify")
        fixture.set(music: "paused", spotify: "paused")
        media.refresh()
        try await waitFor { media.track?.playing == false }
        XCTAssertEqual(media.source, .music)
        fixture.set(music: "paused", spotify: "playing")
        media.refresh()
        try await waitFor { media.track?.playing == true && media.source == .spotify }
        XCTAssertEqual(media.navigationSource, .spotify)
        fixture.set(music: "paused", spotify: nil)
        media.refresh()
        try await waitFor { media.source == .music }
        fixture.set(music: nil, spotify: nil)
        media.refresh()
        XCTAssertNil(media.navigationSource)
        XCTAssertNil(media.track)
        XCTAssertFalse(media.live)
        XCTAssertFalse(media.history.isEmpty)
    }

    func testSourceNavigationAcceptsOnlySpotifyTrackURIs() {
        let track = "spotify:track:0123456789ABCDefghijkl"
        XCTAssertEqual(MediaStore.spotifyTrackURL(track)?.absoluteString, track)
        for invalid in [track + "\n", track + "?play=true", "spotify:playlist:0123456789ABCDefghijkl", "Unknown title"] {
            XCTAssertNil(MediaStore.spotifyTrackURL(invalid))
        }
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

    @MainActor
    func testClipboardOptInSkipsConcealedDataAndKeepsNotesAndTasks() async throws {
        let suite = "Notch.workspace.review." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = WorkspaceStore(defaults: defaults, pasteboard: board)
        store.setEnabled(true)
        XCTAssertFalse(store.isCapturing)
        store.capture = true
        XCTAssertTrue(store.isCapturing)
        let clip = NSPasteboardItem()
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        clip.setString("Hidden fixture", forType: .string)
        clip.setData(Data(), forType: concealed)
        board.clearContents()
        board.writeObjects([clip])
        try await Task.sleep(for: .milliseconds(950))
        XCTAssertTrue(store.clips.isEmpty)

        board.clearContents()
        board.setString("Ordinary fixture", forType: .string)
        for _ in 0..<45 where store.clips.isEmpty { try await Task.sleep(for: .milliseconds(30)) }
        let saved = try XCTUnwrap(store.clips.first)
        XCTAssertEqual(saved.text, "Ordinary fixture")
        store.copy(saved)
        XCTAssertEqual(board.string(forType: .string), "Ordinary fixture")
        store.paused = true
        XCTAssertFalse(store.isCapturing)
        store.setEnabled(false)
        store.paused = false
        XCTAssertFalse(store.isCapturing)

        store.note = "Scratchpad contents"
        store.notes = [LocalNote(body: "Pinned note\nDetails", pinned: true)]
        store.addTask("Review saved work")
        store.tasks[0].done = true
        let restored = WorkspaceStore(defaults: defaults, pasteboard: board)
        XCTAssertEqual(restored.note, "Scratchpad contents")
        XCTAssertEqual(restored.notes.first?.title, "Pinned note")
        XCTAssertEqual(restored.notes.first?.pinned, true)
        XCTAssertEqual(restored.tasks.first?.done, true)
        XCTAssertEqual(restored.clips.map(\.text), ["Ordinary fixture"])
    }

    func testShelfOnlyAcceptsFileAndWebURLs() {
        XCTAssertTrue(DynamicNotchState.isShelfURL(URL(fileURLWithPath: "/tmp/document")))
        XCTAssertTrue(DynamicNotchState.isShelfURL(URL(fileURLWithPath: "/tmp/recording.m4a")))
        XCTAssertTrue(DynamicNotchState.isShelfURL(URL(string: "https://example.com/path")!))
        XCTAssertFalse(DynamicNotchState.isShelfURL(URL(string: "javascript:example")!))
        XCTAssertFalse(DynamicNotchState.isShelfURL(URL(string: "https://name:secret@example.com")!))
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
