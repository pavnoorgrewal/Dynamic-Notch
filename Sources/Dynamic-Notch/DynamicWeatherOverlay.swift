import AppKit
import Combine
import CoreGraphics
import IOKit.ps
import QuartzCore

/// Minimal geometry-only window inspection (zero Screen Recording or Accessibility permissions).
/// Never reads window titles or owner names; ignores our own app and Stage Manager thumbnails.
struct WeatherWindowState: Equatable {
    var focusedCutout: CGRect? // CALayer coordinates (origin bottom-left of display)
    var hasFullscreenApp = false
}

enum WeatherWindowInspector {
    static func inspect(displayBounds: CGRect, focusedPID: pid_t?, finderPID: pid_t?) -> WeatherWindowState {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return WeatherWindowState()
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let windowManagerPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier
        var state = WeatherWindowState()

        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != selfPID,
                  ownerPID != windowManagerPID else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha >= 0.85 else { continue }
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let globalRect = CGRect(dictionaryRepresentation: boundsDict) else { continue }

            let intersected = globalRect.intersection(displayBounds)
            guard !intersected.isNull, intersected.width >= 140, intersected.height >= 90 else { continue }

            // Convert Quartz top-left coordinates to CALayer bottom-left coordinates on this display.
            let localX = intersected.minX - displayBounds.minX
            let localTopY = intersected.minY - displayBounds.minY
            let localBottomY = displayBounds.height - (localTopY + intersected.height)
            let localRect = CGRect(x: localX, y: localBottomY, width: intersected.width, height: intersected.height)

            if ownerPID != finderPID,
               localRect.width >= displayBounds.width - 2,
               localRect.height >= displayBounds.height - 2 {
                state.hasFullscreenApp = true
            }

            if ownerPID == focusedPID && ownerPID != finderPID && state.focusedCutout == nil {
                state.focusedCutout = localRect
            }

            if state.hasFullscreenApp && state.focusedCutout != nil { break }
        }
        return state
    }
}

/// Deterministic lightweight PRNG so particle placement is evenly distributed across the screen.
private struct WeatherRNG {
    private var state: UInt64
    init(seed: UInt64 = 0x9F1A_3C7E_2D4B_8061) { self.state = seed }
    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    mutating func int(_ upper: Int) -> Int { upper <= 1 ? 0 : Int(unit() * Double(upper)) % upper }
}

/// Pure spec describing one looping GPU-animated particle layer.
struct WeatherParticleSpec: Equatable {
    let x: Double
    let width: Double
    let height: Double
    let duration: Double
    let phase: Double // 0...1 starting progress so the screen is full immediately on launch
    let opacity: Double
    let spinRadians: Double // 0 for rain; gentle rotation for snow crystals and autumn leaves
    let flipsHorizontally: Bool // calm 3D-like leaf flutter via scale.x animation (zero wind)
    let depthTier: Int // 0 = far, 1 = mid, 2 = near
    let spriteIndex: Int
}

/// Builds deterministic calm vertical particle specs for Rainy, Snowy, and Autumn.
/// Every particle falls straight down with zero sideways wind or breezes.
enum DynamicWeatherLayoutBuilder {
    static func particles(
        kind: DynamicWeatherKind,
        size: CGSize,
        intensity: Double,
        densityScale: Double,
        nearCameraDepth: Bool
    ) -> [WeatherParticleSpec] {
        guard size.width > 10, size.height > 10 else { return [] }
        let widthFactor = max(0.65, min(2.2, Double(size.width) / 1440.0))
        let scaled = max(0.08, min(1.0, intensity)) * max(0.25, min(1.0, densityScale)) * widthFactor
        let w = Double(size.width)
        let h = Double(size.height)
        var rng = WeatherRNG(seed: 0x2026_1231 ^ UInt64(kind.rawValue.hashValue & 0xFFFF))
        var result: [WeatherParticleSpec] = []

        switch kind {
        case .rainy:
            let farCount = max(16, Int((95.0 * scaled).rounded()))
            let midCount = max(12, Int((72.0 * scaled).rounded()))
            let nearCount = nearCameraDepth ? max(5, Int((22.0 * scaled).rounded())) : 0
            result.reserveCapacity(farCount + midCount + nearCount)

            for _ in 0..<farCount {
                let speed = rng.range(430, 540)
                let height = rng.range(22, 32)
                result.append(WeatherParticleSpec(
                    x: rng.range(4, w - 4), width: 2.5, height: height,
                    duration: (h + height + 30) / speed, phase: rng.unit(),
                    opacity: rng.range(0.32, 0.52), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 0, spriteIndex: 0
                ))
            }
            for _ in 0..<midCount {
                let speed = rng.range(660, 820)
                let height = rng.range(36, 52)
                result.append(WeatherParticleSpec(
                    x: rng.range(4, w - 4), width: 3.5, height: height,
                    duration: (h + height + 40) / speed, phase: rng.unit(),
                    opacity: rng.range(0.55, 0.80), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 1
                ))
            }
            for _ in 0..<nearCount {
                let speed = rng.range(900, 1080)
                let height = rng.range(54, 76)
                result.append(WeatherParticleSpec(
                    x: rng.range(6, w - 6), width: 5.0, height: height,
                    duration: (h + height + 50) / speed, phase: rng.unit(),
                    opacity: rng.range(0.38, 0.62), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 2, spriteIndex: 2
                ))
            }

        case .snowy:
            let farCount = max(14, Int((54.0 * scaled).rounded()))
            let puffCount = max(10, Int((40.0 * scaled).rounded()))
            let crystalCount = max(6, Int((22.0 * scaled).rounded()))
            let nearCount = nearCameraDepth ? max(4, Int((12.0 * scaled).rounded())) : 0
            result.reserveCapacity(farCount + puffCount + crystalCount + nearCount)

            for _ in 0..<farCount {
                let d = rng.range(3.5, 6.0)
                let speed = rng.range(28, 42)
                result.append(WeatherParticleSpec(
                    x: rng.range(4, w - 4), width: d, height: d,
                    duration: (h + 40) / speed, phase: rng.unit(),
                    opacity: rng.range(0.50, 0.78), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 0, spriteIndex: 0
                ))
            }
            for _ in 0..<puffCount {
                let d = rng.range(7.0, 11.5)
                let speed = rng.range(48, 70)
                result.append(WeatherParticleSpec(
                    x: rng.range(6, w - 6), width: d, height: d,
                    duration: (h + 50) / speed, phase: rng.unit(),
                    opacity: rng.range(0.75, 0.96), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 1
                ))
            }
            for _ in 0..<crystalCount {
                let d = rng.range(11.0, 16.5)
                let speed = rng.range(52, 78)
                result.append(WeatherParticleSpec(
                    x: rng.range(8, w - 8), width: d, height: d,
                    duration: (h + 60) / speed, phase: rng.unit(),
                    opacity: rng.range(0.72, 0.94), spinRadians: rng.unit() > 0.5 ? .pi * 2 : -.pi * 2,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 2
                ))
            }
            for _ in 0..<nearCount {
                let d = rng.range(22.0, 34.0)
                let speed = rng.range(82, 116)
                result.append(WeatherParticleSpec(
                    x: rng.range(12, w - 12), width: d, height: d,
                    duration: (h + 80) / speed, phase: rng.unit(),
                    opacity: rng.range(0.45, 0.72), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 2, spriteIndex: 3
                ))
            }

        case .autumn:
            let count = max(12, Int((46.0 * scaled).rounded()))
            result.reserveCapacity(count)
            for idx in 0..<count {
                let spriteIndex = idx % DynamicWeatherSprites.autumnLeaves.count
                let isNear = nearCameraDepth && rng.unit() > 0.78
                let baseSize = Double(DynamicWeatherSprites.autumnLeaves[spriteIndex].displaySize)
                let d = baseSize * (isNear ? rng.range(1.12, 1.38) : rng.range(0.76, 1.06))
                let speed = isNear ? rng.range(78, 108) : rng.range(48, 76)
                result.append(WeatherParticleSpec(
                    x: rng.range(14, w - 14), width: d, height: d,
                    duration: (h + d * 2 + 40) / speed, phase: rng.unit(),
                    opacity: isNear ? rng.range(0.84, 0.98) : rng.range(0.74, 0.94),
                    spinRadians: rng.unit() > 0.5 ? .pi * 2 : -.pi * 2,
                    flipsHorizontally: true,
                    depthTier: isNear ? 2 : 1,
                    spriteIndex: spriteIndex
                ))
            }
        }
        return result
    }
}

private final class DynamicWeatherWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class DynamicWeatherHostView: NSView {
    private let particleContainer = CALayer()
    private let cutoutMaskLayer = CAShapeLayer()
    private var paused = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let root = CALayer()
        root.backgroundColor = NSColor.clear.cgColor
        root.masksToBounds = true
        layer = root

        particleContainer.frame = bounds
        particleContainer.backgroundColor = NSColor.clear.cgColor
        root.addSublayer(particleContainer)

        cutoutMaskLayer.fillRule = .evenOdd
        cutoutMaskLayer.fillColor = NSColor.white.cgColor
        cutoutMaskLayer.frame = bounds
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        particleContainer.frame = bounds
        cutoutMaskLayer.frame = bounds
        CATransaction.commit()
    }

    func applyCutout(_ rect: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard let rect, rect.width > 0, rect.height > 0 else {
            layer?.mask = nil
            CATransaction.commit()
            return
        }
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addPath(CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        cutoutMaskLayer.path = path
        layer?.mask = cutoutMaskLayer
        CATransaction.commit()
    }

    func setPaused(_ shouldPause: Bool) {
        guard paused != shouldPause else { return }
        paused = shouldPause
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shouldPause {
            let pausedTime = particleContainer.convertTime(CACurrentMediaTime(), from: nil)
            particleContainer.speed = 0
            particleContainer.timeOffset = pausedTime
            particleContainer.opacity = 0
        } else {
            let pausedTime = particleContainer.timeOffset
            particleContainer.speed = 1
            particleContainer.timeOffset = 0
            particleContainer.beginTime = 0
            let timeSincePause = particleContainer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
            particleContainer.beginTime = timeSincePause
            particleContainer.opacity = 1
        }
        CATransaction.commit()
    }

    func configure(kind: DynamicWeatherKind?, intensity: Double, densityScale: Double, nearCameraDepth: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        particleContainer.sublayers?.forEach { $0.removeFromSuperlayer() }
        particleContainer.speed = 1
        particleContainer.timeOffset = 0
        particleContainer.beginTime = 0
        paused = false

        guard let kind else {
            CATransaction.commit()
            return
        }

        let specs = DynamicWeatherLayoutBuilder.particles(
            kind: kind,
            size: bounds.size,
            intensity: intensity,
            densityScale: densityScale,
            nearCameraDepth: nearCameraDepth
        )
        let h = bounds.height
        let now = CACurrentMediaTime()

        for spec in specs {
            let sprite: CGImage = switch kind {
            case .rainy:
                spec.spriteIndex == 0 ? DynamicWeatherSprites.rainFar
                    : (spec.spriteIndex == 1 ? DynamicWeatherSprites.rainMid : DynamicWeatherSprites.rainNear)
            case .snowy:
                switch spec.spriteIndex {
                case 0: DynamicWeatherSprites.snowFar
                case 1: DynamicWeatherSprites.snowMidPuff
                case 2: DynamicWeatherSprites.snowCrystal
                default: DynamicWeatherSprites.snowNearBokeh
                }
            case .autumn:
                DynamicWeatherSprites.autumnLeaves[spec.spriteIndex % DynamicWeatherSprites.autumnLeaves.count].image
            }

            let startY = h + spec.height * 0.65
            let endY = -spec.height * 0.75
            let currentY = startY + (endY - startY) * spec.phase
            let pLayer = CALayer()
            pLayer.contents = sprite
            pLayer.contentsGravity = .resize
            pLayer.bounds = CGRect(x: 0, y: 0, width: spec.width, height: spec.height)
            pLayer.position = CGPoint(x: spec.x, y: currentY)
            pLayer.opacity = Float(spec.opacity)

            // Smooth vertical fall on the WindowServer GPU compositor — zero CPU timer needed!
            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = startY
            fall.toValue = endY
            fall.duration = spec.duration
            fall.timeOffset = spec.phase * spec.duration
            fall.beginTime = now
            fall.repeatCount = .infinity
            fall.timingFunction = CAMediaTimingFunction(name: .linear)
            fall.isRemovedOnCompletion = false
            pLayer.add(fall, forKey: "fall")

            // Smooth fade-in at top edge and fade-out at bottom edge without any offscreen mask pass!
            let alpha = CAKeyframeAnimation(keyPath: "opacity")
            alpha.values = [0.0, Float(spec.opacity), Float(spec.opacity), 0.0]
            alpha.keyTimes = [0.0, 0.05, 0.90, 1.0]
            alpha.duration = spec.duration
            alpha.timeOffset = spec.phase * spec.duration
            alpha.beginTime = now
            alpha.repeatCount = .infinity
            alpha.isRemovedOnCompletion = false
            pLayer.add(alpha, forKey: "fade")

            if abs(spec.spinRadians) > 0.01 {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0.0
                spin.toValue = spec.spinRadians
                spin.duration = kind == .snowy ? max(6.0, spec.duration * 0.85) : max(4.5, spec.duration * 0.65)
                spin.timeOffset = spec.phase * spin.duration
                spin.beginTime = now
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                pLayer.add(spin, forKey: "spin")
            }

            if spec.flipsHorizontally {
                // Gentle vertical-fall leaf tumble (no horizontal drift / no wind).
                let tumble = CABasicAnimation(keyPath: "transform.scale.x")
                tumble.fromValue = 1.0
                tumble.toValue = 0.28
                tumble.duration = 2.6 + (spec.phase * 1.4)
                tumble.autoreverses = true
                tumble.timeOffset = spec.phase * tumble.duration
                tumble.beginTime = now
                tumble.repeatCount = .infinity
                tumble.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                tumble.isRemovedOnCompletion = false
                pLayer.add(tumble, forKey: "tumble")
            }

            particleContainer.addSublayer(pLayer)
        }

        CATransaction.commit()
    }
}

/// GPU-composited Dynamic Weather controller. Runs zero per-frame timers: WindowServer renders all
/// looping CALayer animations directly on the Metal GPU while an event-driven / 1 Hz check manages cutouts.
@MainActor
final class DynamicWeatherOverlayController {
    private let store: DynamicWeatherStore
    private let activeScreenProvider: () -> NSScreen?

    private struct SurfaceKey: Equatable {
        let kind: DynamicWeatherKind
        let intensityBucket: Int
        let densityBucket: Int
        let nearCameraDepth: Bool
        let width: Int
        let height: Int
    }

    private struct ScreenSurface {
        let screenID: CGDirectDisplayID
        let displayBounds: CGRect
        let window: DynamicWeatherWindow
        let host: DynamicWeatherHostView
        var appliedKey: SurfaceKey?
        var lastState = WeatherWindowState()
    }

    private var surfaces: [CGDirectDisplayID: ScreenSurface] = [:]
    private var configCancellable: AnyCancellable?
    private var kindCancellable: AnyCancellable?
    private var windowWatcher: Timer?
    private var lastPowerCheck: TimeInterval = 0
    private var onBattery = false
    private var started = false

    init(store: DynamicWeatherStore, activeScreenProvider: @escaping () -> NSScreen?) {
        self.store = store
        self.activeScreenProvider = activeScreenProvider
    }

    func start() {
        guard !started else { return }
        started = true
        configCancellable = store.$configuration
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
        kindCancellable = store.$activeKind
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reconcile),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reconcile),
                       name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reconcile),
                       name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(activeAppChanged),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(activeAppChanged),
                       name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        reconcile()
    }

    func stop() {
        started = false
        stopWatcher()
        configCancellable = nil
        kindCancellable = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for surface in surfaces.values {
            surface.host.configure(kind: nil, intensity: 0, densityScale: 0, nearCameraDepth: false)
            surface.window.orderOut(nil)
        }
        surfaces.removeAll()
    }

    @objc private func activeAppChanged() {
        updateWindowMasks()
    }

    @objc func reconcile() {
        let config = store.configuration
        let batteryNow = Self.isRunningOnBattery()
        onBattery = batteryNow

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && config.enabled {
            store.runtimePauseReason = "Paused (Reduce Motion)"
        } else if config.enabled && config.pauseOnBattery && batteryNow {
            store.runtimePauseReason = "Paused on battery"
        } else if store.runtimePauseReason == "Paused on battery" || store.runtimePauseReason == "Paused (Reduce Motion)" {
            store.runtimePauseReason = nil
        }

        guard let kind = store.activeKind, store.runtimePauseReason == nil else {
            stopWatcher()
            for surface in surfaces.values {
                surface.host.configure(kind: nil, intensity: 0, densityScale: 0, nearCameraDepth: false)
                surface.window.orderOut(nil)
            }
            surfaces.removeAll()
            return
        }

        let targetScreens = resolvedScreens(for: config.displays)
        let targetIDs = Set(targetScreens.compactMap(\.displayID))

        for id in Array(surfaces.keys) where !targetIDs.contains(id) {
            surfaces[id]?.host.configure(kind: nil, intensity: 0, densityScale: 0, nearCameraDepth: false)
            surfaces[id]?.window.orderOut(nil)
            surfaces.removeValue(forKey: id)
        }

        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let densityScale = config.performance.densityScale(onBattery: onBattery, lowPowerMode: lowPower)

        for screen in targetScreens {
            guard let id = screen.displayID else { continue }
            let quartzBounds = CGDisplayBounds(id)
            var surface: ScreenSurface
            if let existing = surfaces[id] {
                surface = existing
                if surface.window.frame != screen.frame {
                    surface.window.setFrame(screen.frame, display: false)
                }
            } else {
                let window = DynamicWeatherWindow(
                    contentRect: screen.frame,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.hidesOnDeactivate = false
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                let host = DynamicWeatherHostView(frame: NSRect(origin: .zero, size: screen.frame.size))
                host.autoresizingMask = [.width, .height]
                window.contentView = host
                surface = ScreenSurface(screenID: id, displayBounds: quartzBounds, window: window, host: host)
            }

            applyWindowOptions(surface.window, config: config)
            let key = SurfaceKey(
                kind: kind,
                intensityBucket: Int((config.intensity * 20).rounded()),
                densityBucket: Int((densityScale * 20).rounded()),
                nearCameraDepth: config.nearCameraDepth,
                width: Int(screen.frame.width.rounded()),
                height: Int(screen.frame.height.rounded())
            )
            if surface.appliedKey != key {
                surface.host.layout()
                surface.host.configure(kind: kind, intensity: config.intensity,
                                       densityScale: densityScale, nearCameraDepth: config.nearCameraDepth)
                surface.appliedKey = key
            }
            surface.window.orderFrontRegardless()
            surfaces[id] = surface
        }

        ensureWatcher(needed: config.layer == .behindActiveWindow || config.hideInFullscreen || config.pauseOnBattery)
        updateWindowMasks()
    }

    private func ensureWatcher(needed: Bool) {
        guard needed else {
            stopWatcher()
            return
        }
        guard windowWatcher == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.watcherTick() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        windowWatcher = timer
    }

    private func stopWatcher() {
        windowWatcher?.invalidate()
        windowWatcher = nil
    }

    private func watcherTick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPowerCheck >= 15.0 {
            lastPowerCheck = now
            let batteryNow = Self.isRunningOnBattery()
            if batteryNow != onBattery {
                onBattery = batteryNow
                reconcile()
                return
            }
        }
        updateWindowMasks()
    }

    private func updateWindowMasks() {
        let config = store.configuration
        let needsScan = config.layer == .behindActiveWindow || config.hideInFullscreen
        let focusedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let finderPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier

        for id in Array(surfaces.keys) {
            guard var surface = surfaces[id] else { continue }
            guard needsScan else {
                if surface.lastState != WeatherWindowState() {
                    surface.host.applyCutout(nil)
                    surface.host.setPaused(false)
                    surface.lastState = WeatherWindowState()
                    surfaces[id] = surface
                }
                continue
            }

            let next = WeatherWindowInspector.inspect(
                displayBounds: surface.displayBounds,
                focusedPID: focusedPID,
                finderPID: finderPID
            )
            if next != surface.lastState {
                surface.host.applyCutout(config.layer == .behindActiveWindow ? next.focusedCutout : nil)
                surface.host.setPaused(config.hideInFullscreen && next.hasFullscreenApp)
                surface.lastState = next
                surfaces[id] = surface
            }
        }
    }

    private func applyWindowOptions(_ window: DynamicWeatherWindow, config: DynamicWeatherConfiguration) {
        let level: NSWindow.Level = switch config.layer {
        case .desktopOnly:
            NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .behindActiveWindow, .aboveWindows:
            NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        }
        if window.level != level { window.level = level }

        let fullscreenBehavior: NSWindow.CollectionBehavior = config.hideInFullscreen ? .fullScreenNone : .fullScreenAuxiliary
        let desiredBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary, fullscreenBehavior]
        if window.collectionBehavior != desiredBehavior { window.collectionBehavior = desiredBehavior }

        let sharing: NSWindow.SharingType = config.hideFromCapture ? .none : .readOnly
        if window.sharingType != sharing { window.sharingType = sharing }
    }

    private func resolvedScreens(for mode: DynamicWeatherDisplays) -> [NSScreen] {
        switch mode {
        case .allDisplays: NSScreen.screens
        case .activeDisplay: [activeScreenProvider() ?? NSScreen.main ?? NSScreen.screens.first].compactMap { $0 }
        }
    }

    private static func isRunningOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
