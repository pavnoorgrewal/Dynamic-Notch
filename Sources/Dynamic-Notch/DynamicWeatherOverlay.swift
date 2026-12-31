import AppKit
import Combine
import CoreGraphics
import IOKit.ps
import QuartzCore

/// Minimal geometry-only window inspection (zero Screen Recording or Accessibility permissions).
/// Never reads window titles or owner names; ignores our own app and Stage Manager thumbnails.
struct WeatherWindowState: Equatable {
    var focusedCutout: CGRect? // AppKit layer coordinates (origin bottom-left of display)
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

/// Builds hardware-accelerated GPU `CAEmitterLayer` configurations for Rainy, Snowy, and Autumn.
/// All three weather types fall calmly straight down with zero wind/breeze forces.
enum DynamicWeatherEmitterBuilder {
    static func makeEmitter(kind: DynamicWeatherKind, size: CGSize, intensity: Double,
                            densityScale: Double, nearCameraDepth: Bool) -> CAEmitterLayer {
        let emitter = CAEmitterLayer()
        emitter.frame = CGRect(origin: .zero, size: size)
        emitter.emitterPosition = CGPoint(x: size.width / 2, y: size.height + 40)
        emitter.emitterSize = CGSize(width: size.width + 60, height: 1)
        emitter.emitterShape = .line
        emitter.emitterMode = .volume
        emitter.renderMode = .unordered
        emitter.preservesDepth = false
        emitter.masksToBounds = true
        emitter.emitterCells = cells(kind: kind, size: size, intensity: intensity,
                                     densityScale: densityScale, nearCameraDepth: nearCameraDepth)
        return emitter
    }

    static func cells(kind: DynamicWeatherKind, size: CGSize, intensity: Double,
                      densityScale: Double, nearCameraDepth: Bool) -> [CAEmitterCell] {
        let widthFactor = max(0.65, min(2.2, Double(size.width) / 1440.0))
        let scaled = max(0.08, min(1.0, intensity)) * max(0.25, min(1.0, densityScale)) * widthFactor
        let fallHeight = Double(size.height) + 120.0

        switch kind {
        case .rainy:
            var list: [CAEmitterCell] = []
            // Far delicate drizzle depth layer.
            let far = CAEmitterCell()
            far.name = "rainFar"
            far.contents = DynamicWeatherSprites.rainFar
            far.birthRate = Float(62.0 * scaled)
            far.velocity = 470
            far.velocityRange = 65
            far.emissionLongitude = -.pi / 2
            far.emissionRange = 0
            far.xAcceleration = 0
            far.yAcceleration = 0
            far.lifetime = Float(fallHeight / 420.0)
            far.scale = 0.85
            far.scaleRange = 0.15
            far.alphaSpeed = -0.05
            list.append(far)

            // Mid crisp tapered rain streaks.
            let mid = CAEmitterCell()
            mid.name = "rainMid"
            mid.contents = DynamicWeatherSprites.rainMid
            mid.birthRate = Float(48.0 * scaled)
            mid.velocity = 710
            mid.velocityRange = 95
            mid.emissionLongitude = -.pi / 2
            mid.emissionRange = 0
            mid.xAcceleration = 0
            mid.yAcceleration = 0
            mid.lifetime = Float(fallHeight / 640.0)
            mid.scale = 0.90
            mid.scaleRange = 0.18
            mid.alphaSpeed = -0.08
            list.append(mid)

            // Optional near-camera foreground rain depth.
            if nearCameraDepth {
                let near = CAEmitterCell()
                near.name = "rainNear"
                near.contents = DynamicWeatherSprites.rainNear
                near.birthRate = Float(14.0 * scaled)
                near.velocity = 960
                near.velocityRange = 110
                near.emissionLongitude = -.pi / 2
                near.emissionRange = 0
                near.xAcceleration = 0
                near.yAcceleration = 0
                near.lifetime = Float(fallHeight / 880.0)
                near.scale = 0.95
                near.scaleRange = 0.15
                near.alphaSpeed = -0.10
                list.append(near)
            }
            return list

        case .snowy:
            var list: [CAEmitterCell] = []
            // Far tiny quiet specks.
            let far = CAEmitterCell()
            far.name = "snowFar"
            far.contents = DynamicWeatherSprites.snowFar
            far.birthRate = Float(22.0 * scaled)
            far.velocity = 32
            far.velocityRange = 10
            far.emissionLongitude = -.pi / 2
            far.emissionRange = 0.08
            far.xAcceleration = 0
            far.yAcceleration = 0
            far.lifetime = Float(fallHeight / 24.0)
            far.scale = 0.72
            far.scaleRange = 0.25
            far.alphaSpeed = -0.004
            list.append(far)

            // Mid soft snow puffs.
            let puff = CAEmitterCell()
            puff.name = "snowMidPuff"
            puff.contents = DynamicWeatherSprites.snowMidPuff
            puff.birthRate = Float(18.0 * scaled)
            puff.velocity = 54
            puff.velocityRange = 16
            puff.emissionLongitude = -.pi / 2
            puff.emissionRange = 0.10
            puff.xAcceleration = 0
            puff.yAcceleration = 0
            puff.lifetime = Float(fallHeight / 40.0)
            puff.scale = 0.72
            puff.scaleRange = 0.28
            puff.alphaSpeed = -0.006
            list.append(puff)

            // Delicate 6-pointed crystalline flakes rotating calmly.
            let crystal = CAEmitterCell()
            crystal.name = "snowCrystal"
            crystal.contents = DynamicWeatherSprites.snowCrystal
            crystal.birthRate = Float(10.0 * scaled)
            crystal.velocity = 60
            crystal.velocityRange = 18
            crystal.emissionLongitude = -.pi / 2
            crystal.emissionRange = 0.10
            crystal.xAcceleration = 0
            crystal.yAcceleration = 0
            crystal.spin = 0.0
            crystal.spinRange = 0.65
            crystal.lifetime = Float(fallHeight / 44.0)
            crystal.scale = 0.62
            crystal.scaleRange = 0.24
            crystal.alphaSpeed = -0.006
            list.append(crystal)

            // Near-camera soft dreamy bokeh flakes.
            if nearCameraDepth {
                let near = CAEmitterCell()
                near.name = "snowNearBokeh"
                near.contents = DynamicWeatherSprites.snowNearBokeh
                near.birthRate = Float(4.2 * scaled)
                near.velocity = 92
                near.velocityRange = 22
                near.emissionLongitude = -.pi / 2
                near.emissionRange = 0.06
                near.xAcceleration = 0
                near.yAcceleration = 0
                near.lifetime = Float(fallHeight / 72.0)
                near.scale = 0.85
                near.scaleRange = 0.35
                near.alphaSpeed = -0.008
                list.append(near)
            }
            return list

        case .autumn:
            let perSprite = Float((22.0 * scaled) / Double(DynamicWeatherSprites.autumnLeaves.count))
            return DynamicWeatherSprites.autumnLeaves.enumerated().map { index, leaf in
                let cell = CAEmitterCell()
                cell.name = "leaf_\(index)"
                cell.contents = leaf.image
                cell.birthRate = perSprite
                cell.velocity = 62 + CGFloat(index % 3) * 14
                cell.velocityRange = 22
                cell.emissionLongitude = -.pi / 2
                cell.emissionRange = 0.05 // Calm straight fall — no sideways wind/breeze.
                cell.xAcceleration = 0
                cell.yAcceleration = 0
                cell.spin = index.isMultiple(of: 2) ? 0.38 : -0.38
                cell.spinRange = 1.25
                cell.lifetime = Float(fallHeight / 46.0)
                cell.scale = (leaf.displaySize / 64.0) * (nearCameraDepth ? 1.05 : 0.85)
                cell.scaleRange = 0.16
                cell.alphaSpeed = -0.005
                return cell
            }
        }
    }
}

private final class DynamicWeatherWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DynamicWeatherHostView: NSView {
    let containerLayer = CALayer()
    let bottomFadeMask = CAGradientLayer()
    let cutoutMaskLayer = CAShapeLayer()
    var emitterLayer: CAEmitterLayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true

        // Soft bottom fade dissolves particles cleanly before the Dock edge (zero harsh line).
        bottomFadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.white.cgColor,
            NSColor.white.cgColor
        ]
        bottomFadeMask.locations = [0.0, 0.08, 1.0]
        bottomFadeMask.startPoint = CGPoint(x: 0.5, y: 0.0)
        bottomFadeMask.endPoint = CGPoint(x: 0.5, y: 1.0)
        containerLayer.mask = bottomFadeMask

        cutoutMaskLayer.fillRule = .evenOdd
        cutoutMaskLayer.fillColor = NSColor.white.cgColor

        layer?.addSublayer(containerLayer)
        syncGeometry()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        syncGeometry()
    }

    func syncGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = bounds
        bottomFadeMask.frame = bounds
        cutoutMaskLayer.frame = bounds
        if let emitter = emitterLayer {
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: bounds.width / 2, y: bounds.height + 40)
            emitter.emitterSize = CGSize(width: bounds.width + 60, height: 1)
        }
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

    func configure(kind: DynamicWeatherKind?, intensity: Double, densityScale: Double, nearCameraDepth: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        emitterLayer?.removeFromSuperlayer()
        emitterLayer = nil

        if let kind {
            let emitter = DynamicWeatherEmitterBuilder.makeEmitter(
                kind: kind,
                size: bounds.size,
                intensity: intensity,
                densityScale: densityScale,
                nearCameraDepth: nearCameraDepth
            )
            // Seed a few seconds into the future so particles already fill the screen smoothly on start.
            emitter.beginTime = CACurrentMediaTime() - 10.0
            containerLayer.addSublayer(emitter)
            emitterLayer = emitter
        }
        CATransaction.commit()
    }

    func setPaused(_ paused: Bool) {
        guard let emitter = emitterLayer else { return }
        emitter.birthRate = paused ? 0 : 1
    }
}

/// GPU-composited Dynamic Weather controller. Runs zero per-frame timers: WindowServer renders all
/// particles on the GPU while an ultra-lightweight 1 Hz / event-driven watcher updates focus cutouts.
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
                surface.host.syncGeometry()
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
        // Ultra-low-frequency 1 Hz check (supplemented by instant didActivateApplication/space notifications).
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
