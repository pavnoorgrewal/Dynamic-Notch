import AppKit
import XCTest
@testable import DynamicNotch

final class ItemRemovalTests: XCTestCase {
    @MainActor
    func testRemovesEveryClipboardTypeAndFavoriteByID() throws {
        let suite = "Notch.clip-removal." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = WorkspaceStore(defaults: defaults, pasteboard: board)
        store.setEnabled(true)
        store.capture = true

        for text in ["A useful note", "#fc6", "https://example.org/test", "func test() {\n}"] {
            board.clearContents()
            XCTAssertTrue(board.setString(text, forType: .string))
            store.capturePasteboard()
        }
        board.clearContents()
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.setColor(.red, atX: 0, y: 0)
        let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        XCTAssertTrue(board.setData(png, forType: .png))
        store.capturePasteboard()
        let url = URL(fileURLWithPath: "/fixture/Example.txt")
        board.clearContents()
        XCTAssertTrue(board.writeObjects([url as NSURL]))
        store.capturePasteboard()

        let entries = store.clips
        XCTAssertEqual(Set(entries.map(\.category)), Set(ClipKind.allCases))
        let favorite = try XCTUnwrap(entries.first(where: { $0.category == .image }))
        store.toggleFavorite(favorite.id)
        store.setTags(["fixture"], for: favorite.id)

        for entry in entries {
            store.copy(entry)
            let count = board.changeCount
            let remaining = store.clips.map(\.id).filter { $0 != entry.id }
            store.remove(entry.id)
            store.capturePasteboard()
            XCTAssertEqual(board.changeCount, count)
            XCTAssertEqual(store.clips.map(\.id), remaining)
            XCTAssertEqual(WorkspaceStore(defaults: defaults, pasteboard: board).clips.map(\.id), remaining)
        }
    }

    @MainActor
    func testSuppressesOnlyRemovedContentInPendingPasteboardUpdate() throws {
        let suite = "Notch.clip-pending-removal." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = WorkspaceStore(defaults: defaults, pasteboard: board)
        store.setEnabled(true)
        store.capture = true
        store.saveClip("pending")
        store.saveClip("another clip")
        let pending = try XCTUnwrap(store.clips.last)
        let other = try XCTUnwrap(store.clips.first)

        func write(_ text: String) {
            board.clearContents()
            XCTAssertTrue(board.setString(text, forType: .string))
        }

        // The system clipboard was updated but the monitoring tick has not run.
        write(pending.text)
        store.remove(pending.id)
        store.remove(other.id)
        store.capturePasteboard()
        XCTAssertTrue(store.clips.isEmpty)
        XCTAssertEqual(board.string(forType: .string), pending.text)

        write(pending.text)
        store.capturePasteboard()
        let copiedAgain = try XCTUnwrap(store.clips.first)
        XCTAssertEqual(copiedAgain.text, pending.text)
        XCTAssertNotEqual(copiedAgain.id, pending.id)

        write("Different content awaiting capture")
        store.remove(copiedAgain.id)
        store.capturePasteboard()
        XCTAssertEqual(store.clips.map(\.text), ["Different content awaiting capture"])
    }

    @MainActor
    func testShelfRemovesDuplicateNamesIndividuallyAndMaintainsOpenGeometry() async throws {
        let suite = "Notch.shelf-removal." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = try ["first", "second", "third"].map { name in
            let directory = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("Same name.txt")
            try Data(name.utf8).write(to: file)
            return file
        }

        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media)
        state.editHome { $0.columns = [[.init(widget: .timer, size: .small)]] }
        state.expanded = true
        state.showPage(.dropBox)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let display = DisplayLayout(screenFrame: screen, visibleFrame: screen.insetBy(dx: 0, dy: 24))
        let emptyFrame = state.frame(in: display)

        XCTAssertTrue(state.acceptFiles(paths.map { NSItemProvider(object: $0 as NSURL) }))
        let deadline = Date.now.addingTimeInterval(3)
        while state.files.count < paths.count && Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Set(state.files.map(\.id)).count, paths.count)
        let filledFrame = state.frame(in: display)
        XCTAssertGreaterThan(filledFrame.height, emptyFrame.height)
        let removed = state.files.dropFirst().first
        state.removeFile(try XCTUnwrap(removed))
        XCTAssertEqual(state.files.map { $0.originalURL.resolvingSymlinksInPath() },
                       [paths[0], paths[2]].map { $0.resolvingSymlinksInPath() })
        XCTAssertEqual(DynamicNotchState(defaults: defaults, media: media).files.map(\.id), state.files.map(\.id))
        for file in state.files { state.removeFile(file) }
        XCTAssertTrue(state.files.isEmpty)
        XCTAssertEqual(state.frame(in: display), filledFrame)
        XCTAssertTrue(DynamicNotchState(defaults: defaults, media: media).files.isEmpty)
        for (path, text) in zip(paths, ["first", "second", "third"]) {
            XCTAssertEqual(try Data(contentsOf: path), Data(text.utf8))
        }
        state.showPage(.home)
        state.showPage(.dropBox)
        XCTAssertEqual(state.frame(in: display), emptyFrame)
    }
}
