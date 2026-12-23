import AppKit
import XCTest
@testable import Cove

final class InteractionTests: XCTestCase {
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

    func testArtworkPreviewRetainsWidthCameraHeightAndNoDock() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let hardware = NSRect(x: 658, y: 950, width: 196, height: 32)
        let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen, cameraArea: hardware, topInset: 32)
        let compact = layout.frame(for: .compact(.playback))
        let preview = layout.frame(for: .mediaPreview)
        XCTAssertEqual(compact.height, hardware.height)
        XCTAssertEqual(preview.width, compact.width)
        XCTAssertEqual(preview.maxY, compact.maxY)
        XCTAssertEqual(preview.height - compact.height, NotchInteraction.previewHeight)
        let chrome = NotchChrome(bounds: CGRect(origin: .zero, size: preview.size),
                                 compactHeight: compact.height, expandedHeight: 170,
                                 previewHeight: NotchInteraction.previewHeight)
        XCTAssertEqual(chrome.dockReveal, 0)
        XCTAssertEqual(chrome.surface.height, preview.height)
    }

    func testArtworkPreviewDoesNotOpenHomeAndRetainsPointerAcrossRow() {
        var artwork = ArtworkHover()
        var hover = NotchHover()
        XCTAssertFalse(artwork.update(overArtwork: true, overRow: false, visible: false, now: 0, delay: 0.12))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 0.19, allowOpening: false))
        XCTAssertTrue(artwork.update(overArtwork: true, overRow: false, visible: false, now: 0.15, delay: 0.12))
        XCTAssertTrue(artwork.update(overArtwork: false, overRow: true, visible: true, now: 0.5, delay: 0.12))
        XCTAssertTrue(artwork.update(overArtwork: false, overRow: false, visible: true, now: 0.6, delay: 0.12))
        XCTAssertFalse(artwork.update(overArtwork: false, overRow: false, visible: true, now: 0.8, delay: 0.12))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.0, allowOpening: false))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.1))
        XCTAssertEqual(hover.update(overCap: true, overPanel: false, expanded: false, now: 1.3), true)
    }
}
