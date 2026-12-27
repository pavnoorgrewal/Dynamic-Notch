import AppKit

enum NotchInteraction {
    static let hoverWidth: CGFloat = 20
    static let hoverDepth: CGFloat = 8
    static let hoverDelay = 0.20
    static let collapseDelay = 0.14
    static let previewDelay = 0.12
    static let previewExitDelay = 0.18
    static let previewHeight: CGFloat = 27
    static let previewWidth: CGFloat = 40
    static let previewExtent = hoverDepth + previewHeight
    static let artworkSize: CGFloat = 23
    static let completionLabel = "Timer ended"

    static func flag(_ key: String, in defaults: UserDefaults, fallback: Bool = true) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    static func showsCompactArtwork(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "Notch.compactMediaArtwork") as? Bool ?? flag("Notch.mediaArtwork", in: defaults)
    }

    static func delay(_ key: String, in defaults: UserDefaults, fallback: Double) -> Double {
        guard let seconds = defaults.object(forKey: key) as? Double, seconds.isFinite else { return fallback }
        return min(0.8, max(0, seconds))
    }

    static func artworkCenter(in width: CGFloat, cameraWidth: CGFloat) -> CGFloat {
        max(0, (width - cameraWidth) / 4)
    }
}

/// Tracks only continuous scroll events that reach the notch panel. AppKit exposes
/// precision and gesture phases here, but no reliable finger count.
struct CompactMediaGesture {
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var tracking = false
    private var sent = false
    private var lastInput = -Double.infinity
    private var lastCommand = -Double.infinity

    var consumesScroll: Bool { sent || tracking && abs(horizontal) >= 6 && abs(horizontal) >= vertical * 1.65 }

    func blocksHover(at now: TimeInterval) -> Bool {
        (tracking && now - lastInput < 0.24) || now - lastCommand < 0.29
    }

    mutating func reset() {
        tracking = false
        sent = false
        horizontal = 0
        vertical = 0
        lastInput = -.infinity
    }

    mutating func update(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                         precise: Bool, invertedFromDevice: Bool, now: TimeInterval) -> MediaCommand? {
        guard precise, momentum.isEmpty else { return nil }
        if !phase.intersection([.ended, .cancelled]).isEmpty {
            reset()
            return nil
        }
        if phase.contains(.began) {
            reset()
            tracking = true
        }
        guard tracking, !sent, x.isFinite, y.isFinite,
              !phase.intersection([.began, .changed]).isEmpty else { return nil }
        lastInput = now
        // Natural scrolling tracks the finger. The traditional setting moves content in the opposite direction.
        horizontal += invertedFromDevice ? x : -x
        vertical += abs(y)
        if vertical >= 20 && vertical > abs(horizontal) { tracking = false }
        guard tracking, abs(horizontal) >= 32, abs(horizontal) >= vertical * 1.65,
              now - lastCommand >= 0.22 else { return nil }
        sent = true
        lastCommand = now
        return horizontal < 0 ? .previous : .next
    }
}

struct ArtworkHover {
    private var entered: TimeInterval?
    private var exited: TimeInterval?

    mutating func update(overArtwork: Bool, visible: Bool, now: TimeInterval,
                         delay: Double) -> Bool {
        if overArtwork {
            exited = nil
            if entered == nil { entered = now }
            return visible || now - (entered ?? now) >= delay
        }
        entered = nil
        if exited == nil { exited = now }
        return visible && now - (exited ?? now) < NotchInteraction.previewExitDelay
    }
}
