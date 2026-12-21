import AVFoundation
import Combine
import EventKit
import XCTest
@testable import Cove

final class UpgradeTests: XCTestCase {
    func testSpotifyCallbackRequiresMatchingStateAndSingleCode() throws {
        let valid = try XCTUnwrap(URL(string: "dynamicnotch-spotify://callback?state=local&code=a%2Bb"))
        XCTAssertEqual(try SpotifyAuthorization.code(from: valid, state: "local"), "a+b")
        XCTAssertThrowsError(try SpotifyAuthorization.code(from: valid, state: "wrong"))
        XCTAssertThrowsError(try SpotifyAuthorization.code(from: URL(string: "dynamicnotch-spotify://callback?state=local&code=x&code=y")!, state: "local"))
        XCTAssertThrowsError(try SpotifyAuthorization.code(from: URL(string: "dynamicnotch-spotify://other?state=local&code=x")!, state: "local"))
        XCTAssertEqual(String(data: SpotifyAuthorization.form([("code", "a+b & c")]), encoding: .utf8), "code=a%2Bb%20%26%20c")
    }

    func testSpotifyQueueDecodesTracksEpisodesAndDuplicates() throws {
        let input = Data(#"""
        {
          "currently_playing": {"name":"Current","artists":[{"name":"Performer"}]},
          "queue":[
            {"name":"Track","album":{"images":[{"url":"https://i.scdn.co/image/example"}]}},
            {"name":"Episode","show":{"publisher":"Publisher"}},
            null,
            {"name":"Track"}
          ]
        }
        """#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let queue = try decoder.decode(SpotifyQueueResponse.self, from: input)
        XCTAssertEqual(queue.currentlyPlaying?.artist, "Performer")
        XCTAssertEqual(queue.queue.count, 4)
        XCTAssertEqual(queue.queue[1]?.artist, "Publisher")
        XCTAssertEqual(queue.queue[0]?.artwork?.host(), "i.scdn.co")
        XCTAssertNil(queue.queue[2])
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
