import XCTest
@testable import DynamicNotch

final class FocusTests: XCTestCase {
    func testRulerSelectsTheNearestMinuteAtBothBounds() {
        let ruler = MinuteRulerScale(minutes: FocusSession.minutes, spacing: 11)
        XCTAssertEqual(ruler.minute(at: -20), 1)
        XCTAssertEqual(ruler.minute(at: ruler.offset(for: 25) - 5.4), 25)
        XCTAssertEqual(ruler.minute(at: ruler.offset(for: 25) + 5.6), 26)
        XCTAssertEqual(ruler.minute(at: 2_000), 120)
        XCTAssertEqual(ruler.offset(for: 121), 1_309)
    }

    func testRulerKeepsEachTickPreciselyUnderTheCenterMarker() {
        let ruler = MinuteRulerScale(minutes: FocusSession.minutes, spacing: 11)
        for width: CGFloat in [107, 191, 247, 416] {
            for minute in [1, 2, 25, 30, 119, 120] {
                let scrollOffset = ruler.scrollOffset(for: minute, viewportWidth: width)
                XCTAssertEqual(ruler.centeredMinute(scrollOffset: scrollOffset, viewportWidth: width), minute)
                let selectedTickCenter = ruler.edgeInset(for: width) + ruler.offset(for: minute) + ruler.spacing / 2 - scrollOffset
                XCTAssertEqual(selectedTickCenter, width / 2, accuracy: 0.001)
                XCTAssertEqual(ruler.clickedMinute(scrollOffset: scrollOffset,
                                                   location: width / 2,
                                                   viewportWidth: width), minute)
            }
        }
    }

    @MainActor func testPauseResumeResetAndCancelKeepAnExactDeadline() throws {
        try withState { state, _ in
            let now = Date.now
            state.setTimerMinutes(17)
            state.toggleTimer(at: now)
            XCTAssertEqual(state.deadline, now.addingTimeInterval(1_020))
            state.toggleTimer(at: now.addingTimeInterval(3.25))
            XCTAssertEqual(state.remaining, 1_017)
            XCTAssertTrue(state.timerPaused)

            state.toggleTimer(at: now.addingTimeInterval(10))
            let resumed = try XCTUnwrap(state.deadline)
            XCTAssertEqual(resumed.timeIntervalSince(now), 1_026.75, accuracy: 0.01)

            state.resetTimer(at: now.addingTimeInterval(20))
            XCTAssertEqual(state.deadline, now.addingTimeInterval(1_040))
            state.cancelTimer(at: now.addingTimeInterval(21))
            XCTAssertNil(state.deadline)
            XCTAssertEqual(state.remaining, 1_020)
            XCTAssertFalse(state.timerPaused)
        }
    }

    @MainActor func testLateWakeStartsTheRemainderOfTheChosenBreakOnce() throws {
        try withState { state, defaults in
            defaults.set(true, forKey: "Notch.focusAutoBreak")
            defaults.set(true, forKey: "Notch.focusAutoLongBreak")
            state.usePreset(1, for: .focus)
            state.usePreset(8, for: .longRest)
            state.selectMode(.focus)
            let now = Date.now
            state.toggleTimer(at: now)
            state.tickFocus(at: now.addingTimeInterval(85), playFeedback: false)
            XCTAssertEqual(state.mode, .longRest)
            XCTAssertEqual(state.deadline, now.addingTimeInterval(540))
            XCTAssertEqual(state.remaining, 455)
            XCTAssertEqual(state.focusTotal.sessions, 1)

            state.tickFocus(at: now.addingTimeInterval(600), playFeedback: false)
            state.tickFocus(at: now.addingTimeInterval(601), playFeedback: false)
            XCTAssertTrue(state.finished)
            XCTAssertNil(state.deadline)
            XCTAssertEqual(state.focusTotal.sessions, 1)
        }
    }

    @MainActor func testRestartHonorsPreferenceAndRestoresEachModeDuration() throws {
        try withState { state, defaults in
            state.usePreset(7, for: .rest)
            state.usePreset(11, for: .longRest)
            state.selectMode(.rest)
            let started = Date.now
            state.toggleTimer(at: started)
            let resumed = makeState(defaults)
            XCTAssertEqual(resumed.mode, .rest)
            XCTAssertEqual(resumed.deadline, started.addingTimeInterval(420))
            resumed.cancelTimer()
            resumed.selectMode(.longRest)
            XCTAssertEqual(resumed.duration, 660)
            resumed.toggleTimer()
            defaults.set(false, forKey: "Notch.focusContinueOnRestart")

            let fresh = makeState(defaults)
            XCTAssertEqual(fresh.mode, .longRest)
            XCTAssertEqual(fresh.remaining, 660)
            XCTAssertNil(fresh.deadline)
        }
    }

    @MainActor
    func testActiveTimerWakesAtItsDeadlineWithoutOpeningTheNotch() async throws {
        let suite = "Notch.focus.clock.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "Notch.focusSoundEnabled")
        let state = makeState(defaults)
        state.setTimerMinutes(1)
        state.toggleTimer(at: .now.addingTimeInterval(-59.65))
        XCTAssertTrue(state.timerRunning)
        XCTAssertFalse(state.expanded)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(state.timerRunning)
        XCTAssertTrue(state.finished)
        XCTAssertEqual(state.remaining, 0)
    }

    func testLegacyDurationAndPausedStateMigrate() throws {
        let name = "Notch.focus.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("Break", forKey: "Cove.focusMode")
        defaults.set(480, forKey: "Cove.focusDuration")
        defaults.set(365, forKey: "Cove.focusRemaining")
        let session = FocusSession.restore(from: defaults)
        XCTAssertEqual(session.mode, .rest)
        XCTAssertEqual(session.savedRemaining, 365)
        XCTAssertEqual(FocusSession.preset(for: .rest, in: defaults), 8)
    }

    @MainActor func testDefaultTimerUsesFiveMinutesAndRepeatStaysOnTheOriginalScheduleAfterWake() throws {
        try withState { state, defaults in
            XCTAssertEqual(state.duration, 300)
            state.setTimerMinutes(0)
            XCTAssertEqual(state.duration, 300)
            state.setTimerMinutes(1)
            defaults.set(true, forKey: "Notch.timerRepeats")
            let now = Date.now
            state.toggleTimer(at: now)
            state.setTimerMinutes(9)
            XCTAssertEqual(state.duration, 60)
            state.tickFocus(at: now.addingTimeInterval(125), playFeedback: false)
            XCTAssertEqual(state.deadline, now.addingTimeInterval(180))
            XCTAssertEqual(state.remaining, 55)
        }
    }

    @MainActor private func withState(_ test: (DynamicNotchState, UserDefaults) throws -> Void) throws {
        let name = "Notch.focus.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try test(makeState(defaults), defaults)
    }

    @MainActor private func makeState(_ defaults: UserDefaults) -> DynamicNotchState {
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        return DynamicNotchState(defaults: defaults, media: media)
    }
}
