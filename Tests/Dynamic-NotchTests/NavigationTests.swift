import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import DynamicNotch

final class NavigationTests: XCTestCase {
    @MainActor
    func testUnreadableDropRestoresPreviousRouteAfterProviderFinishes() async throws {
        let state = makeState()
        state.expanded = true
        state.showDetail(.newEvent)
        state.agenda.composerDraft?.title = "Draft before the failed drop"
        state.beginDropPreview()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            DispatchQueue.global().async {
                completion(nil, CocoaError(.fileReadCorruptFile))
            }
            return nil
        }
        XCTAssertTrue(state.acceptFiles([provider]))
        XCTAssertFalse(state.dropPreviewCanRestore)
        for _ in 0..<50 where !state.dropPreviewCanRestore { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(state.dropPreviewCanRestore)
        XCTAssertNotNil(state.shelfMessage)
        XCTAssertFalse(state.endDropPreview())
        XCTAssertEqual(state.route, .detail(.newEvent))
        XCTAssertEqual(state.agenda.composerDraft?.title, "Draft before the failed drop")
    }

    @MainActor
    func testDropPreviewRestoresTheExactNestedRouteAndDraft() {
        let state = makeState()
        state.expanded = true
        state.showDetail(.newEvent)
        state.agenda.composerDraft?.title = "Draft before dragging"
        state.fileDragTargeted = true
        state.beginDropPreview()
        XCTAssertEqual(state.route, .dropBox)

        state.shelfDropTargeted = true
        state.fileDragTargeted = false
        XCTAssertFalse(state.endDropPreview())
        XCTAssertEqual(state.route, .dropBox)
        XCTAssertTrue(state.fileDragInProgress)
        XCTAssertFalse(state.dropPreviewCanRestore)

        state.shelfDropTargeted = false
        XCTAssertTrue(state.fileDragInProgress)
        XCTAssertTrue(state.dropPreviewCanRestore)
        XCTAssertFalse(state.endDropPreview())
        XCTAssertEqual(state.route, .detail(.newEvent))
        XCTAssertFalse(state.fileDragInProgress)
        XCTAssertEqual(state.agenda.composerDraft?.title, "Draft before dragging")
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .detail(.calendar))
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .home)
        XCTAssertEqual(state.agenda.composerDraft?.title, "Draft before dragging")
    }

    @MainActor
    func testDropPreviewStartedWhileCollapsedAndCommittedDropHaveDifferentOutcomes() {
        let state = makeState()
        state.beginDropPreview()
        state.expanded = true
        XCTAssertTrue(state.endDropPreview())
        XCTAssertEqual(state.route, .home)

        state.beginDropPreview()
        let file = NSURL.fileURL(withPath: "/tmp/navigation-test.txt") as NSURL
        XCTAssertTrue(state.acceptFiles([NSItemProvider(object: file)]))
        XCTAssertFalse(state.endDropPreview())
        XCTAssertEqual(state.route, .dropBox)

        state.showPage(.home)
        state.beginDropPreview()
        state.showPage(.dropBox)
        XCTAssertFalse(state.endDropPreview())
        XCTAssertEqual(state.route, .dropBox)
    }

    @MainActor
    func testDraftsAndSelectionsSurviveWidgetNavigation() {
        let state = makeState()
        state.expanded = true
        state.setOnHome(.reminders, included: true)
        state.setOnHome(.weather, included: true)
        state.setOnHome(.clipboard, included: true)
        state.showDetail(.newEvent)
        state.agenda.composerDraft?.title = "Unfinished event"
        state.agenda.composerDraft?.minutes = 65
        state.expanded = false
        state.showPage(.home)

        state.expanded = true
        state.showDetail(.reminders)
        state.reminders.editor.composing = true
        state.reminders.editor.hasDraft = true
        state.reminders.editor.title = "Unfinished reminder"
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .detail(.reminders))
        XCTAssertFalse(state.reminders.editor.composing)

        state.showDetail(.clipboard)
        state.workspace.clipboardQuery = "reference"
        state.showDetail(.weather)
        state.weather.searchText = "Oslo"
        state.showPage(.home)
        state.showDetail(.newEvent)
        XCTAssertEqual(state.agenda.composerDraft?.title, "Unfinished event")
        XCTAssertEqual(state.agenda.composerDraft?.minutes, 65)
        XCTAssertEqual(state.reminders.editor.title, "Unfinished reminder")
        XCTAssertEqual(state.workspace.clipboardQuery, "reference")
        XCTAssertEqual(state.weather.searchText, "Oslo")
        XCTAssertEqual(NotchPage.allCases, [.home, .dropBox])
        XCTAssertEqual(NotchPage.allCases.map(\.symbol), ["house.fill", "tray.fill"])
    }

    @MainActor
    func testRemovingTheActiveWidgetReturnsHomeWithoutDiscardingItsDraft() {
        let state = makeState()
        state.expanded = true
        state.showDetail(.newEvent)
        state.agenda.composerDraft?.title = "Still here"
        state.setOnHome(.agenda, included: false)
        XCTAssertEqual(state.route, .home)
        state.setOnHome(.agenda, included: true)
        state.showDetail(.newEvent)
        XCTAssertEqual(state.agenda.composerDraft?.title, "Still here")
    }

    @MainActor
    func testNowPlayingUsesHomeAndRestoresItselfAfterContextualControls() {
        let state = makeState()
        state.setOnHome(.media, included: true)
        state.expanded = true
        state.showDetail(.nowPlaying)
        XCTAssertEqual(state.route, .detail(.nowPlaying))
        XCTAssertEqual(state.page, .home)
        XCTAssertEqual(NotchPage.allCases, [.home, .dropBox])

        state.showDetail(.nowPlayingSound)
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .detail(.nowPlaying))
        state.showDetail(.nowPlayingHistory)
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .detail(.nowPlaying))
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .home)

        state.showDetail(.soundOutput)
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .home)
        state.showDetail(.nowPlaying)
        state.setWidget(.media, enabled: false)
        XCTAssertEqual(state.route, .home)
    }

    @MainActor
    func testLegacyArchiveKeepsItsWideCalendarWithoutOverfillingTheEarlyPage() throws {
        let state = makeState()
        let early: [DashboardLayout.Tile] = [
            .init(widget: .media, wide: true), .init(widget: .agenda), .init(widget: .clipboard, wide: true),
            .init(widget: .notes, wide: true), .init(widget: .weather, wide: true), .init(widget: .awake)
        ]
        let later: [DashboardLayout.Tile] = [
            .init(widget: .month, wide: true), .init(widget: .focus), .init(widget: .agents)
        ]
        var archive = SettingsArchive()
        archive.library = DashboardLayout(pages: [early, later, []])
        archive.dockOrder = [.today, .shelf]
        XCTAssertTrue(archive.isValid())
        archive.apply(to: state)
        XCTAssertTrue(state.dashboard.isValid)
        XCTAssertEqual(state.dashboard.pages[0].map(\.widget), [.media, .clipboard, .notes, .weather, .awake])
        XCTAssertEqual(state.dashboard.pages[1], [.init(widget: .agenda, wide: true), .init(widget: .timer)])
        XCTAssertEqual(state.homeLayouts.current.name, "Previous Layout")
        XCTAssertTrue(state.homeLayouts.isValid)
        XCTAssertEqual(Array(state.tabOrder.prefix(2)), [.today, .shelf])
        XCTAssertEqual(DashboardLayout.load(try JSONEncoder().encode(state.dashboard)), state.dashboard)
    }

    @MainActor
    private func makeState() -> DynamicNotchState {
        let suite = "DynamicNotch.Navigation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        return DynamicNotchState(defaults: defaults, media: media)
    }
}
