import AppKit
import CoreAudio
import XCTest
@testable import DynamicNotch

final class InteractionTests: XCTestCase {
    func testLongTitleMarqueeHoldsThenMovesAndShortTitlesStayStill() {
        let short = TrackTitleMarquee(titleWidth: 80, viewportWidth: 140)
        XCTAssertFalse(short.overflows)
        XCTAssertEqual(short.offset(at: 10), 0)
        let long = TrackTitleMarquee(titleWidth: 240, viewportWidth: 140)
        XCTAssertTrue(long.overflows)
        XCTAssertEqual(long.offset(at: 0.8), 0)
        XCTAssertEqual(long.offset(at: 1.9), 24, accuracy: 0.01)
        XCTAssertEqual(long.offset(at: 12), 0, accuracy: 0.01)
    }

    func testOutputSnapshotDropsMeterWhenTheDeviceChangesDuringReading() {
        let speakers = OutputDevice(id: 21, name: "MacBook Pro Speakers")
        let display = OutputDevice(id: 82, name: "Studio Monitor", transport: kAudioDeviceTransportTypeDisplayPort)
        let available = [speakers, display]
        XCTAssertEqual(display.symbol, "display")
        let original = OutputSnapshot.read(devices: { available }, current: { speakers.id },
                                           volume: { _ in 0.35 }, mute: { _ in false })
        XCTAssertEqual(original.selected, speakers.id)
        XCTAssertEqual(original.volume, 0.35)
        var route = speakers.id
        let switching = OutputSnapshot.read(devices: { available }, current: { route }, volume: { _ in
            route = display.id
            return 0.35
        }, mute: { _ in false })
        XCTAssertEqual(switching.selected, 0)
        XCTAssertNil(switching.volume)
        let fixed = OutputSnapshot.read(devices: { [display] }, current: { display.id },
                                        volume: { _ in nil }, mute: { _ in nil })
        XCTAssertEqual(fixed.selected, display.id)
        XCTAssertNil(fixed.volume)
        let disconnected = OutputSnapshot.read(devices: { [speakers] }, current: { display.id },
                                               volume: { _ in XCTFail("Disconnected output"); return nil }, mute: { _ in nil })
        XCTAssertEqual(disconnected.selected, 0)
    }

    func testDeliberateScrollCommandsAndMomentum() {
        var gesture = CompactMediaGesture()
        XCTAssertNil(gesture.update(x: -9, y: 1, phase: .began, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1))
        XCTAssertTrue(gesture.blocksHover(at: 1.1))
        XCTAssertEqual(gesture.update(x: -27, y: 3, phase: .changed, momentum: [], precise: true,
                                      invertedFromDevice: true, now: 1.05), .previous)
        XCTAssertNil(gesture.update(x: -44, y: 0, phase: .changed, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1.14))
        XCTAssertNil(gesture.update(x: 0, y: 0, phase: .ended, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1.2))
        XCTAssertNil(gesture.update(x: -60, y: 0, phase: [], momentum: .changed, precise: true,
                                    invertedFromDevice: true, now: 1.28))
        XCTAssertEqual(gesture.update(x: -38, y: 4, phase: .began, momentum: [], precise: true,
                                      invertedFromDevice: false, now: 1.33), .next)
    }

    func testWheelVerticalAndCancelledInputDoNotTriggerPlayback() {
        var gesture = CompactMediaGesture()
        XCTAssertNil(gesture.update(x: 100, y: 0, phase: .began, momentum: [], precise: false,
                                    invertedFromDevice: true, now: 0))
        XCTAssertNil(gesture.update(x: 4, y: 40, phase: .began, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1))
        XCTAssertNil(gesture.update(x: 75, y: 0, phase: .changed, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1.2))
        XCTAssertNil(gesture.update(x: 15, y: 0, phase: .began, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 2))
        XCTAssertNil(gesture.update(x: 35, y: 0, phase: .cancelled, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 2.1))
        XCTAssertNil(gesture.update(x: 35, y: 0, phase: .changed, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 2.3))
    }

    func testCompactGestureOnlyConsumesAHorizontalSequence() {
        var gesture = CompactMediaGesture()
        XCTAssertNil(gesture.update(x: 0, y: 0, phase: .mayBegin, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 0))
        XCTAssertFalse(gesture.blocksHover(at: 0))
        XCTAssertNil(gesture.update(x: 0, y: 12, phase: .began, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1))
        XCTAssertFalse(gesture.consumesScroll)
        XCTAssertNil(gesture.update(x: 0, y: 10, phase: .changed, momentum: [], precise: true,
                                    invertedFromDevice: true, now: 1.02))
        XCTAssertFalse(gesture.consumesScroll)
        XCTAssertFalse(gesture.blocksHover(at: 1.02))
        XCTAssertNil(gesture.update(x: -9, y: 1, phase: .began, momentum: [], precise: true,
                                    invertedFromDevice: false, now: 2))
        XCTAssertTrue(gesture.consumesScroll)
        XCTAssertEqual(gesture.update(x: -35, y: 0, phase: .changed, momentum: [], precise: true,
                                      invertedFromDevice: false, now: 2.04), .next)
        XCTAssertNil(gesture.update(x: -35, y: 0, phase: .changed, momentum: [], precise: true,
                                    invertedFromDevice: false, now: 2.07))
        XCTAssertTrue(gesture.consumesScroll)
        XCTAssertNil(gesture.update(x: 0, y: 0, phase: .ended, momentum: [], precise: true,
                                    invertedFromDevice: false, now: 2.1))
        XCTAssertFalse(gesture.consumesScroll)
    }

    func testArtworkPreviewRetainsWidthCameraHeightAndNoDock() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let hardware = NSRect(x: 658, y: 950, width: 196, height: 32)
        let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen, cameraArea: hardware, topInset: 32)
        let compact = layout.frame(for: .compact(.playback))
        let preview = layout.frame(for: .mediaPreview)
        XCTAssertEqual(compact.height, hardware.height)
        let hover = layout.frame(for: .hover(.playback))
        XCTAssertGreaterThanOrEqual(preview.width, hover.width)
        XCTAssertEqual(preview.midX, hover.midX)
        XCTAssertEqual(preview.maxY, compact.maxY)
        XCTAssertEqual(preview.height - hover.height, NotchInteraction.previewHeight)
        let chrome = layout.chrome(in: CGRect(origin: .zero, size: preview.size))
        XCTAssertEqual(chrome.reveal, 0)
        XCTAssertEqual(chrome.contentReveal, 0)
        XCTAssertEqual(chrome.dockReveal, 0)
        XCTAssertEqual(chrome.surface.height, preview.height)
    }

    func testArtworkPreviewDoesNotOpenHomeAndReturnsToHoverOnExit() {
        var artwork = ArtworkHover()
        var hover = NotchHover()
        XCTAssertFalse(artwork.update(overArtwork: true, visible: false, now: 0, delay: 0.12))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 0.19, allowOpening: false))
        XCTAssertTrue(artwork.update(overArtwork: true, visible: false, now: 0.15, delay: 0.12))
        XCTAssertTrue(artwork.update(overArtwork: false, visible: true, now: 0.6, delay: 0.12))
        XCTAssertFalse(artwork.update(overArtwork: false, visible: true, now: 0.8, delay: 0.12))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.0, allowOpening: false))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.1))
        XCTAssertEqual(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.3), true)
    }
}
